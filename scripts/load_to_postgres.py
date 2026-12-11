"""Extract & Load script: load raw insurance CSVs into PostgreSQL raw tables.

Reads PostgreSQL connection parameters from ``.env``, truncates ``raw.policies``
and ``raw.claims``, loads ``data/raw/raw_policies.csv`` and
``data/raw/raw_claims.csv`` using ``COPY``, and logs row counts before and
after loading.
"""

from __future__ import annotations

import csv
import os
from pathlib import Path
from dotenv import load_dotenv
import psycopg2
from psycopg2 import sql

REQUIRED_ENV_VARS = ("PGHOST", "PGPORT", "PGDATABASE", "PGUSER", "PGPASSWORD")

TABLE_LOAD_SPECS = (
    ("raw", "policies", "raw_policies.csv"),
    ("raw", "claims", "raw_claims.csv"),
)


def get_project_paths() -> tuple[Path, Path, Path]:
    """Return project root, raw data directory, and ``.env`` file path."""
    project_root = Path(__file__).resolve().parent.parent
    raw_dir = project_root / "data" / "raw"
    env_path = project_root / ".env"
    return project_root, raw_dir, env_path


def load_pg_config(env_path: Path) -> dict[str, str]:
    """Load and validate PostgreSQL connection parameters from ``.env``."""
    if not env_path.is_file():
        raise FileNotFoundError(
            f"Missing .env file at {env_path}. Copy .env.example to .env and configure credentials."
        )

    load_dotenv(dotenv_path=env_path, override=True)

    config: dict[str, str] = {}
    missing: list[str] = []
    for var in REQUIRED_ENV_VARS:
        value = os.getenv(var)
        if value is None or value.strip() == "":
            missing.append(var)
        else:
            config[var] = value

    if missing:
        raise ValueError(
            f"Missing required PostgreSQL environment variables in {env_path}: {', '.join(missing)}"
        )

    return {
        "host": config["PGHOST"],
        "port": config["PGPORT"],
        "dbname": config["PGDATABASE"],
        "user": config["PGUSER"],
        "password": config["PGPASSWORD"],
    }


def get_table_row_count(cur: psycopg2.extensions.cursor, schema: str, table: str) -> int:
    """Return the current row count of ``schema.table``."""
    query = sql.SQL("SELECT COUNT(*) FROM {}.{}").format(
        sql.Identifier(schema),
        sql.Identifier(table),
    )
    cur.execute(query)
    return int(cur.fetchone()[0])


def copy_csv_to_table(
    cur: psycopg2.extensions.cursor,
    conn: psycopg2.extensions.connection,
    schema: str,
    table: str,
    csv_path: Path,
) -> None:
    """Bulk-load a CSV file into ``schema.table`` via PostgreSQL COPY FROM STDIN."""
    if not csv_path.is_file():
        raise FileNotFoundError(f"Expected raw CSV not found: {csv_path}")

    with csv_path.open("r", encoding="utf-8", newline="") as handle:
        reader = csv.reader(handle)
        try:
            columns = [col.strip() for col in next(reader)]
        except StopIteration as exc:
            raise ValueError(f"CSV file is empty: {csv_path}") from exc

        handle.seek(0)
        copy_stmt = sql.SQL(
            "COPY {}.{} ({}) FROM STDIN WITH (FORMAT csv, HEADER true)"
        ).format(
            sql.Identifier(schema),
            sql.Identifier(table),
            sql.SQL(", ").join(sql.Identifier(col) for col in columns),
        )
        cur.copy_expert(copy_stmt.as_string(conn), handle)


def main() -> None:
    """Truncate raw landing tables and load raw policy and claims CSVs."""
    _, raw_dir, env_path = get_project_paths()
    pg_config = load_pg_config(env_path)

    for _, _, filename in TABLE_LOAD_SPECS:
        csv_path = raw_dir / filename
        if not csv_path.is_file():
            raise FileNotFoundError(
                f"Missing raw input file: {csv_path}. Run scripts/prepare_insurance_data.py first."
            )

    conn = psycopg2.connect(**pg_config)
    try:
        with conn:
            with conn.cursor() as cur:
                before_counts = {
                    f"{schema}.{table}": get_table_row_count(cur, schema, table)
                    for schema, table, _ in TABLE_LOAD_SPECS
                }
                print("Row counts BEFORE load:")
                for full_name, count in before_counts.items():
                    print(f"  - {full_name}: {count}")

                truncate_targets = sql.SQL(", ").join(
                    sql.SQL("{}.{}").format(sql.Identifier(schema), sql.Identifier(table))
                    for schema, table, _ in TABLE_LOAD_SPECS
                )
                cur.execute(sql.SQL("TRUNCATE TABLE {}").format(truncate_targets))

                for schema, table, filename in TABLE_LOAD_SPECS:
                    copy_csv_to_table(cur, conn, schema, table, raw_dir / filename)

                after_counts = {
                    f"{schema}.{table}": get_table_row_count(cur, schema, table)
                    for schema, table, _ in TABLE_LOAD_SPECS
                }
                print("Row counts AFTER load:")
                for full_name, count in after_counts.items():
                    print(f"  - {full_name}: {count}")
    finally:
        conn.close()


if __name__ == "__main__":
    main()
