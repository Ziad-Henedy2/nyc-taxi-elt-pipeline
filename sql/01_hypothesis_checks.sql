-- SQL checks for the hypotheses listed in docs/data_findings.md (section 6).
-- Run with:  python src/run_sql.py sql/01_hypothesis_checks.sql
-- Files: 2024-12, 2025-01, 2025-02
-- The views `trips` (all monthly files stacked) and `zones` are created by src/run_sql.py.

-- Q0: sanity check. Row count per file must match the profile (3,668,371 / 3,475,226 / 3,577,543).
SELECT file_month, count(*) AS trips
FROM trips
GROUP BY ALL
ORDER BY file_month;

-- H1a: are the five columns with identical null shares null on the same rows?
-- One row per null pattern: if the hypothesis holds, only "all false" and "all true" appear.
SELECT file_month,
       passenger_count IS NULL AS passenger_count_null,
       RatecodeID IS NULL AS ratecode_null,
       store_and_fwd_flag IS NULL AS store_flag_null,
       congestion_surcharge IS NULL AS congestion_null,
       Airport_fee IS NULL AS airport_fee_null,
       count(*) AS trips
FROM trips
GROUP BY ALL
ORDER BY file_month, trips DESC;

-- H1b: do the null rows come from specific vendors?
SELECT file_month,
       VendorID,
       count(*) AS trips,
       count(*) FILTER (WHERE passenger_count IS NULL) AS null_rows,
       round(100.0 * count(*) FILTER (WHERE passenger_count IS NULL) / count(*), 2) AS pct_null
FROM trips
GROUP BY ALL
ORDER BY file_month, VendorID;

-- H2a: tail of the trip distance distribution, per file.
SELECT file_month,
       round(quantile_cont(trip_distance, 0.50), 2) AS p50,
       round(quantile_cont(trip_distance, 0.99), 2) AS p99,
       round(quantile_cont(trip_distance, 0.999), 2) AS p99_9,
       round(quantile_cont(trip_distance, 0.9999), 2) AS p99_99,
       max(trip_distance) AS max_distance
FROM trips
GROUP BY ALL
ORDER BY file_month;

-- H2b: how many trips exceed distance thresholds, and how many have zero distance?
SELECT file_month,
       count(*) FILTER (WHERE trip_distance > 50) AS over_50_miles,
       count(*) FILTER (WHERE trip_distance > 100) AS over_100_miles,
       count(*) FILTER (WHERE trip_distance > 1000) AS over_1000_miles,
       count(*) FILTER (WHERE trip_distance = 0) AS zero_distance
FROM trips
GROUP BY ALL
ORDER BY file_month;

-- H2c: zero-distance trips: do they still carry a fare?
SELECT file_month,
       count(*) AS zero_distance_trips,
       count(*) FILTER (WHERE fare_amount > 0) AS with_positive_fare,
       round(median(fare_amount), 2) AS median_fare,
       count(*) FILTER (WHERE PULocationID = DOLocationID) AS same_pickup_dropoff_zone
FROM trips
WHERE trip_distance = 0
GROUP BY ALL
ORDER BY file_month;

-- H3: which month do trips belong to, compared with the file they are in?
SELECT file_month,
       strftime(tpep_pickup_datetime, '%Y-%m') AS pickup_month,
       strftime(tpep_dropoff_datetime, '%Y-%m') AS dropoff_month,
       count(*) AS trips
FROM trips
GROUP BY ALL
ORDER BY file_month, trips DESC, pickup_month, dropoff_month;

-- H4a: negative fares by payment type.
SELECT payment_type,
       count(*) AS trips,
       count(*) FILTER (WHERE fare_amount < 0) AS negative_fare,
       round(100.0 * count(*) FILTER (WHERE fare_amount < 0) / count(*), 3) AS pct_negative_fare
FROM trips
GROUP BY ALL
ORDER BY payment_type;

