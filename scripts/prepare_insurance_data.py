"""Prepare messy raw insurance policy and claims CSVs for the PostgreSQL ELT pipeline.

Workflow:
1. Looks for a public insurance CSV in ``data/raw/`` (preferring ``insurance.csv``).
   If none is present, generates a realistic synthetic baseline dataset in memory.
2. Produces two realistic, intentionally messy raw CSV files in ``data/raw/``:
   - ``raw_policies.csv``: ~2% exact duplicate rows, inconsistent casing/whitespace on
     ``region`` and ``smoker``, and a few missing values across non-key columns.
   - ``raw_claims.csv``: claims linked via ``policy_id`` with statuses
     ``'APPROVED'``, ``'PENDING'``, and ``'REJECTED'``, realistic claim amounts,
     and ~25% of policies intentionally having zero claims so ``LEFT JOIN`` logic
     matters in downstream SQL.
"""

from __future__ import annotations

from pathlib import Path
import numpy as np
import pandas as pd

SEED = 42
REQUIRED_BASE_COLUMNS = {"age", "sex", "bmi", "children", "smoker", "region", "charges"}
GENERATED_OUTPUT_NAMES = {"raw_policies.csv", "raw_claims.csv"}

CLAIM_TYPES = [
    "Hospitalization",
    "Surgery",
    "Emergency",
    "Outpatient",
    "Prescription",
]
CLAIM_TYPE_PROBS = [0.14, 0.12, 0.18, 0.34, 0.22]
CLAIM_TYPE_WEIGHTS = {
    "Hospitalization": 2.4,
    "Surgery": 2.8,
    "Emergency": 1.6,
    "Outpatient": 0.9,
    "Prescription": 0.35,
}

CLAIM_STATUSES = ["APPROVED", "PENDING", "REJECTED"]
CLAIM_STATUS_PROBS = [0.70, 0.15, 0.15]


def get_project_paths() -> tuple[Path, Path]:
    """Return the project root and raw data directory paths."""
    project_root = Path(__file__).resolve().parent.parent
    raw_dir = project_root / "data" / "raw"
    raw_dir.mkdir(parents=True, exist_ok=True)
    return project_root, raw_dir


def find_public_insurance_csv(raw_dir: Path) -> Path | None:
    """Locate a public insurance baseline CSV inside ``data/raw/`` if available."""
    preferred = raw_dir / "insurance.csv"
    if preferred.is_file():
        return preferred

    candidates = sorted(
        p for p in raw_dir.glob("*.csv") if p.name.lower() not in GENERATED_OUTPUT_NAMES
    )
    for candidate in candidates:
        try:
            header = pd.read_csv(candidate, nrows=0)
            cols = {c.strip().lower() for c in header.columns}
            if REQUIRED_BASE_COLUMNS.issubset(cols):
                return candidate
        except Exception:
            continue

    return candidates[0] if candidates else None


def generate_baseline_insurance_df(
    n_rows: int = 1338, seed: int = SEED
) -> pd.DataFrame:
    """Generate a realistic baseline dataset matching the public insurance schema."""
    rng = np.random.default_rng(seed)

    age = rng.integers(18, 65, size=n_rows)
    sex = rng.choice(["female", "male"], size=n_rows, p=[0.495, 0.505])
    bmi = np.clip(rng.normal(loc=30.6, scale=6.1, size=n_rows), 16.0, 53.0).round(2)
    children = rng.choice(
        [0, 1, 2, 3, 4, 5],
        size=n_rows,
        p=[0.43, 0.24, 0.18, 0.11, 0.025, 0.015],
    )
    smoker = rng.choice(["yes", "no"], size=n_rows, p=[0.205, 0.795])
    region = rng.choice(
        ["southwest", "southeast", "northwest", "northeast"],
        size=n_rows,
        p=[0.243, 0.272, 0.243, 0.242],
    )

    is_smoker = (smoker == "yes").astype(float)
    obese_smoker = ((bmi >= 30.0) & (smoker == "yes")).astype(float)
    base_charges = (
        1800.0
        + 255.0 * (age - 18)
        + 120.0 * np.maximum(bmi - 22.0, 0.0)
        + 480.0 * children
        + 13500.0 * is_smoker
        + 12000.0 * obese_smoker
        + rng.normal(loc=0.0, scale=2200.0, size=n_rows)
    )
    charges = np.clip(base_charges, 1100.0, 64000.0).round(4)

    return pd.DataFrame(
        {
            "age": age,
            "sex": sex,
            "bmi": bmi,
            "children": children,
            "smoker": smoker,
            "region": region,
            "charges": charges,
        }
    )


