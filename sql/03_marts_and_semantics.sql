-- 03_marts_and_semantics.sql
-- Build Star Schema tables and governed Semantic Layer views in analytics.

-- ============================================================================
-- 1. Star Schema Dimension: analytics.dim_policies
-- ============================================================================
DROP TABLE IF EXISTS analytics.dim_policies CASCADE;

CREATE TABLE analytics.dim_policies AS
SELECT
    policy_id,
    policy_start_date,
    age,
    sex,
    bmi,
    children,
    smoker,
    region,
    plan_type,
    annual_premium
FROM staging.stg_policies;

ALTER TABLE analytics.dim_policies
    ADD PRIMARY KEY (policy_id);

-- ============================================================================
-- 2. Star Schema Dimension: analytics.dim_risk_tiers
-- ============================================================================
DROP TABLE IF EXISTS analytics.dim_risk_tiers CASCADE;

CREATE TABLE analytics.dim_risk_tiers AS
SELECT
    policy_id,
    CASE
        WHEN smoker = 'yes'
          OR bmi >= 35.00
          OR (age >= 55 AND bmi >= 30.00)
            THEN 'High Risk'
        WHEN age >= 45
          OR bmi >= 30.00
          OR smoker = 'UNKNOWN'
          OR bmi IS NULL
          OR age IS NULL
            THEN 'Moderate Risk'
        ELSE 'Low Risk'
    END AS risk_tier,
    CASE
        WHEN smoker = 'yes'
          OR bmi >= 35.00
          OR (age >= 55 AND bmi >= 30.00)
            THEN 1
        WHEN age >= 45
          OR bmi >= 30.00
          OR smoker = 'UNKNOWN'
          OR bmi IS NULL
          OR age IS NULL
            THEN 2
        ELSE 3
    END AS risk_sort_order,
    CASE
        WHEN age IS NULL THEN 'UNKNOWN'
        WHEN age < 30    THEN '18-29'
        WHEN age < 45    THEN '30-44'
        WHEN age < 60    THEN '45-59'
        ELSE '60+'
    END AS age_group,
    CASE
        WHEN bmi IS NULL  THEN 'UNKNOWN'
        WHEN bmi < 18.50  THEN 'Underweight'
        WHEN bmi < 25.00  THEN 'Normal'
        WHEN bmi < 30.00  THEN 'Overweight'
        ELSE 'Obese'
    END AS bmi_category
FROM staging.stg_policies;

ALTER TABLE analytics.dim_risk_tiers
    ADD PRIMARY KEY (policy_id);

-- ============================================================================
-- 3. Star Schema Fact Table: analytics.fct_claims
--    Uses LEFT JOIN from policies so zero-claim policies remain visible.
-- ============================================================================
DROP TABLE IF EXISTS analytics.fct_claims CASCADE;

CREATE TABLE analytics.fct_claims AS
SELECT
    p.policy_id,
    c.claim_id,
    c.claim_date,
    COALESCE(c.claim_type, 'NO_CLAIM')   AS claim_type,
    COALESCE(c.claim_amount, 0.00)       AS claim_amount,
    COALESCE(c.claim_status, 'NO_CLAIM') AS claim_status,
    CASE
        WHEN c.claim_id IS NOT NULL THEN 1
        ELSE 0
    END AS has_claim_flag,
    CASE
        WHEN c.claim_status = 'APPROVED' THEN COALESCE(c.claim_amount, 0.00)
        ELSE 0.00
    END AS approved_claim_amount,
    CASE
        WHEN c.claim_status IN ('PENDING', 'REJECTED') THEN COALESCE(c.claim_amount, 0.00)
        ELSE 0.00
    END AS pending_rejected_amount
FROM staging.stg_policies p
LEFT JOIN staging.stg_claims c
    ON p.policy_id = c.policy_id;

CREATE INDEX idx_fct_claims_policy_id
    ON analytics.fct_claims (policy_id);

-- ============================================================================
-- 4. Semantic Layer View 1: analytics.sem_loss_ratio_summary
--    Pre-aggregates claims to policy grain so annual_premium is never double-counted.
-- ============================================================================
CREATE OR REPLACE VIEW analytics.sem_loss_ratio_summary AS
WITH policy_claim_totals AS (
    SELECT
        policy_id,
        COUNT(claim_id)              AS claim_count,
        SUM(claim_amount)            AS total_billed_amount,
        SUM(approved_claim_amount)   AS approved_claim_payout,
        SUM(pending_rejected_amount) AS pending_rejected_amount
    FROM analytics.fct_claims
    GROUP BY policy_id
)
SELECT
    COUNT(p.policy_id)                                              AS total_policies,
    SUM(CASE WHEN COALESCE(c.claim_count, 0) > 0 THEN 1 ELSE 0 END) AS policies_with_claims,
    SUM(CASE WHEN COALESCE(c.claim_count, 0) = 0 THEN 1 ELSE 0 END) AS zero_claim_policies,
    COALESCE(SUM(c.claim_count), 0)                                 AS total_claims,
    ROUND(SUM(p.annual_premium), 2)                                 AS total_annual_premium,
    ROUND(COALESCE(SUM(c.total_billed_amount), 0.00), 2)            AS total_billed_amount,
    ROUND(COALESCE(SUM(c.approved_claim_payout), 0.00), 2)          AS approved_claim_payout,
    ROUND(COALESCE(SUM(c.pending_rejected_amount), 0.00), 2)        AS pending_rejected_amount,
    ROUND(
        COALESCE(SUM(c.approved_claim_payout), 0.00)
        / NULLIF(SUM(p.annual_premium), 0.00),
        4
    )                                                               AS loss_ratio,
    ROUND(
        (COALESCE(SUM(c.approved_claim_payout), 0.00)
        / NULLIF(SUM(p.annual_premium), 0.00)) * 100,
        2
    )                                                               AS loss_ratio_pct