-- H4b: negative values per amount column (all files together).
SELECT count(*) FILTER (WHERE fare_amount < 0) AS fare_amount,
       count(*) FILTER (WHERE extra < 0) AS extra,
       count(*) FILTER (WHERE mta_tax < 0) AS mta_tax,
       count(*) FILTER (WHERE tip_amount < 0) AS tip_amount,
       count(*) FILTER (WHERE tolls_amount < 0) AS tolls_amount,
       count(*) FILTER (WHERE improvement_surcharge < 0) AS improvement_surcharge,
       count(*) FILTER (WHERE total_amount < 0) AS total_amount,
       count(*) FILTER (WHERE congestion_surcharge < 0) AS congestion_surcharge,
       count(*) FILTER (WHERE Airport_fee < 0) AS airport_fee,
       count(*) FILTER (WHERE cbd_congestion_fee < 0) AS cbd_congestion_fee
FROM trips;

-- H5a: distinct values of VendorID.
SELECT VendorID, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 3) AS pct
FROM trips
GROUP BY ALL
ORDER BY VendorID;

-- H5b: distinct values of payment_type.
SELECT payment_type, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 3) AS pct
FROM trips
GROUP BY ALL
ORDER BY payment_type;

-- H5c: distinct values of RatecodeID.
SELECT RatecodeID, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 3) AS pct
FROM trips
GROUP BY ALL
ORDER BY RatecodeID NULLS FIRST;

-- H5d: distinct values of store_and_fwd_flag.
SELECT store_and_fwd_flag, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 3) AS pct
FROM trips
GROUP BY ALL
ORDER BY store_and_fwd_flag NULLS FIRST;

-- H6a: zone lookup: row count against exact distinct ids.
SELECT count(*) AS rows, count(DISTINCT LocationID) AS distinct_ids, min(LocationID) AS min_id, max(LocationID) AS max_id
FROM zones;

-- H6b: trips whose pickup or dropoff location is missing from the lookup.
SELECT 'pickup' AS side, count(*) AS trips_without_zone
FROM trips t
LEFT JOIN zones z ON t.PULocationID = z.LocationID
WHERE z.LocationID IS NULL
UNION ALL
SELECT 'dropoff', count(*)
FROM trips t
LEFT JOIN zones z ON t.DOLocationID = z.LocationID
WHERE z.LocationID IS NULL;

-- H6c: trips per pickup borough, including how the lookup labels unknown places.
SELECT z.Borough, z.service_zone, count(*) AS trips
FROM trips t
LEFT JOIN zones z ON t.PULocationID = z.LocationID
GROUP BY ALL
ORDER BY trips DESC;

-- H7a: is total_amount equal to the sum of its components?
-- NULL fee columns are counted as 0 here, which is itself an assumption to confirm.
WITH calc AS (
    SELECT file_month,
           total_amount,
           fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge
             + coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0) AS computed
    FROM trips
)
SELECT file_month,
       count(*) AS trips,
       count(*) FILTER (WHERE abs(total_amount - computed) <= 0.011) AS matches,
       count(*) FILTER (WHERE abs(total_amount - computed) > 0.011) AS mismatches,
       round(100.0 * count(*) FILTER (WHERE abs(total_amount - computed) > 0.011) / count(*), 3) AS pct_mismatch
FROM calc
GROUP BY ALL
ORDER BY file_month;

-- H7b: the ten largest differences between total_amount and the sum of its components.
SELECT file_month, VendorID, payment_type, total_amount,
       round(fare_amount + extra + mta_tax + tip_amount + tolls_amount + improvement_surcharge
             + coalesce(congestion_surcharge, 0) + coalesce(Airport_fee, 0) + coalesce(cbd_congestion_fee, 0), 2) AS computed
FROM trips
ORDER BY abs(total_amount - computed) DESC
LIMIT 10;

-- H8a: cbd_congestion_fee per pickup day (files that have the column).
SELECT CAST(tpep_pickup_datetime AS DATE) AS pickup_day,
       count(*) AS trips,
       count(*) FILTER (WHERE cbd_congestion_fee > 0) AS trips_with_fee,
       round(avg(cbd_congestion_fee), 3) AS avg_fee
FROM trips
WHERE cbd_congestion_fee IS NOT NULL
  AND tpep_pickup_datetime >= TIMESTAMP '2025-01-01'
  AND tpep_pickup_datetime < TIMESTAMP '2025-03-01'
