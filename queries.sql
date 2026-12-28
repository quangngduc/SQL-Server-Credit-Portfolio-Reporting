SET NOCOUNT ON;

-- Stop before replacing the report if the input is incomplete.
IF (SELECT COUNT(*) FROM dbo.raw_credit) <> 30000
    THROW 50001, 'Expected 30,000 accounts.', 1;

IF EXISTS (SELECT 1 FROM dbo.raw_credit WHERE credit_limit <= 0 OR default_flag NOT IN (0, 1))
    THROW 50002, 'Invalid credit limit or default flag.', 1;

DROP TABLE IF EXISTS dbo.risk_report;
DROP TABLE IF EXISTS dbo.clean_credit;

-- Negative bills are credit balances, so exposure cannot fall below zero.
SELECT account_id, default_flag,
    CASE WHEN credit_limit <= 50000 THEN '<=50k'
         WHEN credit_limit <= 150000 THEN '50k-150k'
         WHEN credit_limit <= 300000 THEN '150k-300k'
         ELSE '>300k' END AS limit_tier,
    CASE WHEN pay_status <= 0 THEN 'Current'
         WHEN pay_status = 1 THEN '1 month overdue'
         ELSE '2+ months overdue' END AS payment_status,
    CAST(CASE WHEN bill > 0 THEN bill ELSE 0 END AS float) AS exposure
INTO dbo.clean_credit
FROM dbo.raw_credit;

-- Estimate default probability from each group's observed default rate.
WITH segments AS (
    SELECT limit_tier, payment_status, COUNT(*) AS accounts,
           SUM(exposure) AS ead, AVG(CAST(default_flag AS float)) AS pd
    FROM dbo.clean_credit
    GROUP BY limit_tier, payment_status
),
metrics AS (
    SELECT *,
        ead * CASE payment_status WHEN 'Current' THEN 0.75
                  WHEN '1 month overdue' THEN 1.00 ELSE 1.50 END AS rwa,
        ead * pd * 0.85 AS expected_loss,
        ead * CASE payment_status WHEN 'Current' THEN 0.03
                  WHEN '1 month overdue' THEN 0.04 ELSE 0.06 END AS expenses
    FROM segments
)
SELECT limit_tier, payment_status, accounts, pd, ead, rwa, expected_loss,
       (ead * 0.18 - expenses - expected_loss) / NULLIF(rwa * 0.105, 0) AS raroc
INTO dbo.risk_report
FROM metrics;

-- Keep full precision until the final display.
SELECT payment_status, limit_tier, accounts, ROUND(100 * pd, 2) AS default_pct,
       ROUND(rwa, 2) AS rwa_ntd, ROUND(expected_loss, 2) AS expected_loss_ntd,
       ROUND(100 * raroc, 2) AS raroc_pct
FROM dbo.risk_report
ORDER BY raroc DESC;

SELECT SUM(accounts) AS accounts, ROUND(SUM(rwa), 2) AS rwa_ntd,
       ROUND(SUM(expected_loss), 2) AS expected_loss_ntd,
       ROUND(100.0 * 145000000 / NULLIF(SUM(rwa), 0), 2) AS car_pct
FROM dbo.risk_report;