FROM analytics.dim_policies p
LEFT JOIN policy_claim_totals c
    ON p.policy_id = c.policy_id;

-- ============================================================================
-- 5. Semantic Layer View 2: analytics.sem_risk_tier_metrics
-- ============================================================================
CREATE OR REPLACE VIEW analytics.sem_risk_tier_metrics AS
WITH policy_claim_totals AS (
    SELECT
        policy_id,
        COUNT(claim_id)              AS claim_count,
        SUM(claim_amount)            AS total_billed_amount,
        SUM(approved_claim_amount)   AS approved_claim_payout,
        SUM(pending_rejected_amount) AS pending_rejected_amount
    FROM analytics.fct_claims
    GROUP BY policy_id
)
SELECT
    rt.risk_tier,
    rt.risk_sort_order,
    COUNT(p.policy_id)                                              AS policy_count,
    SUM(CASE WHEN COALESCE(c.claim_count, 0) = 0 THEN 1 ELSE 0 END) AS zero_claim_policies,
    COALESCE(SUM(c.claim_count), 0)                                 AS claim_count,
    ROUND(SUM(p.annual_premium), 2)                                 AS total_annual_premium,
    ROUND(COALESCE(SUM(c.total_billed_amount), 0.00), 2)            AS total_billed_amount,
    ROUND(COALESCE(SUM(c.approved_claim_payout), 0.00), 2)          AS approved_claim_payout,
    ROUND(COALESCE(SUM(c.pending_rejected_amount), 0.00), 2)        AS pending_rejected_amount,
    ROUND(
        COALESCE(SUM(c.approved_claim_payout), 0.00)
        / NULLIF(SUM(p.annual_premium), 0.00),
        4
    )                                                               AS loss_ratio,
    ROUND(
        (COALESCE(SUM(c.approved_claim_payout), 0.00)
        / NULLIF(SUM(p.annual_premium), 0.00)) * 100,
        2
    )                                                               AS loss_ratio_pct
FROM analytics.dim_policies p
INNER JOIN analytics.dim_risk_tiers rt
    ON p.policy_id = rt.policy_id
LEFT JOIN policy_claim_totals c
    ON p.policy_id = c.policy_id
GROUP BY rt.risk_tier, rt.risk_sort_order
ORDER BY rt.risk_sort_order;

-- ============================================================================
-- 6. Semantic Layer View 3: analytics.sem_regional_performance
--    Uses GROUP BY and HAVING to exclude sparse/unknown regional buckets.
-- ============================================================================
CREATE OR REPLACE VIEW analytics.sem_regional_performance AS
WITH policy_claim_totals AS (
    SELECT
        policy_id,
        COUNT(claim_id)              AS claim_count,
        SUM(claim_amount)            AS total_billed_amount,
        SUM(approved_claim_amount)   AS approved_claim_payout,
        SUM(pending_rejected_amount) AS pending_rejected_amount
    FROM analytics.fct_claims
    GROUP BY policy_id
)
SELECT
    p.region,
    COUNT(p.policy_id)                                              AS policy_count,
    SUM(CASE WHEN COALESCE(c.claim_count, 0) > 0 THEN 1 ELSE 0 END) AS policies_with_claims,
    SUM(CASE WHEN COALESCE(c.claim_count, 0) = 0 THEN 1 ELSE 0 END) AS zero_claim_policies,
    COALESCE(SUM(c.claim_count), 0)                                 AS claim_count,
    ROUND(SUM(p.annual_premium), 2)                                 AS total_annual_premium,
    ROUND(AVG(p.annual_premium), 2)                                 AS avg_annual_premium,
    ROUND(COALESCE(SUM(c.total_billed_amount), 0.00), 2)            AS total_billed_amount,
    ROUND(COALESCE(SUM(c.approved_claim_payout), 0.00), 2)          AS approved_claim_payout,
    ROUND(COALESCE(SUM(c.pending_rejected_amount), 0.00), 2)        AS pending_rejected_amount,
    ROUND(
        COALESCE(SUM(c.approved_claim_payout), 0.00)
        / NULLIF(SUM(p.annual_premium), 0.00),
        4
    )                                                               AS loss_ratio,
    ROUND(
        (COALESCE(SUM(c.approved_claim_payout), 0.00)
        / NULLIF(SUM(p.annual_premium), 0.00)) * 100,
        2
    )                                                               AS loss_ratio_pct
FROM analytics.dim_policies p
LEFT JOIN policy_claim_totals c
    ON p.policy_id = c.policy_id
GROUP BY p.region
HAVING p.region <> 'UNKNOWN'
   AND COUNT(p.policy_id) >= 50
ORDER BY approved_claim_payout DESC;
