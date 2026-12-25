"""Split the staging trips into clean.trips and clean.rejected_trips.

The rules are in sql/clean_month.sql. Each month is replaced in one transaction, which is
committed only if clean rows + rejected rows = staging rows. Running it again gives the
same result.

Usage (from the project root):
    python src/clean_trips.py             # every month in staging
    python src/clean_trips.py 2025-01     # only this month
"""
import sys
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime

from db import PROJECT_DIR, connect

SQL_DIR = PROJECT_DIR / "sql"
MONTHS_AT_ONCE = 2


def read_sql(name):
    return (SQL_DIR / name).read_text(encoding="utf-8")


def clean_month(month):
    started = datetime.now()
    partition = f"clean.trips_{month.replace('-', '_')}"
    con = connect()
    try:
        with con, con.cursor() as cur:
            cur.execute("SET LOCAL work_mem = '128MB'")
            cur.execute(f"TRUNCATE {partition}")
            cur.execute(read_sql("clean_month.sql"), {"month": month})
            cur.execute(
                f"""SELECT (SELECT count(*) FROM staging.yellow_trips WHERE file_month = %(month)s),
                           (SELECT count(*) FROM {partition}),
                           (SELECT count(*) FROM clean.rejected_trips WHERE file_month = %(month)s)""",
                {"month": month},
            )
            staged, kept, rejected = cur.fetchone()
            if kept + rejected != staged:
                raise ValueError(f"{month}: {kept} kept + {rejected} rejected is not {staged} staging rows")
    finally:
        con.close()
    seconds = (datetime.now() - started).total_seconds()
    return f"{month}: {kept:,} kept + {rejected:,} rejected = {staged:,} staging rows ({seconds:.0f} s)"


def main():
    con = connect()
    with con, con.cursor() as cur:
        cur.execute("SELECT DISTINCT file_name FROM staging.load_log WHERE file_name LIKE 'yellow%' ORDER BY file_name")
        loaded = [name.removeprefix("yellow_tripdata_").removesuffix(".parquet") for (name,) in cur.fetchall()]
    months = sys.argv[1:] or loaded
    unknown = [month for month in months if month not in loaded]
    if unknown or not months:
        sys.exit(f"Not in staging: {', '.join(unknown) or 'any month'}. Run:  python src/load_staging.py")

    with con, con.cursor() as cur:
        cur.execute(read_sql("create_clean.sql"))
        for month in months:
            cur.execute(
                f"CREATE TABLE IF NOT EXISTS clean.trips_{month.replace('-', '_')} "
                f"PARTITION OF clean.trips FOR VALUES IN ('{month}')"
            )
    with con, con.cursor() as cur:
        cur.execute("SET LOCAL work_mem = '256MB'")
        cur.execute(read_sql("build_reversal_pairs.sql"))
        cur.execute("SELECT count(*) FROM clean.reversal_pairs")
        print(f"reversal pairs: {cur.fetchone()[0]:,}", flush=True)
    con.close()

    with ThreadPoolExecutor(MONTHS_AT_ONCE) as pool:
        for line in pool.map(clean_month, months):
            print(line, flush=True)


if __name__ == "__main__":
    main()
