-- 04_business_queries.sql
-- Five practical business queries reading exclusively from analytics.sem_* views.

-- ============================================================================
-- 1. Overall Loss Ratio & Executive Portfolio Summary
-- ============================================================================
SELECT
    total_policies,
    total_claims,
    total_annual_premium,
    total_billed_amount,
    approved_claim_payout,
    pending_rejected_amount,
    loss_ratio,
    loss_ratio_pct
FROM analytics.sem_loss_ratio_summary;

-- ============================================================================
-- 2. Risk Tier Comparison (Policies, Claims, Payouts & Loss Ratio)
-- ============================================================================
SELECT
    risk_tier,
    policy_count,
    claim_count,
    total_annual_premium,
    approved_claim_payout,
    ROUND(approved_claim_payout / NULLIF(policy_count, 0), 2) AS avg_approved_payout_per_policy,
    loss_ratio,
    loss_ratio_pct
FROM analytics.sem_risk_tier_metrics
ORDER BY risk_sort_order;

-- ============================================================================
-- 3. Regional Breakdown (Premiums, Claims & Loss Ratio by Region)
-- ============================================================================
SELECT
    region,
    policy_count,
    claim_count,
    avg_annual_premium,
    total_annual_premium,
    approved_claim_payout,
    pending_rejected_amount,
    loss_ratio,
    loss_ratio_pct
FROM analytics.sem_regional_performance
ORDER BY loss_ratio_pct DESC;

-- ============================================================================
-- 4. Zero-Claim Policy Share (Overall and by Risk Tier)
--    Demonstrates why LEFT JOIN retention of zero-claim policies matters.
-- ============================================================================
SELECT
    'ALL_POLICIES' AS segment,
    0              AS sort_order,
    total_policies AS policy_count,
    zero_claim_policies,
    ROUND((zero_claim_policies * 100.0) / NULLIF(total_policies, 0), 2) AS zero_claim_share_pct
FROM analytics.sem_loss_ratio_summary

UNION ALL

SELECT
    risk_tier AS segment,
    risk_sort_order AS sort_order,
    policy_count,
    zero_claim_policies,
    ROUND((zero_claim_policies * 100.0) / NULLIF(policy_count, 0), 2) AS zero_claim_share_pct
FROM analytics.sem_risk_tier_metrics
ORDER BY sort_order;

-- ============================================================================
-- 5. Claim Status Summary (Approved Payout vs. Pending/Rejected Exposure)
-- ============================================================================
SELECT
    'APPROVED' AS claim_status_group,
    approved_claim_payout AS total_amount,
    ROUND((approved_claim_payout * 100.0) / NULLIF(total_billed_amount, 0), 2) AS pct_of_billed_amount
FROM analytics.sem_loss_ratio_summary

UNION ALL

SELECT
    'PENDING / REJECTED' AS claim_status_group,
    pending_rejected_amount AS total_amount,
    ROUND((pending_rejected_amount * 100.0) / NULLIF(total_billed_amount, 0), 2) AS pct_of_billed_amount
FROM analytics.sem_loss_ratio_summary;
