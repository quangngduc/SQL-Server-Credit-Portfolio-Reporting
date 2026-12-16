import os
import urllib.parse
import pandas as pd
import pyodbc
from sqlalchemy import create_engine

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DATA_PATH = os.path.join(BASE_DIR, "data", "default of credit card clients.xls")

DRIVER = "ODBC Driver 18 for SQL Server"
SERVER = "localhost"
DATABASE = "CreditPortfolio"

# 1. Read & prepare the 3 relational tables directly from Excel
df = pd.read_excel(DATA_PATH, header=1)

df["max_dlq"] = df[["PAY_0", "PAY_2", "PAY_3", "PAY_4", "PAY_5", "PAY_6"]].max(axis=1)
df["limit_tier"] = pd.cut(
    df["LIMIT_BAL"],
    bins=[0, 50000, 150000, 300000, float("inf")],
    labels=["<=50k", "50k-150k", "150k-300k", ">300k"]
).astype(str)

def map_dpd(pay_0):
    if pay_0 <= 0:
        return "0M_Current"
    elif pay_0 == 1:
        return "1M_Overdue"
    return "2M+_PastDue"

df["dpd_bucket"] = df["PAY_0"].apply(map_dpd)

accounts = df[["ID", "LIMIT_BAL", "AGE", "limit_tier", "default payment next month"]].rename(
    columns={
        "ID": "account_id",
        "LIMIT_BAL": "credit_limit",
        "AGE": "age",
        "default payment next month": "default_flag",
    }
)

statements = df[["ID", "PAY_0", "max_dlq", "BILL_AMT1", "PAY_AMT1", "dpd_bucket"]].rename(
    columns={
        "ID": "account_id",
        "PAY_0": "pay_1",
        "BILL_AMT1": "bill_amt1",
        "PAY_AMT1": "pay_amt1",
    }
)

rules = pd.DataFrame([
    ("0M_Current",  0.75, 0.14, 0.85, 0.18, 0.03),
    ("1M_Overdue",  1.00, 0.34, 0.85, 0.18, 0.04),
    ("2M+_PastDue", 1.50, 0.70, 0.85, 0.18, 0.06),
], columns=["dpd_bucket", "risk_weight", "pd_assumption", "lgd_assumption", "interest_yield", "opex_rate"])

# 2. Create the SQL Server database if it doesn't exist yet
master_conn_str = (
    f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE=master;"
    "Trusted_Connection=yes;TrustServerCertificate=yes;"
)
with pyodbc.connect(master_conn_str, autocommit=True) as conn:
    conn.execute(f"IF DB_ID('{DATABASE}') IS NULL CREATE DATABASE [{DATABASE}];")
print(f"Database '{DATABASE}' is ready.")

# 3. Load the 3 tables directly into SQL Server
db_conn_str = (
    f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE={DATABASE};"
    "Trusted_Connection=yes;TrustServerCertificate=yes;"
)
engine = create_engine(
    f"mssql+pyodbc:///?odbc_connect={urllib.parse.quote_plus(db_conn_str)}",
    fast_executemany=True,
)

for tbl_name, tbl_df in [
    ("accounts", accounts),
    ("monthly_statements", statements),
    ("risk_weight_rules", rules),
]:
    tbl_df.to_sql(tbl_name, engine, if_exists="replace", index=False)
    print(f"Loaded dbo.{tbl_name}: {len(tbl_df):,} rows")

print("Done! Refresh Databases in VS Code's SQL Server sidebar.")
