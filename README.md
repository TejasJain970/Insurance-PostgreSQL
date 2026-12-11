# Insurance Policy & Claims ELT Analytics Pipeline (PostgreSQL + Python + Power BI)

An end-to-end **Extract, Load, Transform (ELT)** data analytics project in the **health insurance domain**, built with **Python**, **PostgreSQL**, **SQL**, and **Power BI (DAX)**. It demonstrates data ingestion from messy raw operational exports, SQL-based deduplication and data-quality auditing, Star Schema dimensional modeling, governed semantic views, and executive KPI reporting.

---

## Business Problem & Real-World Use Case

Health insurers balance **premium revenue** against **approved claim payouts** (known as the **Medical Loss Ratio**, or MLR). Underwriting and finance teams need trustworthy answers to questions like:

1. **Overall Book Profitability:** What share of collected annual premiums is paid out in approved claims (`Loss Ratio`), and how much billed exposure sits in `PENDING` or `REJECTED` statuses?
2. **Risk Segmentation:** Are high-risk policyholders (smokers, high BMI, older age brackets) priced accurately, or are their loss ratios approaching or exceeding 100%?
3. **Zero-Claim Policy Retention:** Roughly 25% of policyholders file **zero claims** during the period. Standard `INNER JOIN` queries silently drop these profitable policyholders, artificially inflating average claim costs and distorting loss ratios.
4. **Preventing Multi-Claim Premium Fan-Out:** Because one policy can file multiple claims, naive policy-to-claim joins duplicate `annual_premium` across claim rows unless the semantic layer aggregates claims to policy grain first.

---

## Architecture Diagram

```mermaid
flowchart LR
    A["Raw CSV Sources (insurance.csv -> raw_policies.csv, raw_claims.csv)"] --> B["Python Extract & Load (scripts/load_to_postgres.py)"]
    B --> C["PostgreSQL raw Schema (raw.policies, raw.claims)"]
    C --> D["SQL Staging & DQ Audit (sql/02_staging_and_dq_checks.sql)"]
    D --> E["PostgreSQL analytics Star Schema (dim_policies, dim_risk_tiers, fct_claims)"]
    E --> F["Governed Semantic Views (sem_loss_ratio_summary, sem_risk_tier_metrics, sem_regional_performance)"]
    F --> G["Power BI Desktop & DAX (Loss Ratio %, Approved Payout Share %, Policy Claim Rate %)"]
```

---

## How This Complements My Snowflake Retail Project

This project was intentionally built with a **different technology stack, domain, and analytical focus** alongside my Snowflake retail project:

| Dimension | Snowflake Retail Project | Insurance ELT Project (This Repo) |
| --- | --- | --- |
| **Database Engine** | Cloud Data Warehouse (Snowflake) | Local RDBMS (**PostgreSQL 19**) with `psql` & `psycopg2` bulk `COPY` |
| **Data Ingestion** | Retail warehouse loads | **Python** messiness generator (`prepare_insurance_data.py`) + `.env`-driven `TRUNCATE` & `COPY` loader (`load_to_postgres.py`) |
| **Data Quality Layer** | Warehouse transformations | Explicit **SQL Data-Quality Audit** (`staging` vs `raw` counts, duplicate ID checks, null/blank key checks, negative amount checks, `LEFT JOIN` orphan key checks) |
| **SQL Modeling & Safety** | Retail sales/order modeling | **Insurance Star Schema** + `LEFT JOIN` zero-claim policy retention + `NULLIF` division-by-zero protection + policy-grain CTEs preventing premium double-counting |
| **Domain Logic** | Retail revenue & baskets | **Underwriting Risk Tiering** (`High Risk`, `Moderate Risk`, `Low Risk` via `CASE WHEN`), Medical Loss Ratio, Approved Payout Share, Policy Claim Rate |
| **BI & Semantic Layer** | Warehouse reporting | Governed **`analytics.sem_*` SQL views** + **Power BI Desktop Star Schema & DAX** (`DIVIDE`, `CALCULATE`, `COUNTROWS`, sort-by-column) |

---

## Repository Structure

```text
├── data/
│   └── raw/
│       ├── insurance.csv              # Public baseline dataset (1,338 policies)
│       ├── raw_policies.csv           # Messy policies dump (1,365 rows w/ ~2% duplicates, dirty text, nulls)
│       └── raw_claims.csv             # Claims dump (1,610 claims; ~25% of policies have 0 claims)
├── scripts/
│   ├── prepare_insurance_data.py      # Generates messy raw_policies.csv & raw_claims.csv
│   └── load_to_postgres.py            # Loads raw CSVs into PostgreSQL raw schema using .env
├── sql/
│   ├── 01_init_schemas.sql            # Creates raw, staging, analytics schemas & forgiving raw tables
│   ├── 02_staging_and_dq_checks.sql   # Deduplication, normalization, casting & 7-check DQ audit
│   ├── 03_marts_and_semantics.sql     # Builds Star Schema & 3 governed analytics.sem_* views
│   └── 04_business_queries.sql        # 5 executive SQL queries reading exclusively from sem_* views
├── screenshots/                       # pgAdmin & Power BI Desktop screenshots
├── .env.example                       # Template for PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD
├── .gitignore                         # Ignores .env, __pycache__/, .venv/, *.pyc, *.db
├── visuals.pbix                       # Power BI Desktop dashboard report
└── README.md
```

---

## Observed Pipeline Results & Key Insights (`sql/04_business_queries.sql`)

From executing the full ELT pipeline and `sql/04_business_queries.sql` against PostgreSQL:

