-- SQL checks (round 7): which category columns go together with a different kind of trip?
-- Run with:  python src/run_sql.py sql/07_what_shapes_a_trip.sql
-- Files: 2023-12, 2024-01, 2024-02, 2024-12, 2025-01, 2025-02
-- The views `trips` (the monthly files stacked) and `zones` are created by src/run_sql.py.

-- S0: the trips compared below: positive fare, distance and duration, up to 10 hours and 100 mph.
CREATE TEMP TABLE usable AS
SELECT file_month, VendorID, RatecodeID, payment_type, store_and_fwd_flag, passenger_count, PULocationID, DOLocationID,
       trip_distance, fare_amount, tip_amount, total_amount, p.Borough AS pickup_borough, d.Borough AS dropoff_borough, p.service_zone AS pickup_service_zone,
       epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 60.0 AS minutes,
       hour(tpep_pickup_datetime) AS pickup_hour, dayname(tpep_pickup_datetime) AS pickup_weekday
FROM trips t
JOIN zones p ON t.PULocationID = p.LocationID
JOIN zones d ON t.DOLocationID = d.LocationID
WHERE total_amount > 0 AND fare_amount > 0 AND fare_amount <= 1000 AND trip_distance > 0
  AND tpep_dropoff_datetime > tpep_pickup_datetime
  AND epoch(tpep_dropoff_datetime - tpep_pickup_datetime) <= 36000
  AND trip_distance / (epoch(tpep_dropoff_datetime - tpep_pickup_datetime) / 3600.0) <= 100;

-- S1: exact number of distinct values per category column, all rows (NULL is not counted as a value).
SELECT count(*) AS all_trips, (SELECT count(*) FROM usable) AS usable_trips,
       count(DISTINCT VendorID) AS vendorid, count(DISTINCT RatecodeID) AS ratecodeid,
       count(DISTINCT payment_type) AS payment_type, count(DISTINCT store_and_fwd_flag) AS store_flag,
       count(DISTINCT passenger_count) AS passenger_count, count(DISTINCT PULocationID) AS pickup_zones,
       count(DISTINCT DOLocationID) AS dropoff_zones
FROM trips;

-- S2: share of the variation in distance, duration and fare that goes with each column (0 = none, 100 = all).
-- Correlation ratio (eta squared) on logarithms, so that a few very long trips do not decide the result.
WITH v AS (
    SELECT ln(trip_distance) AS d, ln(minutes) AS m, ln(fare_amount) AS f,
           VendorID::VARCHAR AS "VendorID", coalesce(RatecodeID::VARCHAR, 'NULL') AS "RatecodeID",
           payment_type::VARCHAR AS "payment_type", coalesce(store_and_fwd_flag, 'NULL') AS "store_and_fwd_flag",
           coalesce(passenger_count::VARCHAR, 'NULL') AS "passenger_count", pickup_borough AS "pickup borough",
           dropoff_borough AS "dropoff borough", PULocationID::VARCHAR AS "pickup zone",
           DOLocationID::VARCHAR AS "dropoff zone", pickup_hour::VARCHAR AS "pickup hour",
           pickup_weekday AS "pickup weekday", file_month AS "month"
    FROM usable
),
long AS (
    UNPIVOT v ON "VendorID", "RatecodeID", "payment_type", "store_and_fwd_flag", "passenger_count", "pickup borough",
                 "dropoff borough", "pickup zone", "dropoff zone", "pickup hour", "pickup weekday", "month"
    INTO NAME column_name VALUE value
),
groups AS (
    SELECT column_name, value, count(*) AS n, avg(d) AS d, avg(m) AS m, avg(f) AS f FROM long GROUP BY ALL
),
total AS (SELECT avg(d) AS d, avg(m) AS m, avg(f) AS f, var_pop(d) AS vd, var_pop(m) AS vm, var_pop(f) AS vf FROM v)
SELECT column_name, count(*) AS groups,
       round(100 * sum(n * (g.d - t.d) ** 2) / sum(n) / any_value(t.vd), 1) AS pct_distance,
       round(100 * sum(n * (g.m - t.m) ** 2) / sum(n) / any_value(t.vm), 1) AS pct_duration,
       round(100 * sum(n * (g.f - t.f) ** 2) / sum(n) / any_value(t.vf), 1) AS pct_fare
