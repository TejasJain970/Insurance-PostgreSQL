-- 01_init_schemas.sql
-- Initialize ELT schemas and forgiving raw landing tables for insurance analytics.

CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS staging;
CREATE SCHEMA IF NOT EXISTS analytics;

-- Raw landing table for messy policy CSV ingestion (no constraints, forgiving types).
CREATE TABLE IF NOT EXISTS raw.policies (
    policy_id          TEXT,
    policy_start_date  TEXT,
    age                NUMERIC,
    sex                TEXT,
    bmi                NUMERIC,
    children           NUMERIC,
    smoker             TEXT,
    region             TEXT,
    plan_type          TEXT,
    annual_premium     NUMERIC
);

-- Raw landing table for claims CSV ingestion (no constraints, forgiving types).
CREATE TABLE IF NOT EXISTS raw.claims (
    claim_id      TEXT,
    policy_id     TEXT,
    claim_date    TEXT,
    claim_type    TEXT,
    claim_amount  NUMERIC,
    claim_status  TEXT
);