- **Data Quality & Deduplication (`sql/02_staging_and_dq_checks.sql`):**
  - `raw.policies` (`1,365` rows) deduplicated via `SELECT DISTINCT` to `staging.stg_policies` (`1,338` unique policies); `27` exact duplicates (`1.98%`) removed.
  - `raw.claims` (`1,610` rows) → `staging.stg_claims` (`1,610` rows).
  - Dirty casing/whitespace in `region` and `smoker` standardized with `TRIM`/`LOWER`; missing categorical fields mapped to `'UNKNOWN'`.
  - **All 7 Data Quality Audit checks passed (`0` issues):** duplicate IDs, null/blank keys, negative amounts, and orphan `policy_id` references.

### 1. Overall Portfolio Loss Ratio (`sem_loss_ratio_summary`)

| Total Policies | Total Claims | Total Annual Premium | Total Billed Amount | Approved Claim Payout | Pending / Rejected Amount | Loss Ratio | Loss Ratio % |
| ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| 1,338 | 1,610 | \$11,125,185.24 | \$13,938,851.08 | \$9,840,756.22 | \$4,098,094.86 | 0.8845 | **88.45%** |

### 2. Risk Tier Comparison (`sem_risk_tier_metrics`)

| Risk Tier | Policies | Claims | Total Annual Premium | Approved Claim Payout | Avg Approved Payout / Policy | Loss Ratio % |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| High Risk | 576 | 759 | \$6,949,751.35 | \$6,822,554.50 | \$11,844.71 | **98.17%** |
| Moderate Risk | 445 | 495 | \$2,775,630.83 | \$2,070,829.66 | \$4,653.55 | **74.61%** |
| Low Risk | 317 | 356 | \$1,399,803.06 | \$947,372.06 | \$2,988.56 | **67.68%** |

### 3. Regional Performance Breakdown (`sem_regional_performance`)

| Region | Policies | Claims | Avg Annual Premium | Total Annual Premium | Approved Claim Payout | Pending / Rejected Amount | Loss Ratio % |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| southwest | 325 | 382 | \$7,864.16 | \$2,555,850.98 | \$2,441,891.45 | \$679,451.50 | **95.54%** |
| southeast | 362 | 428 | \$9,164.62 | \$3,317,591.49 | \$3,096,558.61 | \$1,334,247.72 | **93.34%** |
| northeast | 319 | 412 | \$8,282.86 | \$2,642,232.91 | \$2,211,176.71 | \$1,040,529.31 | **83.69%** |
| northwest | 325 | 379 | \$7,816.03 | \$2,540,209.52 | \$2,033,365.94 | \$1,013,118.25 | **80.05%** |

*(Excludes `7` policies with `region = 'UNKNOWN'` via `HAVING p.region <> 'UNKNOWN' AND COUNT(p.policy_id) >= 50`.)*

### 4. Zero-Claim Policy Share (`LEFT JOIN` Retention)

| Segment | Policies | Zero-Claim Policies | Zero-Claim Share % |
| --- | ---: | ---: | ---: |
| ALL_POLICIES | 1,338 | 334 | **24.96%** |
| High Risk | 576 | 107 | **18.58%** |
| Moderate Risk | 445 | 124 | **27.87%** |
| Low Risk | 317 | 103 | **32.49%** |

### 5. Claim Status Summary

| Claim Status Group | Total Amount | % of Billed Amount |
| --- | ---: | ---: |
| APPROVED | \$9,840,756.22 | **70.60%** |
| PENDING / REJECTED | \$4,098,094.86 | **29.40%** |

---

## Reproduction Steps

### 1. Prerequisites & Environment Setup
- Python 3.10+ with `pandas`, `numpy`, `psycopg2-binary`, and `python-dotenv`
- PostgreSQL running locally with an empty target database (e.g., `insurance_analytics`)
- Configure credentials:
  ```powershell
  Copy-Item .env.example .env
  # Edit .env with your local PGHOST, PGPORT, PGDATABASE, PGUSER, PGPASSWORD
  ```

### 2. Prepare Messy Raw Data
```powershell
python scripts/prepare_insurance_data.py
```
Reads `data/raw/insurance.csv` if present (or synthesizes a realistic baseline dataset otherwise) and generates `data/raw/raw_policies.csv` and `data/raw/raw_claims.csv`.

### 3. Initialize PostgreSQL Schemas & Load Raw Data
```powershell
psql -v ON_ERROR_STOP=1 -f sql/01_init_schemas.sql
python scripts/load_to_postgres.py
```

### 4. Run Transformations, Data Quality Checks & Semantic Queries
```powershell
psql -v ON_ERROR_STOP=1 -f sql/02_staging_and_dq_checks.sql
psql -v ON_ERROR_STOP=1 -f sql/03_marts_and_semantics.sql
psql -v ON_ERROR_STOP=1 -f sql/04_business_queries.sql
```

### 5. Build the Power BI Dashboard
Connect Power BI Desktop to PostgreSQL (`insurance_analytics` → `analytics.sem_*` views / Star Schema tables), add the DAX measures (`Loss Ratio %`, `Approved Payout Share %`, `Policy Claim Rate %`), and export dashboard screenshots to `screenshots/`.

---

## Database & Power BI Screenshots

1. **PostgreSQL 19 Schema Architecture in pgAdmin 4 (`raw`, `staging`, `analytics`)**  
   ![PostgreSQL 19 Schemas in pgAdmin 4](screenshots/screenshot_1.png)

2. **Governed Semantic Layer Validation (`analytics.sem_loss_ratio_summary`)**  
   ![Semantic Loss Ratio Summary Query in pgAdmin 4](screenshots/screenshot_2.png)

3. **Power BI Desktop Dashboard (KPI Cards, Regional & Risk Tier Payouts)**  
   ![Power BI Desktop Dashboard](screenshots/screenshot_3.png)
