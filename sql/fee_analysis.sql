-- What changed in yellow taxi trips after the congestion zone fee started on 2025-01-05?
-- Run with:  python src/run_analysis.py   (PostgreSQL, schema mart)

-- A0: zones inside the fee area. No column says it, so it comes from the data: trips that start and end in the
-- same zone carry the fee on more than 90% of the trips in these zones and on less than half in all others.
DROP TABLE IF EXISTS mart.fee_zones;
CREATE TABLE mart.fee_zones AS
SELECT pickup_zone_id AS zone_id, count(*) AS same_zone_trips,
       round(100.0 * count(*) FILTER (WHERE cbd_congestion_fee > 0) / count(*), 1) AS pct_with_fee
FROM mart.fact_trips
JOIN mart.dim_zone ON zone_id = pickup_zone_id
WHERE pickup_date >= '2025-01-06' AND pickup_zone_id = dropoff_zone_id
  AND NOT is_likely_cancelled AND borough <> 'Unknown'
GROUP BY pickup_zone_id
HAVING count(*) >= 50 AND count(*) FILTER (WHERE cbd_congestion_fee > 0) > 0.9 * count(*);

-- A1: the trips compared. Whole weeks from Sunday to Saturday, so every period has the same mix of weekdays:
-- 3 weeks before Christmas (no fee in either year) and 7 weeks from early January (fee only in 2025).
-- Reversed and likely cancelled trips are left out. UNLOGGED: the table is rebuilt on every run, so it needs no crash safety.
DROP TABLE IF EXISTS mart.fee_comparison;
CREATE UNLOGGED TABLE mart.fee_comparison AS
SELECT p.period, p.season, p.days, (f.pickup_date - p.first_day) / 7 + 1 AS week,
       CASE WHEN f.pickup_zone_id IN (SELECT zone_id FROM mart.fee_zones)
              OR f.dropoff_zone_id IN (SELECT zone_id FROM mart.fee_zones)
            THEN 'starts or ends in fee zone' ELSE 'other trips' END AS trip_group,
       f.payment_type_id = 0 AS flex_fare, f.trip_distance, f.duration_minutes, f.total_amount,
       round(f.trip_distance / (nullif(f.duration_minutes, 0) / 60), 2) AS mph
FROM mart.fact_trips f
JOIN (VALUES ('1) before the fee', '2023-24', date '2023-12-03', date '2023-12-23', 21),
             ('1) before the fee', '2024-25', date '2024-12-01', date '2024-12-21', 21),
             ('2) fee period', '2023-24', date '2024-01-07', date '2024-02-24', 49),
             ('2) fee period', '2024-25', date '2025-01-05', date '2025-02-22', 49)
     ) AS p (period, season, first_day, last_day, days)
  ON f.pickup_date BETWEEN p.first_day AND p.last_day
WHERE NOT f.is_reversed AND NOT f.is_likely_cancelled;

ANALYZE mart.fee_comparison;

-- A2: how many zones and trips are compared.
SELECT (SELECT count(*) FROM mart.fee_zones) AS fee_zones, (SELECT min(pct_with_fee) FROM mart.fee_zones) AS lowest_pct_with_fee,
       count(*) AS trips_compared, round(100.0 * avg((trip_group <> 'other trips')::int), 1) AS pct_in_fee_group
FROM mart.fee_comparison;

-- A3: trips per day against the same weeks one year earlier.
WITH counted AS (
    SELECT period, trip_group, season, flex_fare, count(*)::numeric / min(days) AS per_day
    FROM mart.fee_comparison
    GROUP BY 1, 2, 3, 4
),
included AS (
    SELECT v.included, period, trip_group, season, sum(per_day) AS per_day
    FROM counted
    JOIN (VALUES ('all trips', true), ('all trips', false), ('only Flex Fare', true), ('without Flex Fare', false)) AS v (included, flex_fare)
      USING (flex_fare)
    GROUP BY 1, 2, 3, 4
)
SELECT included, trip_group, period,
       round(max(per_day) FILTER (WHERE season = '2023-24')) AS per_day_2023_24,
       round(max(per_day) FILTER (WHERE season = '2024-25')) AS per_day_2024_25,
       round(100 * (max(per_day) FILTER (WHERE season = '2024-25') / max(per_day) FILTER (WHERE season = '2023-24') - 1), 1) AS pct_change
