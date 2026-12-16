import os
import urllib.parse
import pandas as pd
from sqlalchemy import create_engine, text

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
SQL_PATH = os.path.join(BASE_DIR, "queries.sql")
OUT_DIR = os.path.join(BASE_DIR, "outputs")
os.makedirs(OUT_DIR, exist_ok=True)

DRIVER = "ODBC Driver 18 for SQL Server"
SERVER = "localhost"
DATABASE = "CreditPortfolio"

db_conn_str = (
    f"DRIVER={{{DRIVER}}};SERVER={SERVER};DATABASE={DATABASE};"
    "Trusted_Connection=yes;TrustServerCertificate=yes;"
)
engine = create_engine(f"mssql+pyodbc:///?odbc_connect={urllib.parse.quote_plus(db_conn_str)}")

QUERY_NAMES = [
    ("q1_data_quality_audit", "Q1: Data Quality Audit & Total EAD"),
    ("q2_segment_risk_profile", "Q2: Portfolio Risk Profile by Segment"),
    ("q3_rwa_and_expected_loss", "Q3: Credit RWA & Expected Loss by DPD Bucket"),
    ("q4_raroc_concentration", "Q4: RWA Concentration & RAROC Ranking"),
    ("q5_car_stress_testing", "Q5: CAR Stress Testing Scenarios"),
    ("q6_top10_watchlist", "Q6: Top-10 High-Risk Watchlist Exposures"),
]

with open(SQL_PATH, "r", encoding="utf-8") as f:
    raw_sql = f.read()

queries = []
for chunk in raw_sql.split(";"):
    non_comment = [
        line for line in chunk.splitlines()
        if line.strip() and not line.strip().startswith("--")
    ]
    if non_comment:
        queries.append(chunk.strip())

with engine.connect() as conn:
    for idx, q in enumerate(queries):
        slug, title = QUERY_NAMES[idx] if idx < len(QUERY_NAMES) else (f"q{idx+1}", f"Query {idx+1}")
        df = pd.read_sql_query(text(q), conn)
        csv_path = os.path.join(OUT_DIR, f"{slug}.csv")
        df.to_csv(csv_path, index=False)
        print(f"\n{'='*80}\n{title}\n{'='*80}")
        print(df.to_string(index=False))
