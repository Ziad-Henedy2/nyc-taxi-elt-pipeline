-- SQL checks (round 4): do the findings of rounds 1 to 3 also hold in the same months one year earlier?
-- Run with:  python src/run_sql.py sql/04_comparison_months.sql
-- Files: 2023-12, 2024-01, 2024-02, 2024-12, 2025-01, 2025-02
-- The views `trips` (the monthly files stacked) and `zones` are created by src/run_sql.py.

-- H32: rows per file, and are the NULL passenger_count rows exactly the payment_type 0 rows in every file?
SELECT file_month,
       count(*) AS trips,
       count(*) FILTER (WHERE payment_type = 0) AS payment_type_0,
       round(100.0 * count(*) FILTER (WHERE payment_type = 0) / count(*), 2) AS pct_payment_type_0,
       count(*) FILTER (WHERE (payment_type = 0) <> (passenger_count IS NULL)) AS exceptions
FROM trips
GROUP BY file_month
ORDER BY file_month;

-- H33: does `extra` include the fees for vendor 1 and not for vendor 2 in every file? (payment_type 0 left out)
WITH calc AS (
    SELECT file_month, VendorID, total_amount,
           fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge AS base,
           coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0) AS fees
    FROM trips
    WHERE payment_type <> 0
)
SELECT file_month, VendorID, count(*) AS trips,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - base - fees) <= 0.011) / count(*), 2) AS pct_match_fees_added,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - base) <= 0.011) / count(*), 2) AS pct_match_fees_in_extra
FROM calc
GROUP BY ALL
ORDER BY file_month, VendorID;

-- H34: negative totals per file and vendor, and how many have a positive record of the same trip.
WITH positive_trips AS (
    SELECT DISTINCT VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID
    FROM trips
    WHERE total_amount >= 0
)
SELECT n.file_month, n.VendorID, count(*) AS negative_totals, count(p.VendorID) AS with_positive_record,
       round(100.0 * count(p.VendorID) / count(*), 2) AS pct_with_positive_record
FROM trips n
LEFT JOIN positive_trips p USING (VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID)
WHERE n.total_amount < 0
GROUP BY ALL
ORDER BY n.file_month, n.VendorID;

-- H35: size of the candidate rules per file.
SELECT file_month,
       count(*) FILTER (WHERE strftime(tpep_pickup_datetime, '%Y-%m') <> file_month) AS pickup_outside_month,
       count(*) FILTER (WHERE tpep_dropoff_datetime < tpep_pickup_datetime) AS dropoff_before_pickup,
       count(*) FILTER (WHERE tpep_dropoff_datetime = tpep_pickup_datetime) AS zero_duration,
       count(*) FILTER (WHERE tpep_dropoff_datetime > tpep_pickup_datetime
                          AND trip_distance / (epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 3600.0) > 100) AS over_100_mph,
       count(*) FILTER (WHERE trip_distance = 0) AS zero_distance,
       count(*) FILTER (WHERE total_amount >= 0 AND fare_amount < 0) AS negative_fare_only
FROM trips
GROUP BY file_month
ORDER BY file_month;
