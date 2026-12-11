-- 02_staging_and_dq_checks.sql
-- Clean, deduplicate, normalize, and type-cast raw tables into staging,
-- then run beginner-friendly Data Quality Audit checks.

-- ============================================================================
-- 1. Build staging.stg_policies
-- ============================================================================
DROP TABLE IF EXISTS staging.stg_policies CASCADE;

CREATE TABLE staging.stg_policies AS
SELECT DISTINCT
    NULLIF(UPPER(TRIM(policy_id)), '')                      AS policy_id,
    CAST(NULLIF(TRIM(policy_start_date), '') AS DATE)       AS policy_start_date,
    CAST(age AS INTEGER)                                    AS age,
    COALESCE(NULLIF(LOWER(TRIM(sex)), ''), 'UNKNOWN')       AS sex,
    CAST(bmi AS NUMERIC(5, 2))                              AS bmi,
    COALESCE(CAST(children AS INTEGER), 0)                  AS children,
    COALESCE(NULLIF(LOWER(TRIM(smoker)), ''), 'UNKNOWN')    AS smoker,
    COALESCE(NULLIF(LOWER(TRIM(region)), ''), 'UNKNOWN')    AS region,
    COALESCE(NULLIF(LOWER(TRIM(plan_type)), ''), 'UNKNOWN') AS plan_type,
    COALESCE(CAST(annual_premium AS NUMERIC(12, 2)), 0.00)  AS annual_premium
FROM raw.policies;

-- ============================================================================
-- 2. Build staging.stg_claims
-- ============================================================================
DROP TABLE IF EXISTS staging.stg_claims CASCADE;

CREATE TABLE staging.stg_claims AS
SELECT DISTINCT
    NULLIF(UPPER(TRIM(claim_id)), '')                          AS claim_id,
    NULLIF(UPPER(TRIM(policy_id)), '')                         AS policy_id,
    CAST(NULLIF(TRIM(claim_date), '') AS DATE)                 AS claim_date,
    COALESCE(NULLIF(LOWER(TRIM(claim_type)), ''), 'UNKNOWN')   AS claim_type,
    COALESCE(CAST(claim_amount AS NUMERIC(12, 2)), 0.00)       AS claim_amount,
    COALESCE(NULLIF(UPPER(TRIM(claim_status)), ''), 'UNKNOWN') AS claim_status
FROM raw.claims;

-- ============================================================================
-- 3. Row Count Comparison (Raw vs. Staging Deduplication Summary)
-- ============================================================================
SELECT
    'raw.policies' AS table_name,
    COUNT(*)       AS row_count
FROM raw.policies
UNION ALL
SELECT
    'staging.stg_policies' AS table_name,
    COUNT(*)               AS row_count
FROM staging.stg_policies
UNION ALL
SELECT
    'raw.claims' AS table_name,
    COUNT(*)     AS row_count
FROM raw.claims
UNION ALL
SELECT
    'staging.stg_claims' AS table_name,
    COUNT(*)             AS row_count
FROM staging.stg_claims;

-- ============================================================================
-- 4. Data Quality Audit Checks
-- ============================================================================
SELECT
    'Duplicate policy_id in staging.stg_policies' AS dq_check,
    COUNT(*)                                      AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM (
    SELECT policy_id
    FROM staging.stg_policies
    GROUP BY policy_id
    HAVING COUNT(*) > 1
) dup_policies

UNION ALL

SELECT
    'Duplicate claim_id in staging.stg_claims' AS dq_check,
    COUNT(*)                                   AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM (
    SELECT claim_id
    FROM staging.stg_claims
    GROUP BY claim_id
    HAVING COUNT(*) > 1
) dup_claims

UNION ALL

SELECT
    'Null or blank policy_id in staging.stg_policies' AS dq_check,
    COUNT(*)                                          AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM staging.stg_policies
WHERE policy_id IS NULL OR TRIM(policy_id) = ''

UNION ALL

SELECT
    'Null or blank claim_id/policy_id in staging.stg_claims' AS dq_check,
    COUNT(*)                                                 AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM staging.stg_claims
WHERE claim_id IS NULL
   OR TRIM(claim_id) = ''
   OR policy_id IS NULL
   OR TRIM(policy_id) = ''

UNION ALL

SELECT
    'Negative annual_premium in staging.stg_policies' AS dq_check,
    COUNT(*)                                          AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM staging.stg_policies
WHERE annual_premium < 0

UNION ALL

SELECT
    'Negative claim_amount in staging.stg_claims' AS dq_check,
    COUNT(*)                                      AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM staging.stg_claims
WHERE claim_amount < 0

UNION ALL

SELECT
    'Orphan policy_id in staging.stg_claims' AS dq_check,
    COUNT(*)                                 AS issue_count,
    CASE WHEN COUNT(*) = 0 THEN 'PASS' ELSE 'FAIL' END AS status
FROM staging.stg_claims c
LEFT JOIN staging.stg_policies p
    ON c.policy_id = p.policy_id
WHERE p.policy_id IS NULL;
