"""Check the star schema against clean.trips.

- every month has the same number of trips and the same total_amount as clean.trips
- joining the fact table to all five dimensions loses no trip and repeats none
- for vendor 1, taking the fees out of extra makes the components add up to total_amount
The report is saved to docs/star_schema_check.txt; the exit code is 1 if a check fails.

Usage (from the project root):
    python src/check_mart.py
"""
import sys

from check_clean import table
from db import PROJECT_DIR, connect

OUTPUT = PROJECT_DIR / "docs" / "star_schema_check.txt"

BALANCE = """
SELECT file_month, f.n AS fact_rows, f.n - c.n AS rows_difference, f.total - c.total AS amount_difference
FROM (SELECT file_month, count(*) AS n, sum(total_amount) AS total FROM mart.fact_trips GROUP BY file_month) f
FULL JOIN (SELECT file_month, count(*) AS n, sum(total_amount) AS total FROM clean.trips GROUP BY file_month) c
     USING (file_month)
ORDER BY file_month
"""

JOINED = """
SELECT (SELECT count(*) FROM mart.fact_trips) AS fact_rows, count(*) AS rows_after_all_joins
FROM mart.fact_trips f
JOIN mart.dim_date d ON d.date_id = f.pickup_date
JOIN mart.dim_vendor v USING (vendor_id)
JOIN mart.dim_rate_code r USING (rate_code_id)
JOIN mart.dim_payment_type p USING (payment_type_id)
JOIN mart.dim_zone pz ON pz.zone_id = f.pickup_zone_id
JOIN mart.dim_zone dz ON dz.zone_id = f.dropoff_zone_id
"""

COMPONENTS = """
SELECT vendor_id, payment_type_id = 0 AS flex_fare, count(*) AS trips,
       round(100.0 * count(*) FILTER (WHERE total_amount = fare_amount + extra + mta_tax + tip_amount + tolls_amount
             + improvement_surcharge + coalesce(congestion_surcharge, 0) + coalesce(airport_fee, 0)
             + coalesce(cbd_congestion_fee, 0)) / count(*), 2) AS pct_components_add_up
FROM mart.fact_trips
GROUP BY vendor_id, flex_fare
ORDER BY vendor_id, flex_fare
"""

DIMENSIONS = """
SELECT 'dim_date' AS dimension, count(*) AS rows FROM mart.dim_date
UNION ALL SELECT 'dim_payment_type', count(*) FROM mart.dim_payment_type
UNION ALL SELECT 'dim_rate_code', count(*) FROM mart.dim_rate_code
UNION ALL SELECT 'dim_vendor', count(*) FROM mart.dim_vendor
UNION ALL SELECT 'dim_zone', count(*) FROM mart.dim_zone
ORDER BY dimension
"""


def main():
    con = connect()
    with con, con.cursor() as cur:
        balance, lines = table(cur, "mart.fact_trips against clean.trips", BALANCE)
        joined, joined_lines = table(cur, "Fact table joined to every dimension", JOINED)
        components, component_lines = table(cur, "Do the components add up to total_amount?", COMPONENTS)
        lines += joined_lines + component_lines + table(cur, "Dimensions", DIMENSIONS)[1]
    con.close()

    vendor_1 = [row[3] for row in components if row[0] == 1 and not row[1]]
    failed = any(row[2] != 0 or row[3] != 0 for row in balance) or joined[0][0] != joined[0][1] or vendor_1 != [100]
    lines.append("RESULT: a check failed" if failed else "RESULT: all checks passed")
    print("\n".join(lines))
    OUTPUT.write_text("\n".join(lines) + "\n", encoding="utf-8")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