FROM included
GROUP BY 1, 2, 3
ORDER BY 1, 2 DESC, 3;

-- A4: medians against the same weeks one year earlier. Duration and speed are for trips of 1 to 3 miles, so that a
-- change in trip length does not look like a change in speed. The median comes from counting equal values, which is
-- faster here than sorting all trips.
WITH counted AS (
    SELECT measure, flex_fare, trip_group, period, season, value, count(*) AS n
    FROM mart.fee_comparison
    CROSS JOIN LATERAL (VALUES
        ('minutes, 1 to 3 miles', CASE WHEN trip_distance BETWEEN 1 AND 3 THEN duration_minutes END),
        ('mph, 1 to 3 miles', CASE WHEN trip_distance BETWEEN 1 AND 3 THEN mph END),
        ('total paid', total_amount)) AS m (measure, value)
    WHERE value IS NOT NULL
    GROUP BY 1, 2, 3, 4, 5, 6
),
included AS (
    SELECT measure, v.included, trip_group, period, season, value, sum(n) AS n
    FROM counted
    JOIN (VALUES ('all trips', true), ('all trips', false), ('without Flex Fare', false)) AS v (included, flex_fare) USING (flex_fare)
    GROUP BY 1, 2, 3, 4, 5, 6
),
running AS (
    SELECT *, sum(n) OVER (PARTITION BY measure, included, trip_group, period, season ORDER BY value) AS up_to_here,
           sum(n) OVER (PARTITION BY measure, included, trip_group, period, season) AS all_trips
    FROM included
),
medians AS (
    SELECT measure, included, trip_group, period, season, min(value) FILTER (WHERE up_to_here >= all_trips / 2) AS median
    FROM running
    GROUP BY 1, 2, 3, 4, 5
)
SELECT measure, included, trip_group, period,
       max(median) FILTER (WHERE season = '2023-24') AS median_2023_24,
       max(median) FILTER (WHERE season = '2024-25') AS median_2024_25,
       round(100 * (max(median) FILTER (WHERE season = '2024-25') / max(median) FILTER (WHERE season = '2023-24') - 1), 1) AS pct_change
FROM medians
GROUP BY 1, 2, 3, 4
ORDER BY 1, 2, 3 DESC, 4;

-- A5: what passengers paid per day (total_amount, tips and fees included), and the average per trip.
WITH paid AS (
    SELECT trip_group, period, season, sum(total_amount) / min(days) AS per_day, avg(total_amount) AS per_trip,
           sum(total_amount) FILTER (WHERE NOT flex_fare) / min(days) AS per_day_without_flex
    FROM mart.fee_comparison
    GROUP BY 1, 2, 3
)
SELECT trip_group, period, round(b.per_day) AS paid_per_day_2023_24, round(a.per_day) AS paid_per_day_2024_25,
       round(100 * (a.per_day / b.per_day - 1), 1) AS pct_change,
       round(100 * (a.per_day_without_flex / b.per_day_without_flex - 1), 1) AS pct_change_without_flex,
       round(b.per_trip, 2) AS per_trip_2023_24, round(a.per_trip, 2) AS per_trip_2024_25
FROM paid b
JOIN paid a USING (trip_group, period)
WHERE b.season = '2023-24' AND a.season = '2024-25'
ORDER BY 1 DESC, 2;

