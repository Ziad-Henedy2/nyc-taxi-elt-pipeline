"""Build the star schema (schema mart) from clean.trips.

Each month is filled in a separate table without constraints. Then, in one transaction, it
gets its keys and replaces the old partition of mart.fact_trips. Checking the foreign keys
once for the whole table is much less work than once per inserted row.

Two months are filled at the same time, but only one is swapped in at a time: the swap
locks the dimensions and the fact table, and two swaps together end in a deadlock.

Usage (from the project root):
    python src/build_mart.py             # every month in clean.trips
    python src/build_mart.py 2025-01     # only this month
"""
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

from db import PROJECT_DIR, connect

SQL_DIR = PROJECT_DIR / "sql"
MONTHS_AT_ONCE = 2
SWAP_LOCK = 1  # any number works, as long as every build uses the same one
FOREIGN_KEYS = {
    "pickup_date": "dim_date",
    "vendor_id": "dim_vendor",
    "pickup_zone_id": "dim_zone",
    "dropoff_zone_id": "dim_zone",
    "rate_code_id": "dim_rate_code",
    "payment_type_id": "dim_payment_type",
}


def build_month(month):
    started = datetime.now()
    name = f"fact_trips_{month.replace('-', '_')}"
    new = f"mart.{name}_new"
    con = connect()
    try:
        with con, con.cursor() as cur:
            cur.execute(f"DROP TABLE IF EXISTS {new}")  # left over from a build that failed
            cur.execute(f"CREATE TABLE {new} (LIKE mart.fact_trips)")
        with con, con.cursor() as cur:
            fill = (SQL_DIR / "fact_month.sql").read_text(encoding="utf-8").format(table=new)
            cur.execute(fill, {"month": month})
            rows = cur.rowcount
            cur.execute("SELECT count(*) FROM clean.trips WHERE file_month = %s", (month,))
            expected = cur.fetchone()[0]
            if rows != expected:
                raise ValueError(f"{month}: {rows} fact rows, {expected} clean trips")
        with con, con.cursor() as cur:
            cur.execute("SELECT pg_advisory_xact_lock(%s)", (SWAP_LOCK,))
            cur.execute("SET LOCAL maintenance_work_mem = '256MB'")
            constraints = ["ADD PRIMARY KEY (file_month, source_row)", f"ADD CHECK (file_month = '{month}')"]
            constraints += [f"ADD FOREIGN KEY ({column}) REFERENCES mart.{dim}" for column, dim in FOREIGN_KEYS.items()]
            cur.execute(f"ALTER TABLE {new} {', '.join(constraints)}")
            cur.execute(f"DROP TABLE IF EXISTS mart.{name}")
            cur.execute(f"ALTER TABLE {new} RENAME TO {name}")
            cur.execute(f"ALTER TABLE mart.fact_trips ATTACH PARTITION mart.{name} FOR VALUES IN ('{month}')")
        with con, con.cursor() as cur:
            cur.execute(f"ANALYZE mart.{name}")
    finally:
        con.close()
    return f"{month}: {rows:,} trips in mart.fact_trips ({(datetime.now() - started).total_seconds():.0f} s)"


def main():
    con = connect()
    with con, con.cursor() as cur:
        cur.execute("SELECT DISTINCT file_month FROM clean.trips ORDER BY file_month")
        cleaned = [month for (month,) in cur.fetchall()]
    months = sys.argv[1:] or cleaned
    unknown = [month for month in months if month not in cleaned]
    if unknown or not months:
        sys.exit(f"Not in clean.trips: {', '.join(unknown) or 'any month'}. Run:  python src/clean_trips.py")
    with con, con.cursor() as cur:
        cur.execute((SQL_DIR / "create_mart.sql").read_text(encoding="utf-8"))
    con.close()

    with ThreadPoolExecutor(MONTHS_AT_ONCE) as pool:
        for line in pool.map(build_month, months):
            print(line, flush=True)


if __name__ == "__main__":
    main()
