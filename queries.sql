/* ============================================================================
   Project: Credit Portfolio RWA, CAR & RAROC Reporting Pipeline (T-SQL)
   Database: CreditPortfolio (Microsoft SQL Server)
   Tables:   dbo.accounts, dbo.monthly_statements, dbo.risk_weight_rules
   Author:   Nguyễn Đức Quang
   ============================================================================ */

-- ============================================================================
-- Q1: Data Quality Audit & Total Exposure at Default (EAD)
-- Purpose: Audit loan tape integrity (duplicates, negative/zero balances,
--          unmapped risk buckets) and floor negative balances at 0 for EAD.
-- ============================================================================
SELECT
    COUNT(*)                                                                 AS total_accounts,
    COUNT(DISTINCT s.account_id)                                             AS unique_accounts,
    SUM(CASE WHEN s.bill_amt1 < 0 THEN 1 ELSE 0 END)                         AS negative_balance_accts,
    SUM(CASE WHEN s.bill_amt1 = 0 THEN 1 ELSE 0 END)                         AS zero_balance_accts,
    SUM(CASE WHEN r.risk_weight IS NULL THEN 1 ELSE 0 END)                   AS unmapped_rw_accts,
    SUM(CASE WHEN s.pay_1 >= 2 THEN 1 ELSE 0 END)                            AS past_due_2m_plus_accts,
    CAST(ROUND(
        SUM(CASE WHEN s.bill_amt1 > 0 THEN CAST(s.bill_amt1 AS FLOAT) ELSE 0.0 END) / 1000000.0, 2
    ) AS DECIMAL(18, 2))                                                     AS total_ead_m
FROM dbo.monthly_statements AS s
LEFT JOIN dbo.risk_weight_rules AS r
    ON s.dpd_bucket = r.dpd_bucket;


-- ============================================================================
-- Q2: Credit Portfolio Risk Profile by Limit Tier & DPD Bucket
-- Purpose: Segment exposure, credit utilization, and observed default rate,
--          filtering statistically tiny buckets via HAVING.
-- ============================================================================
SELECT
    a.limit_tier,
    s.dpd_bucket,
    COUNT(*)                                                                 AS acct_count,
    CAST(ROUND(
        SUM(CASE WHEN s.bill_amt1 > 0 THEN CAST(s.bill_amt1 AS FLOAT) ELSE 0.0 END) / 1000000.0, 2
    ) AS DECIMAL(18, 2))                                                     AS ead_m,
    CAST(ROUND(
        100.0 * SUM(CASE WHEN s.bill_amt1 > 0 THEN CAST(s.bill_amt1 AS FLOAT) ELSE 0.0 END)
              / NULLIF(SUM(CAST(a.credit_limit AS FLOAT)), 0.0), 2
    ) AS DECIMAL(10, 2))                                                     AS util_pct,
    CAST(ROUND(
        100.0 * SUM(CAST(a.default_flag AS FLOAT)) / COUNT(*), 2
    ) AS DECIMAL(10, 2))                                                     AS observed_dr_pct
FROM dbo.accounts AS a
INNER JOIN dbo.monthly_statements AS s
    ON a.account_id = s.account_id
GROUP BY a.limit_tier, s.dpd_bucket
HAVING COUNT(*) >= 100
ORDER BY
    CASE a.limit_tier
        WHEN '<=50k'     THEN 1
        WHEN '50k-150k'  THEN 2
        WHEN '150k-300k' THEN 3
        ELSE 4
    END,
    s.dpd_bucket;