def load_or_create_baseline(raw_dir: Path, seed: int = SEED) -> tuple[pd.DataFrame, str]:
    """Load the public CSV from ``raw_dir`` or synthesize a baseline DataFrame."""
    csv_path = find_public_insurance_csv(raw_dir)
    if csv_path is None:
        df = generate_baseline_insurance_df(seed=seed)
        return df, "synthetic_baseline (no public CSV found in data/raw/)"

    df = pd.read_csv(csv_path)
    df.columns = [c.strip().lower() for c in df.columns]
    missing_cols = REQUIRED_BASE_COLUMNS - set(df.columns)
    if missing_cols:
        raise ValueError(
            f"Input CSV '{csv_path.name}' is missing required columns: {sorted(missing_cols)}"
        )

    df = df[["age", "sex", "bmi", "children", "smoker", "region", "charges"]].copy()
    for col in ("age", "bmi", "children", "charges"):
        df[col] = pd.to_numeric(df[col], errors="coerce")
    df = df.dropna(subset=list(REQUIRED_BASE_COLUMNS)).reset_index(drop=True)
    for col in ("sex", "smoker", "region"):
        df[col] = df[col].astype(str).str.strip().str.lower()
    df = df[
        (df["sex"] != "") & (df["smoker"] != "") & (df["region"] != "")
    ].reset_index(drop=True)
    return df, str(csv_path.name)


def build_clean_policies(
    base_df: pd.DataFrame, rng: np.random.Generator
) -> tuple[pd.DataFrame, pd.Series]:
    """Create structured clean policies from the baseline records.

    Returns the clean policy DataFrame (without ``charges``) alongside the baseline
    ``charges`` Series so claims severity remains correlated with policyholder risk.
    """
    n = len(base_df)
    policy_ids = [f"POL-{10001 + i:05d}" for i in range(n)]

    start_epoch = pd.Timestamp("2022-01-01")
    max_days = (pd.Timestamp("2024-12-31") - start_epoch).days
    start_offsets = rng.integers(0, max_days + 1, size=n)
    policy_start_dates = (start_epoch + pd.to_timedelta(start_offsets, unit="D")).strftime(
        "%Y-%m-%d"
    )

    charges = base_df["charges"].astype(float).reset_index(drop=True)
    plan_types = []
    for c in charges:
        if c >= 22000:
            probs = [0.15, 0.40, 0.45]
        elif c >= 10000:
            probs = [0.25, 0.50, 0.25]
        else:
            probs = [0.45, 0.40, 0.15]
        plan_types.append(rng.choice(["Basic", "Standard", "Premium"], p=probs))

    plan_multiplier = pd.Series(plan_types).map(
        {"Basic": 0.90, "Standard": 1.00, "Premium": 1.15}
    )
    noise = rng.uniform(0.92, 1.08, size=n)
    annual_premium = np.clip(
        (1800.0 + 0.48 * charges) * plan_multiplier.to_numpy() * noise,
        1500.0,
        32000.0,
    ).round(2)

    policies = pd.DataFrame(
        {
            "policy_id": policy_ids,
            "policy_start_date": policy_start_dates,
            "age": base_df["age"].round().astype("Int64"),
            "sex": base_df["sex"].astype(str),
            "bmi": base_df["bmi"].astype(float).round(2),
            "children": base_df["children"].round().astype("Int64"),
            "smoker": base_df["smoker"].astype(str),
            "region": base_df["region"].astype(str),
            "plan_type": plan_types,
            "annual_premium": annual_premium,
        }
    )
    return policies, charges


def generate_raw_claims(
    clean_policies: pd.DataFrame,
    charges: pd.Series,
    rng: np.random.Generator,
    zero_claim_ratio: float = 0.25,
) -> tuple[pd.DataFrame, int]:
    """Generate claims linked to policies, leaving ~25% of policies with zero claims."""
    n_policies = len(clean_policies)
    n_zero_claim = round(n_policies * zero_claim_ratio)

    # Lower-charge policies are slightly more likely to have zero claims.
    inv_risk_weights = 1.0 / np.sqrt(np.maximum(charges.to_numpy(), 1000.0))
    inv_risk_probs = inv_risk_weights / inv_risk_weights.sum()
    zero_claim_indices = set(
        rng.choice(n_policies, size=n_zero_claim, replace=False, p=inv_risk_probs).tolist()
    )

    cutoff_date = pd.Timestamp("2025-12-31")
    claim_rows: list[dict[str, object]] = []

    for idx in range(n_policies):
        if idx in zero_claim_indices:
            continue

        policy_id = clean_policies.at[idx, "policy_id"]
        start_date = pd.Timestamp(clean_policies.at[idx, "policy_start_date"])
        available_days = max(1, (cutoff_date - start_date).days)

        n_claims = int(rng.choice([1, 2, 3], p=[0.55, 0.30, 0.15]))
        chosen_types = rng.choice(CLAIM_TYPES, size=n_claims, p=CLAIM_TYPE_PROBS)
        weights = np.array([CLAIM_TYPE_WEIGHTS[t] for t in chosen_types], dtype=float)
        weights = weights * rng.uniform(0.7, 1.3, size=n_claims)
        weights /= weights.sum()

        total_exposure = float(charges.at[idx]) * float(rng.uniform(0.65, 1.25))
        day_offsets = rng.integers(1, available_days + 1, size=n_claims)
        statuses = rng.choice(CLAIM_STATUSES, size=n_claims, p=CLAIM_STATUS_PROBS)

        for c_type, share, offset, status in zip(
            chosen_types, weights, day_offsets, statuses
        ):
            claim_date = (start_date + pd.Timedelta(days=int(offset))).strftime("%Y-%m-%d")
            amount = round(max(150.0, total_exposure * float(share)), 2)
            claim_rows.append(
                {
                    "policy_id": policy_id,
                    "claim_date": claim_date,
                    "claim_type": str(c_type),
                    "claim_amount": amount,
                    "claim_status": str(status),
                }
            )

    claims_df = pd.DataFrame(claim_rows)
    claims_df = claims_df.sort_values(["claim_date", "policy_id"]).reset_index(drop=True)
    claims_df.insert(0, "claim_id", [f"CLM-{50001 + i:05d}" for i in range(len(claims_df))])
    return claims_df, n_zero_claim


