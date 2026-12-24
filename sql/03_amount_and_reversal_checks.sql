-- SQL checks (round 3) for hypotheses H23 to H31 in docs/data_findings.md.
-- Run with:  python src/run_sql.py sql/03_amount_and_reversal_checks.sql
-- Files: 2024-12, 2025-01, 2025-02
-- The views `trips` (all monthly files stacked) and `zones` are created by src/run_sql.py.

-- H23: for vendor 1, does `extra` already include the three fee columns?
-- fees_added counts the fees on top of `extra`, fees_in_extra does not. payment_type 0 is left out (its fees are NULL).
WITH calc AS (
    SELECT VendorID, total_amount,
           fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge AS base,
           coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0) AS fees
    FROM trips
    WHERE payment_type <> 0
)
SELECT VendorID,
       count(*) AS trips,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - base - fees) <= 0.011) / count(*), 2) AS pct_match_fees_added,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - base) <= 0.011) / count(*), 2) AS pct_match_fees_in_extra
FROM calc
GROUP BY ALL
ORDER BY VendorID;

-- H24a: payment_type 0: how much of total_amount is not explained by the recorded columns?
WITH calc AS (
    SELECT VendorID,
           round(total_amount - (fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge
             + coalesce(cbd_congestion_fee, 0)), 2) AS unexplained
    FROM trips
    WHERE payment_type = 0
)
SELECT unexplained, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct
FROM calc
GROUP BY unexplained
ORDER BY trips DESC
LIMIT 10;

-- H24b: is the unexplained 2.50 the missing congestion_surcharge? Compare, by pickup borough,
-- the share of payment_type 0 trips with an unexplained 2.50 and the share of other trips with a recorded 2.50.
WITH calc AS (
    SELECT z.Borough AS pickup_borough, t.payment_type, t.congestion_surcharge,
           round(t.total_amount - (t.fare_amount + t.extra + t.mta_tax + t.tip_amount + t.tolls_amount
             + t.improvement_surcharge + coalesce(t.cbd_congestion_fee, 0)), 2) AS unexplained
    FROM trips t
    JOIN zones z ON t.PULocationID = z.LocationID
)
SELECT pickup_borough,
       count(*) FILTER (WHERE payment_type = 0) AS trips_type_0,
       round(100.0 * count(*) FILTER (WHERE payment_type = 0 AND unexplained = 2.5)
             / nullif(count(*) FILTER (WHERE payment_type = 0), 0), 2) AS pct_unexplained_250,
       round(100.0 * count(*) FILTER (WHERE payment_type <> 0 AND abs(congestion_surcharge) = 2.5)
             / nullif(count(*) FILTER (WHERE payment_type <> 0), 0), 2) AS pct_recorded_250_other_types
FROM calc
GROUP BY pickup_borough
ORDER BY trips_type_0 DESC;

-- H25: which sign combinations of fare_amount and total_amount exist among rows with a negative value?
SELECT payment_type,
       sign(fare_amount) AS fare_sign,
       sign(total_amount) AS total_sign,
       count(*) AS trips,
       round(median(fare_amount), 2) AS median_fare,
       round(median(total_amount), 2) AS median_total
FROM trips
WHERE fare_amount < 0 OR total_amount < 0
GROUP BY ALL
ORDER BY trips DESC;

-- H26a: is a negative total_amount the reversal of a positive record of the same trip?
-- Same trip = same vendor, pickup time, dropoff time, pickup zone and dropoff zone.
WITH negative AS (SELECT * FROM trips WHERE total_amount < 0),
positive_trips AS (
    SELECT DISTINCT VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID,
           round(total_amount, 2) AS total_amount
    FROM trips
    WHERE total_amount >= 0
),
any_twin AS (
    SELECT DISTINCT VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID
    FROM positive_trips
)
SELECT n.payment_type,
       count(*) AS negative_rows,
       count(a.VendorID) AS with_positive_record,
       count(p.VendorID) AS with_exact_opposite_total,
       round(100.0 * count(p.VendorID) / count(*), 2) AS pct_exact_opposite
FROM negative n
LEFT JOIN any_twin a USING (VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID)
LEFT JOIN positive_trips p
       ON p.VendorID = n.VendorID
      AND p.tpep_pickup_datetime = n.tpep_pickup_datetime
      AND p.tpep_dropoff_datetime = n.tpep_dropoff_datetime
      AND p.PULocationID = n.PULocationID
      AND p.DOLocationID = n.DOLocationID
      AND p.total_amount = round(-n.total_amount, 2)
GROUP BY ROLLUP (n.payment_type)
ORDER BY n.payment_type NULLS LAST;

-- H26b: how many rows share the same vendor, times and zones, and do those groups contain a negative row?
WITH grouped AS (
    SELECT count(*) AS rows_in_group, count(*) FILTER (WHERE total_amount < 0) AS negative_rows
    FROM trips
    GROUP BY VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID
)
SELECT rows_in_group, count(*) AS trip_groups, count(*) FILTER (WHERE negative_rows > 0) AS groups_with_negative_row
FROM grouped
GROUP BY rows_in_group
ORDER BY rows_in_group;

