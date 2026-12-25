"""Load the raw files unchanged into the PostgreSQL staging tables.

Each file is loaded in one transaction together with its row in staging.load_log: it is
either complete or not there at all. A file that is already in the log is skipped.

Usage (from the project root):
    python src/load_staging.py                     # every file that is not loaded yet
    python src/load_staging.py 2025-01             # only this month
    python src/load_staging.py --reload 2025-01    # replace this month
"""
import argparse
import io
import sys
from datetime import datetime, timezone

import pyarrow as pa
import pyarrow.csv as pa_csv
import pyarrow.parquet as pq

from db import PROJECT_DIR, connect

RAW_DIR = PROJECT_DIR / "data" / "raw"
ZONES_FILE = RAW_DIR / "taxi_zone_lookup.csv"
BATCH_ROWS = 200_000


def is_loaded(cur, file_name):
    cur.execute("SELECT EXISTS (SELECT 1 FROM staging.load_log WHERE file_name = %s)", (file_name,))
    return cur.fetchone()[0]


def write_log(cur, file_name, rows, started_at):
    cur.execute(
        "INSERT INTO staging.load_log (file_name, rows_loaded, started_at, finished_at) VALUES (%s, %s, %s, %s)",
        (file_name, rows, started_at, datetime.now(timezone.utc)),
    )


def check_columns(cur, parquet):
    """Stop if the file has a column that staging does not know: it would be lost silently."""
    cur.execute(
        "SELECT column_name FROM information_schema.columns WHERE table_schema = 'staging' AND table_name = 'yellow_trips'"
    )
    known = {name for (name,) in cur.fetchall()}
    unknown = [name for name in parquet.schema_arrow.names if name.lower() not in known]
    if unknown:
        raise ValueError(f"columns missing from staging.yellow_trips: {', '.join(unknown)}")


def copy_batches(cur, parquet, partition, month):
    """COPY the file in batches, so that it never has to fit in memory as a whole."""
    columns = ", ".join(["file_month", "source_row"] + [name.lower() for name in parquet.schema_arrow.names])
    copied = 0
    for batch in parquet.iter_batches(batch_size=BATCH_ROWS):
        table = pa.Table.from_batches([batch])
        table = table.add_column(0, "source_row", pa.array(range(copied + 1, copied + len(batch) + 1), pa.int64()))
        table = table.add_column(0, "file_month", pa.repeat(month, len(batch)))
        buffer = io.BytesIO()
        pa_csv.write_csv(table, buffer, pa_csv.WriteOptions(include_header=False))
        buffer.seek(0)
        cur.copy_expert(f"COPY {partition} ({columns}) FROM STDIN WITH (FORMAT csv)", buffer)
        copied += len(batch)


def load_month(con, path):
    month = path.stem.removeprefix("yellow_tripdata_")
    partition = f"staging.yellow_trips_{month.replace('-', '_')}"
    parquet = pq.ParquetFile(path)
    started_at = datetime.now(timezone.utc)
    # Committed on its own: creating a partition locks the parent table.
    with con, con.cursor() as cur:
        check_columns(cur, parquet)
        cur.execute(f"CREATE TABLE IF NOT EXISTS {partition} PARTITION OF staging.yellow_trips FOR VALUES IN ('{month}')")
    with con, con.cursor() as cur:
        cur.execute(f"TRUNCATE {partition}")
        copy_batches(cur, parquet, partition, month)
        cur.execute(f"SELECT count(*) FROM {partition}")
        rows = cur.fetchone()[0]
        if rows != parquet.metadata.num_rows:
            raise ValueError(f"{path.name}: {parquet.metadata.num_rows} rows in the file, {rows} loaded")
        write_log(cur, path.name, rows, started_at)
    return rows


def load_zones(con, path):
    started_at = datetime.now(timezone.utc)
    with con, con.cursor() as cur, open(path, encoding="utf-8") as file:
        cur.execute("TRUNCATE staging.taxi_zones")
        cur.copy_expert("COPY staging.taxi_zones FROM STDIN WITH (FORMAT csv, HEADER)", file)
        rows = cur.rowcount
        write_log(cur, path.name, rows, started_at)
    return rows


def main():
    parser = argparse.ArgumentParser(description="Load the raw files into PostgreSQL staging.")
    parser.add_argument("months", nargs="*", help="months to load, for example 2025-01 (default: all)")
    parser.add_argument("--reload", action="store_true", help="replace the given months even if they are loaded")
    args = parser.parse_args()
    if args.reload and not args.months:
        parser.error("--reload needs at least one month")

    if args.months:
        files = [RAW_DIR / f"yellow_tripdata_{month}.parquet" for month in args.months]
    else:
        files = sorted(RAW_DIR.glob("yellow_tripdata_*.parquet"))
    missing = [path.name for path in [ZONES_FILE, *files] if not path.exists()]
    if missing or not files:
        sys.exit(f"Missing in {RAW_DIR}: {', '.join(missing) or 'trip files'}. Run:  python download_data.py")

    con = connect()
    with con, con.cursor() as cur:
        cur.execute((PROJECT_DIR / "sql" / "create_staging.sql").read_text(encoding="utf-8"))

    for path in [ZONES_FILE, *files]:
        with con, con.cursor() as cur:
            loaded = is_loaded(cur, path.name)
        if loaded and not (args.reload and path != ZONES_FILE):
            print(f"skip (already loaded): {path.name}", flush=True)
            continue
        started = datetime.now()
        rows = load_zones(con, path) if path == ZONES_FILE else load_month(con, path)
        print(f"loaded {path.name}: {rows:,} rows in {(datetime.now() - started).total_seconds():.0f} s", flush=True)
    con.close()


if __name__ == "__main__":
    main()