GROUP BY ALL
ORDER BY pickup_day;

-- H8b: cbd_congestion_fee by pickup borough.
SELECT z.Borough,
       count(*) AS trips,
       round(100.0 * count(*) FILTER (WHERE t.cbd_congestion_fee > 0) / count(*), 2) AS pct_with_fee,
       round(avg(t.cbd_congestion_fee), 3) AS avg_fee
FROM trips t
LEFT JOIN zones z ON t.PULocationID = z.LocationID
WHERE t.cbd_congestion_fee IS NOT NULL
GROUP BY ALL
ORDER BY trips DESC;

-- H9: dropoff before pickup, zero duration, very long trips, median duration.
SELECT file_month,
       count(*) FILTER (WHERE tpep_dropoff_datetime < tpep_pickup_datetime) AS dropoff_before_pickup,
       count(*) FILTER (WHERE tpep_dropoff_datetime = tpep_pickup_datetime) AS zero_duration,
       count(*) FILTER (WHERE tpep_dropoff_datetime - tpep_pickup_datetime > INTERVAL 24 HOUR) AS over_24_hours,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes
FROM trips
GROUP BY ALL
ORDER BY file_month;

-- H10a: passenger_count = 0 compared with the other values (distance below 100 miles only, to ignore outliers).
SELECT passenger_count,
       count(*) AS trips,
       round(median(trip_distance) FILTER (WHERE trip_distance < 100), 2) AS median_distance,
       round(median(fare_amount), 2) AS median_fare,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes
FROM trips
GROUP BY ALL
ORDER BY passenger_count NULLS FIRST;

-- H10b: which vendors report passenger_count = 0 or NULL?
SELECT VendorID,
       count(*) AS trips,
       count(*) FILTER (WHERE passenger_count = 0) AS zero_passengers,
       count(*) FILTER (WHERE passenger_count IS NULL) AS null_passengers
FROM trips
GROUP BY ALL
ORDER BY VendorID;

-- H11a: what distinguishes each RatecodeID (volume, fare, distance, fare per mile)?
SELECT RatecodeID,
       count(*) AS trips,
       round(median(fare_amount), 2) AS median_fare,
       round(median(trip_distance), 2) AS median_distance,
       round(median(fare_amount / NULLIF(trip_distance, 0)), 2) AS median_fare_per_mile
FROM trips
GROUP BY ALL
ORDER BY RatecodeID NULLS FIRST;

-- H11b: the three most frequent dropoff zones for each RatecodeID.
WITH counts AS (
    SELECT t.RatecodeID, z.Zone, count(*) AS trips
    FROM trips t
    LEFT JOIN zones z ON t.DOLocationID = z.LocationID
    GROUP BY ALL
), ranked AS (
    SELECT *, row_number() OVER (PARTITION BY RatecodeID ORDER BY trips DESC, Zone) AS rank
    FROM counts
)
SELECT RatecodeID, rank, Zone AS dropoff_zone, trips
FROM ranked
WHERE rank <= 3
ORDER BY RatecodeID NULLS FIRST, rank;

-- H12a: median fare, distance and fare per mile by file (trips with positive fare and distance).
SELECT file_month,
       count(*) AS trips,
       round(median(fare_amount), 2) AS median_fare,
       round(median(trip_distance), 2) AS median_distance,
       round(median(fare_amount / trip_distance), 2) AS median_fare_per_mile
FROM trips
WHERE fare_amount > 0 AND trip_distance > 0
GROUP BY ALL
ORDER BY file_month;

-- H12b: share of trips by RatecodeID within each file.
SELECT file_month,
       RatecodeID,
       count(*) AS trips,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY file_month), 2) AS pct_of_file
FROM trips
GROUP BY file_month, RatecodeID
ORDER BY file_month, RatecodeID NULLS FIRST;

-- H13: store_and_fwd_flag by vendor and file.
SELECT file_month, VendorID, store_and_fwd_flag, count(*) AS trips
FROM trips
GROUP BY ALL
ORDER BY file_month, VendorID, store_and_fwd_flag NULLS FIRST;
