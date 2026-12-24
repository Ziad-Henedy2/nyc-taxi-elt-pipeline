-- Follow-up SQL checks (round 2) for hypotheses H14 to H22 in docs/data_findings.md.
-- Run with:  python src/run_sql.py sql/02_followup_checks.sql
-- Files: 2024-12, 2025-01, 2025-02
-- The views `trips` (all monthly files stacked) and `zones` are created by src/run_sql.py.

-- H14a: are the rows with NULL passenger_count / RatecodeID exactly the payment_type = 0 rows?
SELECT payment_type,
       passenger_count IS NULL AS passenger_count_null,
       RatecodeID IS NULL AS ratecode_null,
       count(*) AS trips
FROM trips
GROUP BY ALL
ORDER BY payment_type, passenger_count_null, ratecode_null;

-- H15a: share of trips where total_amount differs from the sum of its components, by payment_type (NULL fees counted as 0).
WITH calc AS (
    SELECT payment_type, VendorID, total_amount,
           fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge
             + coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0) AS computed
    FROM trips
)
SELECT payment_type,
       count(*) AS trips,
       count(*) FILTER (WHERE abs(total_amount - computed) > 0.011) AS mismatches,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - computed) > 0.011) / count(*), 2) AS pct_mismatch
FROM calc
GROUP BY ALL
ORDER BY payment_type;

-- H15b: same check by VendorID.
WITH calc AS (
    SELECT payment_type, VendorID, total_amount,
           fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge
             + coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0) AS computed
    FROM trips
)
SELECT VendorID,
       count(*) AS trips,
       count(*) FILTER (WHERE abs(total_amount - computed) > 0.011) AS mismatches,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - computed) > 0.011) / count(*), 2) AS pct_mismatch
FROM calc
GROUP BY ALL
ORDER BY VendorID;

-- H15c: most frequent sizes of the difference (total_amount minus sum of components) among mismatching trips.
WITH calc AS (
    SELECT total_amount,
           fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge
             + coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0) AS computed
    FROM trips
)
SELECT round(total_amount - computed, 2) AS difference, count(*) AS trips
FROM calc
WHERE abs(total_amount - computed) > 0.011
GROUP BY ALL
ORDER BY trips DESC, difference
LIMIT 20;

-- H16: weekly share of payment_type = 0 trips.
SELECT date_trunc('week', tpep_pickup_datetime) AS week_start,
       count(*) AS trips,
       round(100.0 * count(*) FILTER (WHERE payment_type = 0) / count(*), 2) AS pct_payment_type_0
FROM trips
WHERE tpep_pickup_datetime >= TIMESTAMP '2024-12-01' AND tpep_pickup_datetime < TIMESTAMP '2025-03-01'
GROUP BY ALL
ORDER BY week_start;

-- H17a: distinct values of cbd_congestion_fee per file.
SELECT file_month, cbd_congestion_fee, count(*) AS trips
FROM trips
WHERE cbd_congestion_fee IS NOT NULL
GROUP BY ALL
ORDER BY file_month, cbd_congestion_fee;

-- H17b: trips picked up on 2025-01-04 that already carry the fee.
SELECT count(*) AS trips_with_fee,
       min(tpep_pickup_datetime) AS first_pickup, max(tpep_pickup_datetime) AS last_pickup,
       min(tpep_dropoff_datetime) AS first_dropoff, max(tpep_dropoff_datetime) AS last_dropoff
FROM trips
WHERE tpep_pickup_datetime >= TIMESTAMP '2025-01-04' AND tpep_pickup_datetime < TIMESTAMP '2025-01-05'
  AND cbd_congestion_fee > 0;

-- H17c: who charges a fee above 0.75?
SELECT file_month, VendorID, payment_type, cbd_congestion_fee, count(*) AS trips
FROM trips
WHERE cbd_congestion_fee > 0.75
GROUP BY ALL
ORDER BY trips DESC
LIMIT 20;

-- H18a: pickup zones of trips that carry an Airport_fee.
SELECT z.Zone AS pickup_zone, count(*) AS trips
FROM trips t
LEFT JOIN zones z ON t.PULocationID = z.LocationID
WHERE t.Airport_fee <> 0
GROUP BY ALL
ORDER BY trips DESC, pickup_zone
LIMIT 15;

-- H18b: values of Airport_fee per file.
SELECT file_month, Airport_fee, count(*) AS trips
FROM trips
WHERE Airport_fee <> 0
GROUP BY ALL
ORDER BY file_month, Airport_fee;

-- H19: zero-distance trips, by file and whether pickup and dropoff zone are the same.
SELECT file_month,
       PULocationID = DOLocationID AS same_zone,
       count(*) AS trips,
       round(median(fare_amount), 2) AS median_fare,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes,
       count(*) FILTER (WHERE payment_type = 0) AS payment_type_0
FROM trips
WHERE trip_distance = 0
GROUP BY ALL
ORDER BY file_month, same_zone;

-- H20: records with passenger_count of 7 or more.
SELECT file_month, VendorID, passenger_count, trip_distance, fare_amount, total_amount, payment_type,
       epoch(tpep_dropoff_datetime - tpep_pickup_datetime) AS duration_seconds
FROM trips
WHERE passenger_count >= 7
ORDER BY passenger_count DESC, file_month, fare_amount DESC, total_amount DESC, duration_seconds DESC;

-- H21a: median duration, speed and fare per minute by file (positive fare, distance and duration only).
SELECT file_month,
       count(*) AS trips,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes,
       round(median(trip_distance / (epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 3600.0)), 2) AS median_mph,
       round(median(fare_amount / (epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0)), 2) AS median_fare_per_minute
FROM trips
WHERE fare_amount > 0 AND trip_distance > 0 AND tpep_dropoff_datetime > tpep_pickup_datetime
GROUP BY ALL
ORDER BY file_month;

-- H21b: median fare and duration by distance bucket and file (controls for trip length).
SELECT file_month,
       CASE WHEN trip_distance < 1 THEN '1) under 1 mile'
            WHEN trip_distance < 3 THEN '2) 1 to 3 miles'
            WHEN trip_distance < 10 THEN '3) 3 to 10 miles'
            ELSE '4) 10 miles or more' END AS distance_bucket,
       count(*) AS trips,
       round(median(fare_amount), 2) AS median_fare,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes
FROM trips
WHERE fare_amount > 0 AND trip_distance > 0 AND tpep_dropoff_datetime > tpep_pickup_datetime
GROUP BY ALL
ORDER BY distance_bucket, file_month;

-- H22: tips by payment_type.
SELECT payment_type,
       count(*) AS trips,
       count(*) FILTER (WHERE tip_amount > 0) AS with_tip,
       round(100.0 * count(*) FILTER (WHERE tip_amount > 0) / count(*), 2) AS pct_with_tip,
       round(avg(tip_amount), 2) AS avg_tip
FROM trips
GROUP BY ALL
ORDER BY payment_type;
