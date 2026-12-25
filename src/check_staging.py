"""Compare the staging tables with the raw files, column by column.

For every loaded month and every column the non-null count is compared, and for numbers
the sum, for timestamps and text the minimum and maximum. The files are read with DuckDB
and the tables with PostgreSQL, so an error in the loader cannot hide itself.
The result is saved to docs/staging_check.txt; the exit code is 1 if anything differs.

Usage (from the project root):
    python src/check_staging.py
"""
import math
import sys

import duckdb

from db import PROJECT_DIR, connect

RAW_DIR = PROJECT_DIR / "data" / "raw"
OUTPUT = PROJECT_DIR / "docs" / "staging_check.txt"
NUMBERS = ("INTEGER", "BIGINT", "DOUBLE")


def measures(columns, collate=""):
    """List of the values to compare. PostgreSQL needs COLLATE "C" to order text like DuckDB."""
    parts = ["count(*)"]
    for name, column_type in columns:
        parts.append(f"count({name})")
        if column_type in NUMBERS:
            parts.append(f"sum({name})")
        elif column_type == "VARCHAR":
            parts += [f"min({name}{collate})", f"max({name}{collate})"]
        else:
            parts += [f"min({name})", f"max({name})"]
    return parts


def same(a, b):
    if a is None or b is None or isinstance(a, str) or not hasattr(a, "__float__"):
        return a == b
    # Sums of doubles depend on the order of the rows in the last digits.
    return math.isclose(float(a), float(b), rel_tol=1e-9, abs_tol=1e-6)


def main():
    duck = duckdb.connect()
    con = connect()
    lines, failed = [], False
    with con, con.cursor() as cur:
        cur.execute("SELECT DISTINCT file_name FROM staging.load_log WHERE file_name LIKE 'yellow%' ORDER BY file_name")
        for (file_name,) in cur.fetchall():
            month = file_name.removeprefix("yellow_tripdata_").removesuffix(".parquet")
            source = f"read_parquet('{(RAW_DIR / file_name).as_posix()}')"
            columns = [row[:2] for row in duck.execute(f"DESCRIBE SELECT * FROM {source}").fetchall()]
            names = measures(columns)
            in_file = duck.execute(f"SELECT {', '.join(names)} FROM {source}").fetchone()
            select = ", ".join(measures(columns, collate=' COLLATE "C"'))
            cur.execute(f"SELECT {select} FROM staging.yellow_trips WHERE file_month = %s", (month,))
            in_table = cur.fetchone()
            differences = [i for i, pair in enumerate(zip(in_file, in_table)) if not same(*pair)]
            failed = failed or bool(differences)
            lines.append(
                f"{month}  file {in_file[0]:>9,}  staging {in_table[0]:>9,}  columns {len(columns)}"
                f"  values compared {len(in_file)}  different {len(differences)}"
            )
            lines += [f"    {names[i]}: file {in_file[i]}, staging {in_table[i]}" for i in differences]
        cur.execute("SELECT count(*) FROM staging.yellow_trips")
        lines.append(f"rows in staging.yellow_trips: {cur.fetchone()[0]:,}")
    print("\n".join(lines))
    OUTPUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
