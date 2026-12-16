# Credit Portfolio RWA, CAR & RAROC Reporting Pipeline (Microsoft SQL Server / T-SQL)

An end-to-end **Microsoft SQL Server (T-SQL)** credit risk and capital governance reporting project built on **30,000 retail credit card accounts** (UCI *Default of Credit Card Clients* dataset).

The pipeline normalizes raw account-level exposure data into a 3-table relational schema and implements **6 production-style T-SQL queries** covering **Data Quality Auditing, Credit Exposure (EAD), Standardized Credit RWA, Capital Adequacy Ratio (CAR), Segment RAROC Ranking, CAR Stress Testing (aligned with Basel III / SBV Circular 14/2025's 10.5% target), and Single-Name Watchlist Monitoring**.

---

## Database Schema (`CreditPortfolio`)

```mermaid
erDiagram
    accounts ||--|| monthly_statements : "account_id"
    risk_weight_rules ||--o{ monthly_statements : "dpd_bucket"

    accounts {
        bigint account_id PK
        bigint credit_limit
        bigint age
        varchar limit_tier
        bigint default_flag
    }
    monthly_statements {
        bigint account_id FK
        bigint pay_1
        bigint max_dlq
        bigint bill_amt1
        bigint pay_amt1
        varchar dpd_bucket FK
    }
    risk_weight_rules {
        varchar dpd_bucket PK
        float risk_weight
        float pd_assumption
        float lgd_assumption
        float interest_yield
        float opex_rate
    }
```

---

## Executive Highlights & Key Insights

1. **Loan Tape Data Quality (Q1):** All **30,000 accounts** pass uniqueness and risk-weight mapping checks (`0` duplicates, `0` unmapped buckets). Flooring **590 overpaid (negative-balance)** accounts at zero yields a clean **Total EAD of NT$ 1,537.38M**.
2. **Disproportionate RWA Consumption by Past-Due Accounts (Q3):** Although `2M+_PastDue` accounts represent only **10.4% of accounts** (3,130 / 30,000), their 150% risk weight causes them to absorb **22.29% of Total Credit RWA** (NT$ 295.56M) and **39.9% of Total Expected Loss** (NT$ 117.24M).
3. **RAROC Capital Allocation Findings (Q4):** Using segment-level empirical default rates (`emp_pd`), 85% LGD, and allocated capital at **10.5% CAR**, only the top 3 performing tiers (`>300k`, `150k-300k`, `50k-150k` in `0M_Current`) generate positive RAROC (**+38.09% to +89.85%**). Notably, even performing **`<=50k | 0M_Current`** accounts produce **negative RAROC (-24.65%)** because their 19.93% observed default rate overwhelms an 18% gross yield.
4. **CAR Stress Test Breach Under Severe Migration (Q5):** With a stylized regulatory capital base of **NT$ 145.00M**:
   - **Base Case:** RWA = **NT$ 1,325.99M** → **CAR = 10.94%** (`+0.44%` buffer — **PASS**)
   - **Adverse (`1M → 150% RW`):** RWA = **NT$ 1,376.33M** → **CAR = 10.54%** (`+0.04%` buffer — **PASS**, near breach)
   - **Severe (Migration + Cured Downgrade):** RWA = **NT$ 1,457.11M** (+9.9% RWA) → **CAR = 9.95%** (`-0.55%` shortfall — **BREACH**)
5. **Single-Name Watchlist Alert (Q6):** Among the top 10 largest `2M+_PastDue` accounts (EAD NT$ 520k–614k), **8 out of 10 defaulted the next month** and **7 out of 10 had already breached their stated credit limit**.

---

## Verified Query Outputs

### Q1 — Data Quality Audit & Total EAD
| total_accounts | unique_accounts | negative_balance_accts | zero_balance_accts | unmapped_rw_accts | past_due_2m_plus_accts | total_ead_m |
|---:|---:|---:|---:|---:|---:|---:|
| 30,000 | 30,000 | 590 | 2,008 | 0 | 3,130 | 1,537.38 |

### Q3 — Credit RWA & Expected Loss by DPD Bucket
| dpd_bucket | accounts | ead_m | rw_pct | rwa_m | rwa_share_pct | expected_loss_m |
|:---|---:|---:|---:|---:|---:|---:|
| `0M_Current` | 23,182 | 1,239.66 | 75% | 929.74 | 70.12% | 147.52 |
| `1M_Overdue` | 3,688 | 100.68 | 100% | 100.68 | 7.59% | 29.10 |
| `2M+_PastDue` | 3,130 | 197.04 | 150% | 295.56 | 22.29% | 117.24 |

### Q4 — RWA Concentration & RAROC Ranking (Top 6 Segments)
| raroc_rank | limit_tier | dpd_bucket | acct_count | emp_pd_pct | rwa_m | pct_of_total_rwa | risk_adj_profit_m | raroc_pct |
|---:|:---|:---|---:|---:|---:|---:|---:|---:|
| 1 | `>300k` | `0M_Current` | 3,958 | 9.32% | 252.70 | 19.06% | +23.84 | +89.85% |
| 2 | `150k-300k` | `0M_Current` | 7,461 | 11.74% | 339.38 | 25.59% | +22.72 | +63.75% |
| 3 | `50k-150k` | `0M_Current` | 6,580 | 14.12% | 247.63 | 18.68% | +9.90 | +38.09% |
| 4 | `<=50k` | `0M_Current` | 5,183 | 19.93% | 90.04 | 6.79% | -2.33 | -24.65% |
| 5 | `150k-300k` | `1M_Overdue` | 1,046 | 26.77% | 30.82 | 2.32% | -2.70 | -83.37% |
| 6 | `>300k` | `1M_Overdue` | 444 | 28.15% | 15.90 | 1.20% | -1.58 | -94.57% |

*(Full 12-segment ranking is saved in [`outputs/q4_raroc_concentration.csv`](outputs/q4_raroc_concentration.csv).)*

### Q5 — CAR Stress Testing Scenarios (Target CAR = 10.50%, Capital = NT$ 145M)
| scenario | total_rwa_m | reg_capital_m | car_pct | buffer_vs_10_5_pct | status |
|:---|---:|---:|---:|---:|:---:|
| Base Case | 1,325.99 | 145.00 | 10.94% | +0.44% | **PASS** |
| Adverse (1M -> 150% RW) | 1,376.33 | 145.00 | 10.54% | +0.04% | **PASS** |
| Severe (Migration + Cured Downgrade) | 1,457.11 | 145.00 | 9.95% | -0.55% | **BREACH** |

---

## SQL Techniques Demonstrated

- **Data Auditing & Cleaning:** `COUNT(DISTINCT ...)`, conditional aggregation (`SUM(CASE WHEN ...)`), `NULLIF`, explicit float/decimal casting to prevent integer division.
- **Relational Joins & Aggregation:** `INNER JOIN`, `LEFT JOIN` (preserving unmapped exposures for audit), `GROUP BY`, `HAVING`, custom tier ordering via `CASE`.
- **Multi-Step Pipelines:** Common Table Expressions (`WITH` CTEs) and `UNION ALL` for stacked stress-testing scenarios.
- **Analytical Window Functions:** `SUM(rwa) OVER ()` for portfolio RWA concentration shares, `RANK() OVER (ORDER BY ...)` for RAROC ranking, and `DENSE_RANK() OVER (ORDER BY ...)` with `TOP 10` for single-name watchlist monitoring.

---

## Repository Structure

```text
├── load_mssql.py                            # Creates CreditPortfolio DB & loads 3 relational tables into SQL Server
├── queries.sql                              # 6 production-style T-SQL queries (Q1–Q6)
├── run_queries.py                           # Executes queries.sql against SQL Server & exports outputs/*.csv
├── requirements.txt                         # Python dependencies
├── data/
│   └── default of credit card clients.xls   # UCI Credit Card Default dataset (N = 30,000)
└── outputs/
    ├── q1_data_quality_audit.csv
    ├── q2_segment_risk_profile.csv
    ├── q3_rwa_and_expected_loss.csv
    ├── q4_raroc_concentration.csv
    ├── q5_car_stress_testing.csv
    └── q6_top10_watchlist.csv
```

---

## How to Run

1. Ensure Microsoft SQL Server (`localhost`) and **ODBC Driver 18 for SQL Server** are installed.
2. Install Python dependencies and load the database:
   ```bash
   pip install -r requirements.txt
   python load_mssql.py
   ```
3. Run queries interactively in **VS Code (`SQL Server (mssql)` extension)** by opening `queries.sql`, connecting to `localhost → CreditPortfolio`, and pressing `Ctrl + Shift + E` — or export all CSV reports at once:
   ```bash
   python run_queries.py
   ```

---

## Author

**Nguyễn Đức Quang** — Actuarial Science, National Economics University (NEU)  
[GitHub](https://github.com/quangngduc) · [LinkedIn](https://www.linkedin.com/in/nguy%E1%BB%85n-%C4%91%E1%BB%A9c-quang-947965182)