-- ============================================================================
-- Q3: Credit RWA, Expected Loss (EL) & Regulatory CAR Breakdown by DPD Bucket
-- Purpose: Compute Standardized Credit RWA (EAD * RW), Expected Loss
--          (EAD * PD * LGD), and RWA share using a CTE + LEFT JOIN.
-- ============================================================================
WITH account_rwa AS (
    SELECT
        s.account_id,
        s.dpd_bucket,
        CASE WHEN s.bill_amt1 > 0 THEN CAST(s.bill_amt1 AS FLOAT) ELSE 0.0 END AS ead,
        r.risk_weight,
        r.pd_assumption,
        r.lgd_assumption
    FROM dbo.monthly_statements AS s
    LEFT JOIN dbo.risk_weight_rules AS r
        ON s.dpd_bucket = r.dpd_bucket
),
bucket_summary AS (
    SELECT
        dpd_bucket,
        COUNT(*)                                                             AS accounts,
        SUM(ead)                                                             AS ead,
        AVG(risk_weight)                                                     AS risk_weight,
        SUM(ead * risk_weight)                                               AS rwa,
        SUM(ead * pd_assumption * lgd_assumption)                            AS expected_loss
    FROM account_rwa
    GROUP BY dpd_bucket
)
SELECT
    dpd_bucket,
    accounts,
    CAST(ROUND(ead / 1000000.0, 2) AS DECIMAL(18, 2))                        AS ead_m,
    CAST(ROUND(risk_weight * 100.0, 0) AS INT)                               AS rw_pct,
    CAST(ROUND(rwa / 1000000.0, 2) AS DECIMAL(18, 2))                        AS rwa_m,
    CAST(ROUND(100.0 * rwa / SUM(rwa) OVER (), 2) AS DECIMAL(10, 2))         AS rwa_share_pct,
    CAST(ROUND(expected_loss / 1000000.0, 2) AS DECIMAL(18, 2))              AS expected_loss_m
FROM bucket_summary
ORDER BY rw_pct;


-- ============================================================================
-- Q4: RWA Concentration & RAROC Ranking by Segment (Window Functions)
-- Purpose: Evaluate Risk-Adjusted Return on Capital (RAROC) across segments
--          using segment-level empirical default rates (PD) and 85% LGD.
--          Allocated Capital = Segment RWA * 10.5% (SBV Circular 14/2025 CAR).
-- ============================================================================
WITH seg_raw AS (
    SELECT
        a.limit_tier,
        s.dpd_bucket,
        COUNT(*)                                                                                 AS acct_count,
        SUM(CAST(a.default_flag AS FLOAT)) / COUNT(*)                                            AS emp_pd,
        SUM(CASE WHEN s.bill_amt1 > 0 THEN CAST(s.bill_amt1 AS FLOAT) ELSE 0.0 END)              AS ead,
        AVG(r.risk_weight)                                                                       AS rw,
        AVG(r.lgd_assumption)                                                                    AS lgd,
        AVG(r.interest_yield)                                                                    AS yield_rate,
        AVG(r.opex_rate)                                                                         AS opex_rate
    FROM dbo.accounts AS a
    INNER JOIN dbo.monthly_statements AS s
        ON a.account_id = s.account_id
    INNER JOIN dbo.risk_weight_rules AS r
        ON s.dpd_bucket = r.dpd_bucket
    GROUP BY a.limit_tier, s.dpd_bucket
),
seg_metrics AS (
    SELECT
        limit_tier,
        dpd_bucket,
        acct_count,
        emp_pd,
        ead,
        ead * rw                                                                                 AS rwa,
        ead * yield_rate                                                                         AS rev,
        ead * opex_rate                                                                          AS opex,
        ead * emp_pd * lgd                                                                       AS el
    FROM seg_raw
)
SELECT
    RANK() OVER (ORDER BY (rev - opex - el) / NULLIF(rwa * 0.105, 0.0) DESC)                     AS raroc_rank,
    limit_tier,
    dpd_bucket,
    acct_count,
    CAST(ROUND(emp_pd * 100.0, 2) AS DECIMAL(10, 2))                                             AS emp_pd_pct,
    CAST(ROUND(rwa / 1000000.0, 2) AS DECIMAL(18, 2))                                            AS rwa_m,
    CAST(ROUND(100.0 * rwa / SUM(rwa) OVER (), 2) AS DECIMAL(10, 2))                             AS pct_of_total_rwa,
    CAST(ROUND((rev - opex - el) / 1000000.0, 2) AS DECIMAL(18, 2))                              AS risk_adj_profit_m,
    CAST(ROUND(100.0 * (rev - opex - el) / NULLIF(rwa * 0.105, 0.0), 2) AS DECIMAL(10, 2))       AS raroc_pct
FROM seg_metrics
ORDER BY raroc_rank;


