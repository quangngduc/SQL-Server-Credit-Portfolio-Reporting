"""Load the workbook, run the SQL report and save both result sets."""
import csv
from pathlib import Path

import pyodbc
import xlrd

ROOT = Path(__file__).resolve().parent
SERVER = "localhost"
DATABASE = "CreditPortfolioSimple"
CONNECTION = (
    f"DRIVER={{ODBC Driver 18 for SQL Server}};SERVER={SERVER};"
    "Trusted_Connection=yes;TrustServerCertificate=yes;"
)

book = xlrd.open_workbook(str(ROOT / "data" / "default of credit card clients.xls"))
sheet = book.sheet_by_index(0)
fields = ["ID", "LIMIT_BAL", "PAY_0", "BILL_AMT1", "default payment next month"]
columns = [sheet.row_values(1).index(name) for name in fields]
rows = [tuple(sheet.cell_value(i, j) for j in columns) for i in range(2, sheet.nrows)]

with pyodbc.connect(CONNECTION + "DATABASE=master;", autocommit=True) as master:
    master.execute(f"IF DB_ID('{DATABASE}') IS NULL CREATE DATABASE [{DATABASE}]")

with pyodbc.connect(CONNECTION + f"DATABASE={DATABASE};") as db:
    cursor = db.cursor()
    cursor.execute("""
        DROP TABLE IF EXISTS dbo.raw_credit;
        CREATE TABLE dbo.raw_credit (
            account_id int PRIMARY KEY,
            credit_limit int NOT NULL,
            pay_status int NOT NULL,
            bill int NOT NULL,
            default_flag int NOT NULL
        );
    """)
    cursor.fast_executemany = True
    cursor.executemany("INSERT INTO dbo.raw_credit VALUES (?, ?, ?, ?, ?)", rows)
    cursor.execute((ROOT / "queries.sql").read_text(encoding="utf-8"))

    output = ROOT / "outputs"
    output.mkdir(exist_ok=True)
    for name in ["segments", "portfolio"]:
        with (output / f"{name}.csv").open("w", newline="", encoding="utf-8") as file:
            writer = csv.writer(file)
            writer.writerow([column[0] for column in cursor.description])
            writer.writerows(cursor.fetchall())
        cursor.nextset()

print(f"Processed {len(rows):,} accounts. Reports saved in {output}")