-- H26c: which vendors send negative totals?
SELECT VendorID, count(*) AS trips, count(*) FILTER (WHERE total_amount < 0) AS negative_total
FROM trips
GROUP BY VendorID
ORDER BY VendorID;

-- H27: rows that are identical in every column.
-- Identical rows also share the trip key, so only rows with a repeated key are compared in full.
WITH repeated_keys AS (
    SELECT VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID
    FROM trips
    GROUP BY ALL
    HAVING count(*) > 1
),
candidates AS (
    SELECT t.*
    FROM trips t
    SEMI JOIN repeated_keys USING (VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID)
)
SELECT (SELECT count(*) FROM candidates) AS rows_with_repeated_key,
       (SELECT count(*) FROM candidates) - (SELECT count(*) FROM (SELECT DISTINCT * FROM candidates)) AS fully_duplicated_rows;

-- H28: trips picked up on 2025-01-04 that carry cbd_congestion_fee: did they end on 2025-01-05?
SELECT count(*) AS trips_with_fee,
       count(*) FILTER (WHERE tpep_dropoff_datetime >= TIMESTAMP '2025-01-05') AS ended_on_or_after_jan_5,
       count(*) FILTER (WHERE tpep_dropoff_datetime < TIMESTAMP '2025-01-05') AS ended_before_jan_5
FROM trips
WHERE tpep_pickup_datetime >= TIMESTAMP '2025-01-04' AND tpep_pickup_datetime < TIMESTAMP '2025-01-05'
  AND cbd_congestion_fee <> 0;

-- H29a: rows caught by each candidate validation rule, per file (a row can be caught by several rules).
WITH flags AS (
    SELECT file_month,
           strftime(tpep_pickup_datetime, '%Y-%m') <> file_month AS pickup_outside_month,
           tpep_dropoff_datetime < tpep_pickup_datetime AS dropoff_before_pickup,
           tpep_dropoff_datetime = tpep_pickup_datetime AS zero_duration,
           tpep_dropoff_datetime > tpep_pickup_datetime + INTERVAL 24 HOUR AS over_24_hours,
           trip_distance > 100 AS over_100_miles,
           trip_distance = 0 AS zero_distance,
           total_amount < 0 AS negative_total,
           fare_amount < 0 AND total_amount >= 0 AS negative_fare_only,
           fare_amount > 1000 AS fare_over_1000
    FROM trips
)
SELECT file_month,
       count(*) FILTER (WHERE pickup_outside_month) AS pickup_outside_month,
       count(*) FILTER (WHERE dropoff_before_pickup) AS dropoff_before_pickup,
       count(*) FILTER (WHERE zero_duration) AS zero_duration,
       count(*) FILTER (WHERE over_24_hours) AS over_24_hours,
       count(*) FILTER (WHERE over_100_miles) AS over_100_miles,
       count(*) FILTER (WHERE zero_distance) AS zero_distance,
       count(*) FILTER (WHERE negative_total) AS negative_total,
       count(*) FILTER (WHERE negative_fare_only) AS negative_fare_only,
       count(*) FILTER (WHERE fare_over_1000) AS fare_over_1000
FROM flags
GROUP BY file_month
ORDER BY file_month;

-- H29b: every trip with a fare above 1000.
SELECT file_month, VendorID, payment_type, RatecodeID, trip_distance, fare_amount, total_amount,
       round(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0, 1) AS minutes
FROM trips
WHERE fare_amount > 1000
ORDER BY fare_amount DESC;

-- H29c: trips over 100 miles: which payment types, and is the fare plausible for a normal trip?
SELECT payment_type, count(*) AS trips, round(median(trip_distance), 1) AS median_miles,
       round(median(fare_amount), 2) AS median_fare,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 1) AS median_minutes
FROM trips
WHERE trip_distance > 100
GROUP BY payment_type
ORDER BY trips DESC;

-- H30: implied average speed (distance divided by duration) as an alternative to a fixed distance limit.
SELECT CASE WHEN mph <= 60 THEN '1) up to 60 mph'
            WHEN mph <= 80 THEN '2) 60 to 80 mph'
            WHEN mph <= 100 THEN '3) 80 to 100 mph'
            ELSE '4) over 100 mph' END AS implied_speed,
       count(*) AS trips,
       count(*) FILTER (WHERE trip_distance > 100) AS over_100_miles,
       round(median(trip_distance), 2) AS median_miles,
       round(median(minutes), 2) AS median_minutes
FROM (
    SELECT trip_distance,
           epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0 AS minutes,
           trip_distance / (epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 3600.0) AS mph
    FROM trips
    WHERE tpep_dropoff_datetime > tpep_pickup_datetime
)
GROUP BY implied_speed
ORDER BY implied_speed;

-- H31: summary of the records with 7 or more passengers listed in H20.
SELECT VendorID, RatecodeID, count(*) AS trips,
       count(*) FILTER (WHERE trip_distance < 1) AS under_1_mile,
       count(*) FILTER (WHERE tpep_dropoff_datetime - tpep_pickup_datetime < INTERVAL 3 MINUTE) AS under_3_minutes,
       count(*) FILTER (WHERE abs(fare_amount) BETWEEN 70 AND 100) AS fare_70_to_100
FROM trips
WHERE passenger_count >= 7
GROUP BY ALL
ORDER BY trips DESC;