FROM groups g CROSS JOIN total t
GROUP BY column_name
ORDER BY pct_fare DESC, column_name;

-- S3: trips by VendorID.
SELECT VendorID, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct,
       round(median(trip_distance), 2) AS miles, round(median(minutes), 1) AS minutes, round(median(fare_amount), 2) AS fare,
       round(median(total_amount), 2) AS total
FROM usable GROUP BY VendorID ORDER BY VendorID;

-- S4: trips by RatecodeID.
SELECT RatecodeID, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct,
       round(median(trip_distance), 2) AS miles, round(median(minutes), 1) AS minutes, round(median(fare_amount), 2) AS fare,
       round(median(fare_amount / trip_distance), 2) AS fare_per_mile,
       round(100.0 * count(*) FILTER (WHERE fare_amount = 70) / count(*), 1) AS pct_fare_exactly_70
FROM usable GROUP BY RatecodeID ORDER BY RatecodeID NULLS FIRST;

-- S5: trips by payment_type.
SELECT payment_type, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct,
       round(median(trip_distance), 2) AS miles, round(median(minutes), 1) AS minutes, round(median(fare_amount), 2) AS fare,
       round(100.0 * count(*) FILTER (WHERE tip_amount > 0) / count(*), 1) AS pct_with_tip,
       round(100.0 * count(*) FILTER (WHERE pickup_borough <> 'Manhattan') / count(*), 1) AS pct_pickup_outside_manhattan
FROM usable GROUP BY payment_type ORDER BY payment_type;

-- S6: trips by store_and_fwd_flag.
SELECT store_and_fwd_flag, count(*) AS trips, round(median(trip_distance), 2) AS miles,
       round(median(minutes), 1) AS minutes, round(median(fare_amount), 2) AS fare
FROM usable GROUP BY store_and_fwd_flag ORDER BY store_and_fwd_flag NULLS FIRST;

-- S7: trips by passenger_count.
SELECT passenger_count, count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct,
       round(median(trip_distance), 2) AS miles, round(median(minutes), 1) AS minutes, round(median(fare_amount), 2) AS fare
FROM usable GROUP BY passenger_count ORDER BY passenger_count NULLS FIRST;

-- S8: trips by pickup borough, airports apart.
SELECT CASE WHEN pickup_service_zone = 'Airports' THEN 'Queens airports' ELSE pickup_borough END AS pickup_area,
       count(*) AS trips, round(100.0 * count(*) / sum(count(*)) OVER (), 2) AS pct,
       round(median(trip_distance), 2) AS miles, round(median(minutes), 1) AS minutes, round(median(fare_amount), 2) AS fare
FROM usable GROUP BY pickup_area ORDER BY trips DESC;

-- S9: trips by pickup hour.
SELECT pickup_hour, count(*) AS trips, round(median(trip_distance), 2) AS miles, round(median(minutes), 1) AS minutes,
       round(median(trip_distance / (minutes / 60.0)), 1) AS mph, round(median(fare_amount), 2) AS fare
FROM usable GROUP BY pickup_hour ORDER BY pickup_hour;

-- S10: the two small vendors: how do they record time, distance and fare? (all rows)
SELECT VendorID, count(*) AS trips,
       round(100.0 * count(*) FILTER (WHERE tpep_dropoff_datetime = tpep_pickup_datetime) / count(*), 2) AS pct_zero_duration,
       round(100.0 * count(*) FILTER (WHERE epoch(tpep_dropoff_datetime - tpep_pickup_datetime) = 3600) / count(*), 2) AS pct_exactly_1_hour,
       round(median(trip_distance), 2) AS miles, round(median(fare_amount), 2) AS fare, round(median(total_amount), 2) AS total,
       min(file_month) AS first_file
FROM trips GROUP BY VendorID ORDER BY VendorID;
