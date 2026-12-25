-- SQL checks (round 5): size and content of each candidate validation rule over the six months.
-- Run with:  python src/run_sql.py sql/05_validation_rules.sql
-- Files: 2023-12, 2024-01, 2024-02, 2024-12, 2025-01, 2025-02
-- The views `trips` (the monthly files stacked) and `zones` are created by src/run_sql.py.

-- V1: pickups outside the month of the file: how far outside?
SELECT CASE WHEN tpep_pickup_datetime >= month_start - INTERVAL 1 DAY AND tpep_pickup_datetime < month_end + INTERVAL 1 DAY
            THEN 'within 1 day of the month' ELSE 'further away' END AS distance_from_month,
       count(*) AS trips, min(tpep_pickup_datetime) AS first_pickup, max(tpep_pickup_datetime) AS last_pickup
FROM (SELECT *, CAST(file_month || '-01' AS TIMESTAMP) AS month_start,
             CAST(file_month || '-01' AS TIMESTAMP) + INTERVAL 1 MONTH AS month_end FROM trips)
WHERE tpep_pickup_datetime < month_start OR tpep_pickup_datetime >= month_end
GROUP BY ALL
ORDER BY trips DESC;

-- V2: trips by duration, with what they look like.
SELECT CASE WHEN minutes < 0 THEN '1) negative'
            WHEN minutes = 0 THEN '2) zero'
            WHEN minutes < 1 THEN '3) under 1 minute'
            WHEN minutes <= 180 THEN '4) 1 minute to 3 hours'
            WHEN minutes <= 600 THEN '5) 3 to 10 hours'
            WHEN minutes <= 1380 THEN '6) 10 to 23 hours'
            WHEN minutes <= 1440 THEN '7) 23 to 24 hours'
            ELSE '8) over 24 hours' END AS duration,
       count(*) AS trips,
       round(median(trip_distance), 2) AS median_miles,
       round(median(fare_amount), 2) AS median_fare,
       round(median(total_amount), 2) AS median_total,
       count(*) FILTER (WHERE payment_type = 0) AS payment_type_0,
       count(*) FILTER (WHERE total_amount < 0) AS negative_total
FROM (SELECT *, epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0 AS minutes FROM trips)
GROUP BY duration
ORDER BY duration;

-- V3: trips faster than 100 mph or longer than 100 miles: is the distance wrong, or the time?
SELECT CASE WHEN trip_distance > 100 THEN 'over 100 miles' ELSE 'up to 100 miles' END AS distance,
       CASE WHEN minutes < 1 THEN 'under 1 minute' ELSE '1 minute or more' END AS duration,
       count(*) AS trips,
       round(median(trip_distance), 2) AS median_miles,
       round(median(minutes), 2) AS median_minutes,
       round(median(fare_amount), 2) AS median_fare,
       count(*) FILTER (WHERE PULocationID = DOLocationID) AS same_zone
FROM (SELECT *, epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0 AS minutes FROM trips)
WHERE minutes > 0 AND trip_distance / (minutes / 60.0) > 100
GROUP BY ALL
ORDER BY trips DESC;

-- V4: fares above 500 that no distance or negotiated rate explains (under 20 miles, not RatecodeID 5).
SELECT file_month, VendorID, payment_type, RatecodeID, trip_distance, fare_amount, total_amount, minutes
FROM (SELECT *, round(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0, 1) AS minutes FROM trips)
WHERE fare_amount > 500 AND trip_distance < 20 AND coalesce(RatecodeID, 0) <> 5
ORDER BY fare_amount DESC, file_month, minutes;

-- V5: zero distance: probably cancelled, or a trip without a recorded distance?
SELECT PULocationID = DOLocationID AS same_zone,
       epoch(tpep_dropoff_datetime - tpep_pickup_datetime) < 60 AS under_1_minute,
       count(*) AS trips,
       round(median(fare_amount), 2) AS median_fare,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes,
       round(sum(total_amount), 0) AS sum_total
FROM trips
WHERE trip_distance = 0
GROUP BY ALL
ORDER BY trips DESC;

-- V6: rows with a total of zero.
SELECT payment_type, count(*) AS trips, round(median(trip_distance), 2) AS median_miles,
       round(median(epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0), 2) AS median_minutes
FROM trips
WHERE total_amount = 0
GROUP BY payment_type
ORDER BY trips DESC;

-- V7: negative totals with and without a positive record of the same trip.
WITH keyed AS (
    SELECT VendorID, tpep_pickup_datetime, tpep_dropoff_datetime, PULocationID, DOLocationID,
           count(*) FILTER (WHERE total_amount < 0) AS negative_rows,
           count(*) FILTER (WHERE total_amount >= 0) AS other_rows,
           sum(total_amount) FILTER (WHERE total_amount < 0) AS negative_total,
           sum(total_amount) FILTER (WHERE total_amount >= 0) AS other_total
    FROM trips
    GROUP BY ALL
)
SELECT other_rows > 0 AS has_positive_record,
       count(*) AS trips,
       sum(negative_rows)::BIGINT AS negative_rows,
       sum(other_rows)::BIGINT AS positive_rows,
       round(sum(negative_total), 0) AS sum_negative,
       round(sum(other_total), 0) AS sum_positive
FROM keyed
WHERE negative_rows > 0
GROUP BY ALL
ORDER BY has_positive_record;

-- V8: values that cannot be used in one column while the rest of the row is fine.
SELECT count(*) FILTER (WHERE passenger_count = 0) AS zero_passengers,
       count(*) FILTER (WHERE passenger_count > 6) AS over_6_passengers,
       count(*) FILTER (WHERE RatecodeID = 99) AS ratecode_99,
       count(*) FILTER (WHERE fare_amount < 0 AND total_amount >= 0) AS negative_fare_only,
       count(*) FILTER (WHERE PULocationID IN (264, 265) OR DOLocationID IN (264, 265)) AS unknown_or_outside_zone
FROM trips;