def _corrupt_text_format(value: str, rng: np.random.Generator) -> str:
    """Apply realistic casing or leading/trailing whitespace inconsistencies."""
    mode = int(rng.integers(0, 7))
    if mode == 0:
        return f" {value}"
    if mode == 1:
        return f"{value} "
    if mode == 2:
        return f"  {value}  "
    if mode == 3:
        return value.upper()
    if mode == 4:
        return value.capitalize()
    if mode == 5:
        return f" {value.upper()} "
    if len(value) >= 2:
        return f"{value[0].upper()}{value[1].lower()}{value[2:].upper()}"
    return value.upper()


def inject_policy_messiness(
    clean_policies: pd.DataFrame,
    rng: np.random.Generator,
    duplicate_ratio: float = 0.02,
) -> tuple[pd.DataFrame, int]:
    """Inject whitespace/casing inconsistencies, missing values, and ~2% exact duplicates."""
    df = clean_policies.copy()
    n = len(df)

    # 1. Inconsistent casing and whitespace on ~30% of region and smoker values.
    for col in ("region", "smoker"):
        dirty_idx = rng.choice(n, size=max(1, round(n * 0.30)), replace=False)
        for idx in dirty_idx:
            df.at[idx, col] = _corrupt_text_format(str(df.at[idx, col]), rng)

    # 2. A few missing values across non-key columns (never policy_id).
    missing_plan = {
        "bmi": max(1, round(n * 0.011)),
        "region": max(1, round(n * 0.005)),
        "smoker": max(1, round(n * 0.004)),
        "age": max(1, round(n * 0.003)),
    }
    for col, count in missing_plan.items():
        null_idx = rng.choice(n, size=count, replace=False)
        df.loc[null_idx, col] = pd.NA

    # 3. Append ~2% exact duplicate rows, then shuffle so duplicates aren't all at the end.
    n_dups = max(1, round(n * duplicate_ratio))
    dup_indices = rng.choice(n, size=n_dups, replace=False)
    dup_rows = df.iloc[dup_indices].copy()
    messy_df = pd.concat([df, dup_rows], ignore_index=True)

    shuffled_order = rng.permutation(len(messy_df))
    messy_df = messy_df.iloc[shuffled_order].reset_index(drop=True)
    return messy_df, n_dups


def main() -> None:
    """Run the insurance raw data preparation pipeline."""
    rng = np.random.default_rng(SEED)
    _, raw_dir = get_project_paths()

    base_df, source_desc = load_or_create_baseline(raw_dir, seed=SEED)
    clean_policies, charges = build_clean_policies(base_df, rng)
    raw_claims, n_zero_claim = generate_raw_claims(clean_policies, charges, rng)
    raw_policies, n_dups = inject_policy_messiness(clean_policies, rng)

    policies_out = raw_dir / "raw_policies.csv"
    claims_out = raw_dir / "raw_claims.csv"

    raw_policies.to_csv(policies_out, index=False)
    raw_claims.to_csv(claims_out, index=False)

    unique_policies = len(clean_policies)
    zero_claim_pct = (n_zero_claim / unique_policies) * 100
    dup_pct = (n_dups / len(raw_policies)) * 100
    total_missing = int(raw_policies.isna().sum().sum())
    status_counts = raw_claims["claim_status"].value_counts().to_dict()

    print(f"Baseline source: {source_desc} ({unique_policies} unique policies)")
    print(f"Wrote {policies_out} -> {len(raw_policies)} rows")
    print(f"  - Exact duplicate rows: {n_dups} ({dup_pct:.2f}%)")
    print(f"  - Missing cells total: {total_missing}")
    print(
        f"  - Missing per column: "
        f"{ {k: int(v) for k, v in raw_policies.isna().sum().items() if v > 0} }"
    )
    print(f"Wrote {claims_out} -> {len(raw_claims)} rows")
    print(
        f"  - Policies with zero claims: {n_zero_claim}/{unique_policies} "
        f"({zero_claim_pct:.2f}%)"
    )
    print(f"  - Claim status breakdown: {status_counts}")


if __name__ == "__main__":
    main()
