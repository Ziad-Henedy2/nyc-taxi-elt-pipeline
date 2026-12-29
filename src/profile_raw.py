"""Profile raw input files without assuming anything about their columns.

Why: cleaning rules and the warehouse schema should come from what the data
actually contains, not from assumptions. This script profiles every .parquet, .csv
and .json file in a folder, so the same code works for any source added later.

For each file it reports:
  - row count and file size
  - per column: type, null %, approximate distinct count, min, max, average, quartiles
  - five sample rows
It also compares the schema of the Parquet files with each other (schema drift).

Outputs: console report, plus one CSV profile per file in docs/profiles/.

Usage (from the project root):
    python src/profile_raw.py                # profiles data/raw
    python src/profile_raw.py path/to/folder
    python src/profile_raw.py data/raw/weather
"""
import sys
from pathlib import Path

try:
    import duckdb
    import pandas as pd
except ImportError:
    sys.exit("Missing packages. Run:  pip install duckdb pandas")

PROJECT_DIR = Path(__file__).resolve().parent.parent
RAW_DIR = Path(sys.argv[1]) if len(sys.argv) > 1 else PROJECT_DIR / "data" / "raw"
OUT_DIR = PROJECT_DIR / "docs" / "profiles"

READERS = {".parquet": "read_parquet", ".csv": "read_csv_auto", ".json": "read_json_auto"}

pd.set_option("display.width", 250)
pd.set_option("display.max_columns", None)
pd.set_option("display.max_rows", None)
pd.set_option("display.max_colwidth", 40)


def source_sql(path):
    """SQL expression that reads the file, whatever its format."""
    safe_path = path.as_posix().replace("'", "''")
    source = f"{READERS[path.suffix.lower()]}('{safe_path}')"
    if path.suffix.lower() == ".json":
        # Open-Meteo sends one list per variable under "hourly"; this makes one row per hour.
        return f"(SELECT unnest(COLUMNS(*)) FROM (SELECT unnest(hourly) FROM {source}))"
    return source


def profile_file(con, path):
    """Print and save the profile of one file; return its {column: type} schema."""
    src = source_sql(path)
    rows = con.execute(f"SELECT count(*) FROM {src}").fetchone()[0]
    schema = con.execute(f"DESCRIBE SELECT * FROM {src}").df()
    summary = con.execute(f"SUMMARIZE SELECT * FROM {src}").df()
    sample = con.execute(f"SELECT * FROM {src} LIMIT 5").df()

    print("=" * 100)
    print(f"FILE: {path.name}   ({path.stat().st_size / 1_000_000:.1f} MB)")
    print(f"ROWS: {rows:,}    COLUMNS: {len(schema)}")
    print("-" * 100)
    print("PER-COLUMN PROFILE")
    print(summary.drop(columns=["count"], errors="ignore").to_string(index=False))
    print("-" * 100)
    print("5 SAMPLE ROWS")
    print(sample.to_string(index=False))

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    summary.to_csv(OUT_DIR / f"{path.stem}_profile.csv", index=False)

    return dict(zip(schema["column_name"], schema["column_type"]))


def compare_schemas(schemas):
    """Compare each file's columns and types with the previous file's."""
    print("=" * 100)
    print("SCHEMA COMPARISON (each file vs the one before it)")
    names = list(schemas)
    if len(names) < 2:
        print("Only one file, nothing to compare.")
        return
    for prev, curr in zip(names, names[1:]):
        a, b = schemas[prev], schemas[curr]
        added = [c for c in b if c not in a]
        removed = [c for c in a if c not in b]
        retyped = [f"{c}: {a[c]} -> {b[c]}" for c in b if c in a and a[c] != b[c]]
        print(f"{prev}  ->  {curr}")
        print(f"   added   : {added or 'none'}")
        print(f"   removed : {removed or 'none'}")
        print(f"   retyped : {retyped or 'none'}")


def main():
    files = sorted(p for p in RAW_DIR.iterdir() if p.suffix.lower() in READERS)
    if not files:
        sys.exit(f"No .parquet, .csv or .json files found in {RAW_DIR}")

    con = duckdb.connect()
    parquet_schemas = {}
    for path in files:
        schema = profile_file(con, path)
        if path.suffix.lower() == ".parquet":
            parquet_schemas[path.name] = schema

    compare_schemas(parquet_schemas)
    print("=" * 100)
    print(f"Profiles saved in: {OUT_DIR}")


if __name__ == "__main__":
    main()