-- A6: Flex Fare next to the other trips in the fee period of 2025.
WITH counted AS (
    SELECT measure, flex_fare, value, count(*) AS n
    FROM mart.fee_comparison
    CROSS JOIN LATERAL (VALUES ('miles', trip_distance), ('minutes', duration_minutes), ('total paid', total_amount)) AS m (measure, value)
    WHERE period = '2) fee period' AND season = '2024-25' AND value IS NOT NULL
    GROUP BY 1, 2, 3
),
running AS (
    SELECT *, sum(n) OVER (PARTITION BY measure, flex_fare ORDER BY value) AS up_to_here,
           sum(n) OVER (PARTITION BY measure, flex_fare) AS all_trips
    FROM counted
)
SELECT measure, min(value) FILTER (WHERE flex_fare AND up_to_here >= all_trips / 2) AS median_flex_fare,
       min(value) FILTER (WHERE NOT flex_fare AND up_to_here >= all_trips / 2) AS median_other_trips
FROM running
GROUP BY measure
ORDER BY measure;

-- A7: is the change in speed there every week? Change of the median mph against the same week one year earlier,
-- trips of 1 to 3 miles, without Flex Fare.
WITH counted AS (
    SELECT period, week, trip_group, season, mph, count(*) AS n
    FROM mart.fee_comparison
    WHERE trip_distance BETWEEN 1 AND 3 AND mph IS NOT NULL AND NOT flex_fare
    GROUP BY 1, 2, 3, 4, 5
),
running AS (
    SELECT *, sum(n) OVER (PARTITION BY period, week, trip_group, season ORDER BY mph) AS up_to_here,
           sum(n) OVER (PARTITION BY period, week, trip_group, season) AS all_trips
    FROM counted
),
medians AS (
    SELECT period, week, trip_group, season, min(mph) FILTER (WHERE up_to_here >= all_trips / 2) AS median
    FROM running
    GROUP BY 1, 2, 3, 4
),
changes AS (
    SELECT period, week, trip_group,
           100 * (max(median) FILTER (WHERE season = '2024-25') / max(median) FILTER (WHERE season = '2023-24') - 1) AS pct
    FROM medians
    GROUP BY 1, 2, 3
)
SELECT period, week, round(max(pct) FILTER (WHERE trip_group <> 'other trips'), 1) AS pct_change_fee_zone,
       round(max(pct) FILTER (WHERE trip_group = 'other trips'), 1) AS pct_change_other_trips,
       round(max(pct) FILTER (WHERE trip_group <> 'other trips') - max(pct) FILTER (WHERE trip_group = 'other trips'), 1) AS difference
FROM changes
GROUP BY 1, 2
ORDER BY 1, 2;

-- A8: which trips paid the fee, by where they start and end (from 2025-01-06, the first full day).
WITH trips AS (
    SELECT pickup_zone_id IN (SELECT zone_id FROM mart.fee_zones) AS starts_in, dropoff_zone_id IN (SELECT zone_id FROM mart.fee_zones) AS ends_in,
           count(*) AS trips, count(*) FILTER (WHERE cbd_congestion_fee > 0) AS with_fee
    FROM mart.fact_trips
    WHERE pickup_date >= '2025-01-06' AND NOT is_reversed AND NOT is_likely_cancelled
    GROUP BY 1, 2
)
SELECT CASE WHEN starts_in AND ends_in THEN 'inside the fee zone' WHEN starts_in THEN 'leaves the fee zone'
            WHEN ends_in THEN 'enters the fee zone' ELSE 'starts and ends outside' END AS trip,
       trips, round(100 * trips / sum(trips) OVER (), 1) AS pct_of_trips, round(100.0 * with_fee / trips, 1) AS pct_with_fee
FROM trips
ORDER BY pct_with_fee DESC;

-- A9: the fee zones.
SELECT zone_id, zone_name, borough, same_zone_trips, pct_with_fee
FROM mart.fee_zones
JOIN mart.dim_zone USING (zone_id)
ORDER BY pct_with_fee, zone_id;