-- ============================================================================
-- Q5: CAR Stress Testing Scenarios vs. SBV Circular 14/2025 Target (10.5%)
-- Purpose: Compare Base, Adverse, and Severe credit migration shocks on
--          Total RWA and CAR (Stylized Regulatory Capital = NT$ 145M).
-- ============================================================================
WITH base_exposure AS (
    SELECT
        s.account_id,
        s.dpd_bucket,
        s.max_dlq,
        CASE WHEN s.bill_amt1 > 0 THEN CAST(s.bill_amt1 AS FLOAT) ELSE 0.0 END AS ead,
        r.risk_weight                                                          AS base_rw
    FROM dbo.monthly_statements AS s
    LEFT JOIN dbo.risk_weight_rules AS r
        ON s.dpd_bucket = r.dpd_bucket
),
scenarios AS (
    -- Scenario 1: Base Case (Current Standardized risk weights: 75% / 100% / 150%)
    SELECT
        1                                         AS scenario_id,
        'Base Case'                               AS scenario,
        SUM(ead * base_rw)                        AS total_rwa
    FROM base_exposure

    UNION ALL

    -- Scenario 2: Adverse (All 1M_Overdue accounts migrate to 150% RW)
    SELECT
        2                                         AS scenario_id,
        'Adverse (1M -> 150% RW)'                 AS scenario,
        SUM(ead * CASE
            WHEN dpd_bucket = '1M_Overdue' THEN 1.50
            ELSE base_rw
        END)                                      AS total_rwa
    FROM base_exposure

    UNION ALL

    -- Scenario 3: Severe (1M -> 150% RW + cured 0M accounts w/ max_dlq >= 2 -> 100% RW + 2M+ -> 175% RW)
    SELECT
        3                                         AS scenario_id,
        'Severe (Migration + Cured Downgrade)'    AS scenario,
        SUM(ead * CASE
            WHEN dpd_bucket = '2M+_PastDue' THEN 1.75
            WHEN dpd_bucket = '1M_Overdue'  THEN 1.50
            WHEN dpd_bucket = '0M_Current' AND max_dlq >= 2 THEN 1.00
            ELSE base_rw
        END)                                      AS total_rwa
    FROM base_exposure
)
SELECT
    scenario,
    CAST(ROUND(total_rwa / 1000000.0, 2) AS DECIMAL(18, 2))                  AS total_rwa_m,
    CAST(145.00 AS DECIMAL(10, 2))                                           AS reg_capital_m,
    CAST(ROUND(100.0 * 145.0 / (total_rwa / 1000000.0), 2) AS DECIMAL(10, 2)) AS car_pct,
    CAST(ROUND(100.0 * 145.0 / (total_rwa / 1000000.0) - 10.50, 2) AS DECIMAL(10, 2)) AS buffer_vs_10_5_pct,
    CASE
        WHEN 100.0 * 145.0 / (total_rwa / 1000000.0) >= 10.50 THEN 'PASS'
        ELSE 'BREACH'
    END                                                                      AS status
FROM scenarios
ORDER BY scenario_id;


-- ============================================================================
-- Q6: Top-10 High-Risk Watchlist Exposures (Large Past-Due Accounts)
-- Purpose: Identify top single-name exposures in 2M+_PastDue for credit
--          committee escalation and concentration monitoring.
-- ============================================================================
SELECT TOP 10
    DENSE_RANK() OVER (ORDER BY s.bill_amt1 DESC)                            AS exposure_rank,
    a.account_id,
    a.limit_tier,
    s.dpd_bucket,
    s.pay_1                                                                  AS months_overdue,
    s.max_dlq                                                                AS worst_6m_dlq,
    a.credit_limit,
    s.bill_amt1                                                              AS ead,
    CAST(ROUND(s.bill_amt1 * r.risk_weight, 0) AS BIGINT)                    AS rwa,
    a.default_flag                                                           AS defaulted_next_mo
FROM dbo.accounts AS a
INNER JOIN dbo.monthly_statements AS s
    ON a.account_id = s.account_id
INNER JOIN dbo.risk_weight_rules AS r
    ON s.dpd_bucket = r.dpd_bucket
WHERE s.dpd_bucket = '2M+_PastDue'
  AND s.bill_amt1 > 0
ORDER BY s.bill_amt1 DESC;
