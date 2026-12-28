# Credit Portfolio Reporting with SQL Server

Python loads 30,000 [UCI credit card accounts](https://archive.ics.uci.edu/dataset/350/default+of+credit+card+clients) into SQL Server. [T-SQL](queries.sql) cleans the data and compares risk-adjusted returns by credit limit and payment status across three tables: `raw_credit`, `clean_credit` and `risk_report`.

## Results

[Portfolio totals](outputs/portfolio.csv) include all 30,000 accounts.

| Metric | Result |
| --- | ---: |
| Risk-weighted assets (RWA) | NT$1,325.99 million |
| Expected loss | NT$276.29 million |
| Capital adequacy ratio (CAR) | 10.94% |

Among accounts with current payments, risk-adjusted return on capital (RAROC) was **89.85%** for limits above NT$300,000 and **−24.65%** for limits up to NT$50,000. [View all 12 segments](outputs/segments.csv).

The model uses observed next-month default rates, 85% loss given default, an 18% yield, and capital allocation of 10.5% of RWA. CAR assumes NT$145 million in capital.

## Run locally

Use Python 3, local SQL Server with Windows authentication, and Microsoft ODBC Driver 18 for SQL Server.

```powershell
python -m pip install -r requirements.txt
python load_mssql.py
```

The script creates `CreditPortfolioSimple` if needed. Each run replaces its three project tables and refreshes both CSV reports.
