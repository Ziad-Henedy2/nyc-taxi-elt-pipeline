"""Run a file of SQL checks against the raw data files.

Three views are available to the queries:
  trips - the yellow_tripdata_*.parquet files in data/raw, stacked with columns
          matched by name (a column missing from a file is NULL for that file);
          the extra column file_month tells which file a row came from
  zones - data/raw/taxi_zone_lookup.csv
  weather - data/raw/weather/open_meteo_*.json, one row per hour (time in GMT), with the winter

A line "-- Files: 2024-12, 2025-01" in the SQL file limits trips to those months, so
its saved results can be reproduced after new months are downloaded. Without that
line every monthly file is read.

Each statement in the SQL file starts with a comment block whose first word is an
identifier (for example "H1a:"), followed by a description. A full run also saves
the results to docs/sql_results/<sql file name>.txt.

Usage (from the project root):
    python src/run_sql.py sql/01_hypothesis_checks.sql          # run everything
    python src/run_sql.py sql/01_hypothesis_checks.sql H1 H4a   # run selected checks
"""
import re
import sys
from pathlib import Path

try:
    import duckdb
    import pandas as pd
except ImportError:
    sys.exit("Missing packages. Run:  pip install duckdb pandas")

PROJECT_DIR = Path(__file__).resolve().parent.parent
RAW_DIR = PROJECT_DIR / "data" / "raw"
RESULTS_DIR = PROJECT_DIR / "docs" / "sql_results"
MAX_ROWS = 60

pd.set_option("display.width", 250)
pd.set_option("display.max_columns", None)
pd.set_option("display.max_colwidth", 60)


def months_in(sql_text):
    """Months listed in the "-- Files:" line, or an empty list if there is none."""
    match = re.search(r"^-- Files:(.*)$", sql_text, re.MULTILINE)
    return re.findall(r"\d{4}-\d{2}", match.group(1)) if match else []


def create_views(con, months=()):
    if months:
        paths = [RAW_DIR / f"yellow_tripdata_{month}.parquet" for month in months]
    else:
        paths = sorted(RAW_DIR.glob("yellow_tripdata_*.parquet"))
    missing = [path.name for path in paths if not path.exists()]
    if missing or not paths:
        sys.exit(f"Missing in {RAW_DIR}: {', '.join(missing) or 'trip files'}. Run:  python download_data.py")
    trips_files = [path.as_posix() for path in paths]
    zones_file = (RAW_DIR / "taxi_zone_lookup.csv").as_posix()
    con.execute(
        f"""
        CREATE VIEW trips AS
        SELECT *, regexp_extract(filename, 'yellow_tripdata_(\\d{{4}}-\\d{{2}})', 1) AS file_month
        FROM read_parquet({trips_files}, union_by_name = true, filename = true)
        """
    )
    con.execute(f"CREATE VIEW zones AS SELECT * FROM read_csv_auto('{zones_file}')")
    weather_files = [path.as_posix() for path in sorted(RAW_DIR.glob("weather/open_meteo_*.json"))]
    if weather_files:
        con.execute(
            f"""
            CREATE VIEW weather AS
            SELECT winter, unnest(COLUMNS(* EXCLUDE winter))
            FROM (SELECT regexp_extract(filename, 'open_meteo_(\\d{{4}}-\\d{{2}})', 1) AS winter, unnest(hourly)
                  FROM read_json_auto({weather_files}, filename = true))
            """
        )


def load_statements(sql_path):
    """Return (comment lines, SQL text) for every statement in the file.

    The comment block directly above a statement (no blank line in between) is
    its description; the first word of that block is its identifier.
    """
    statements = []
    for chunk in sql_path.read_text(encoding="utf-8").split(";"):
        comments, body = [], []
        for line in chunk.splitlines():
            stripped = line.strip()
            if stripped.startswith("--"):
                comments.append(stripped.lstrip("-").strip())
            elif not stripped:
                if not body:
                    comments = []
            else:
                body.append(line)
        if body:
            statements.append((comments, "\n".join(body)))
    return statements


def selected(statement_id, filters):
    """True if no filter is given, or the id matches a filter (H1 matches H1a, not H10)."""
    return not filters or any(re.fullmatch(f + r"[a-z]?", statement_id) for f in filters)


def main():
    if len(sys.argv) < 2:
        sys.exit("Usage: python src/run_sql.py <sql file> [check ids ...]")
    sql_path = Path(sys.argv[1])
    filters = sys.argv[2:]

    con = duckdb.connect()
    create_views(con, months_in(sql_path.read_text(encoding="utf-8")))

    output = []

    def emit(text=""):
        print(text)
        output.append(text)

    for comments, body in load_statements(sql_path):
        statement_id = comments[0].split()[0].rstrip(":") if comments else "?"
        if not selected(statement_id, filters):
            continue
        emit("=" * 100)
        for line in comments:
            emit(line)
        emit("-" * 100)
        result = con.execute(body).df()
        emit(result.head(MAX_ROWS).to_string(index=False))
        if len(result) > MAX_ROWS:
            emit(f"... {len(result) - MAX_ROWS} more rows")

    if not filters:
        RESULTS_DIR.mkdir(parents=True, exist_ok=True)
        target = RESULTS_DIR / f"{sql_path.stem}.txt"
        target.write_text("\n".join(output) + "\n", encoding="utf-8")
        print(f"\nResults saved in: {target}")


if __name__ == "__main__":
    main()
