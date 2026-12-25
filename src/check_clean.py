"""Check the clean layer against staging and report what every rule did.

Checks per month: kept + rejected rows = staging rows, and kept + rejected total_amount =
staging total_amount. Checks over all months: every reversal pair has its negative row
rejected and its original, if kept, marked is_reversed.
The report is saved to docs/cleaning_report.txt; the exit code is 1 if a check fails.

Usage (from the project root):
    python src/check_clean.py
"""
import sys

from db import PROJECT_DIR, connect

OUTPUT = PROJECT_DIR / "docs" / "cleaning_report.txt"

BALANCE = """
WITH staged AS (
    SELECT file_month, count(*) AS n, sum(total_amount::numeric(10, 2)) AS total
    FROM staging.yellow_trips GROUP BY file_month
), kept AS (
    SELECT file_month, count(*) AS n, sum(total_amount) AS total FROM clean.trips GROUP BY file_month
), rejected AS (
    SELECT file_month, count(*) AS n, sum(total_amount::numeric(10, 2)) AS total
    FROM clean.rejected_trips GROUP BY file_month
)
SELECT file_month, s.n AS staging_rows, k.n AS kept, coalesce(r.n, 0) AS rejected,
       round(100.0 * coalesce(r.n, 0) / s.n, 2) AS pct_rejected,
       s.n - k.n - coalesce(r.n, 0) AS rows_missing,
       s.total - k.total - coalesce(r.total, 0) AS amount_missing
FROM staged s JOIN kept k USING (file_month) LEFT JOIN rejected r USING (file_month)
ORDER BY file_month
"""

REJECTED = """
SELECT reject_reason, count(*) AS rows, sum(total_amount::numeric(10, 2)) AS total_amount
FROM clean.rejected_trips GROUP BY reject_reason ORDER BY count(*) DESC
"""

CHANGED = """
SELECT count(*) AS kept_rows,
       count(*) FILTER (WHERE duration_minutes IS NULL) AS duration_null,
       count(*) FILTER (WHERE trip_distance IS NULL) AS distance_null,
       count(*) FILTER (WHERE passenger_count IS NULL AND payment_type <> 0) AS passengers_set_to_null,
       count(*) FILTER (WHERE is_likely_cancelled) AS likely_cancelled,
       count(*) FILTER (WHERE is_reversed) AS reversed,
       sum(total_amount) FILTER (WHERE is_reversed) AS reversed_amount
FROM clean.trips
"""

PAIRS = """
SELECT count(*) AS pairs,
       count(*) FILTER (WHERE j.source_row IS NULL) AS negative_row_not_rejected,
       count(*) FILTER (WHERE k.source_row IS NOT NULL AND NOT k.is_reversed) AS original_not_marked,
       count(*) FILTER (WHERE k.source_row IS NULL) AS original_rejected
FROM clean.reversal_pairs p
LEFT JOIN clean.rejected_trips j ON j.file_month = p.negative_month AND j.source_row = p.negative_row
LEFT JOIN clean.trips k ON k.file_month = p.original_month AND k.source_row = p.original_row
"""


def table(cur, title, sql):
    """Run a query; return its rows and the lines of a right-aligned text table."""
    cur.execute(sql)
    rows = cur.fetchall()
    cells = [[column.name for column in cur.description]] + [[str(value) for value in row] for row in rows]
    widths = [max(len(row[i]) for row in cells) for i in range(len(cells[0]))]
    lines = ["  ".join(value.rjust(width) for value, width in zip(row, widths)) for row in cells]
    return rows, [title, *lines, ""]


def main():
    con = connect()
    with con, con.cursor() as cur:
        balance, lines = table(cur, "Rows and total_amount: staging against kept + rejected", BALANCE)
        lines += table(cur, "Rejected rows by reason", REJECTED)[1]
        lines += table(cur, "Kept rows: values set to NULL and marks", CHANGED)[1]
        pairs, pair_lines = table(cur, "Reversal pairs", PAIRS)
        lines += pair_lines
    con.close()

    failed = any(row[5] != 0 or row[6] != 0 for row in balance) or pairs[0][1] != 0 or pairs[0][2] != 0
    lines.append("RESULT: a check failed" if failed else "RESULT: all checks passed")
    print("\n".join(lines))
    OUTPUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
