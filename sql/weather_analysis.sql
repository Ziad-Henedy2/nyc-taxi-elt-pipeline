-- Does the weather explain the change in speed in the fee zones (sql/fee_analysis.sql, A4 and A7)?
-- Run with:  python src/run_analysis.py sql/weather_analysis.sql   (after fee_analysis.sql, which builds mart.fee_zones)

-- B0: the trips of 1 to 3 miles behind the speeds in A4, with the weather of the hour of the pickup.
-- A LEFT JOIN, so that a trip without weather shows up in B1 instead of disappearing.
DROP TABLE IF EXISTS mart.speed_and_weather;
CREATE UNLOGGED TABLE mart.speed_and_weather AS
SELECT p.period, p.season, (f.pickup_date - p.first_day) / 7 + 1 AS week, extract(isodow FROM f.pickup_date) >= 6 AS is_weekend, f.pickup_hour,
       f.pickup_zone_id IN (SELECT zone_id FROM mart.fee_zones) OR f.dropoff_zone_id IN (SELECT zone_id FROM mart.fee_zones) AS in_fee_zone,
       f.payment_type_id = 0 AS flex_fare, w.is_dry, round(f.trip_distance / (f.duration_minutes / 60), 2) AS mph
FROM mart.fact_trips f
JOIN (VALUES ('1) before the fee', '2023-24', date '2023-12-03', date '2023-12-23'),
             ('1) before the fee', '2024-25', date '2024-12-01', date '2024-12-21'),
             ('2) fee period', '2023-24', date '2024-01-07', date '2024-02-24'),
             ('2) fee period', '2024-25', date '2025-01-05', date '2025-02-22')
     ) AS p (period, season, first_day, last_day)
  ON f.pickup_date BETWEEN p.first_day AND p.last_day
LEFT JOIN mart.dim_weather_hour w ON w.weather_date = f.pickup_date AND w.weather_hour = f.pickup_hour
WHERE NOT f.is_reversed AND NOT f.is_likely_cancelled AND f.trip_distance BETWEEN 1 AND 3 AND f.duration_minutes > 0;

ANALYZE mart.speed_and_weather;

-- B1: trips compared, and the share picked up in a dry hour.
SELECT period, season, count(*) AS trips, count(*) FILTER (WHERE is_dry IS NULL) AS without_weather,
       round(100.0 * count(*) FILTER (WHERE is_dry) / count(*), 1) AS pct_in_dry_hours
FROM mart.speed_and_weather
GROUP BY 1, 2
ORDER BY 1, 2;

-- B2: change of the median mph against the same weeks one year earlier. The rows for all hours repeat A4.
-- difference = fee zones minus other trips, in percentage points.
WITH counted AS (
    SELECT is_dry, flex_fare, in_fee_zone, period, season, mph, count(*) AS n
    FROM mart.speed_and_weather
    GROUP BY 1, 2, 3, 4, 5, 6
),
included AS (
    SELECT h.hours, v.included, in_fee_zone, period, season, mph, sum(n) AS n
    FROM counted
    JOIN (VALUES ('all hours', true), ('all hours', false), ('dry hours', true), ('wet hours', false)) AS h (hours, is_dry) USING (is_dry)
    JOIN (VALUES ('all trips', true), ('all trips', false), ('without Flex Fare', false)) AS v (included, flex_fare) USING (flex_fare)
    GROUP BY 1, 2, 3, 4, 5, 6
),
running AS (
    SELECT *, sum(n) OVER (PARTITION BY hours, included, in_fee_zone, period, season ORDER BY mph) AS up_to_here,
           sum(n) OVER (PARTITION BY hours, included, in_fee_zone, period, season) AS all_trips
    FROM included
),
medians AS (
    SELECT hours, included, in_fee_zone, period, season, min(mph) FILTER (WHERE up_to_here >= all_trips / 2) AS median
    FROM running
    GROUP BY 1, 2, 3, 4, 5
),
changes AS (
    SELECT hours, included, period, in_fee_zone, max(median) FILTER (WHERE season = '2023-24') AS y1, max(median) FILTER (WHERE season = '2024-25') AS y2
    FROM medians
    GROUP BY 1, 2, 3, 4
)
SELECT included, hours, period, max(y1) FILTER (WHERE in_fee_zone) AS zone_2023_24, max(y2) FILTER (WHERE in_fee_zone) AS zone_2024_25,
       round(max(100 * (y2 / y1 - 1)) FILTER (WHERE in_fee_zone), 1) AS zone_pct,
       max(y1) FILTER (WHERE NOT in_fee_zone) AS other_2023_24, max(y2) FILTER (WHERE NOT in_fee_zone) AS other_2024_25,
       round(max(100 * (y2 / y1 - 1)) FILTER (WHERE NOT in_fee_zone), 1) AS other_pct,
       round(max(100 * (y2 / y1 - 1)) FILTER (WHERE in_fee_zone) - max(100 * (y2 / y1 - 1)) FILTER (WHERE NOT in_fee_zone), 1) AS difference
FROM changes
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3;

-- B3: the same comparison at the same time of the day. Dry hours can fall at other times of the day in the other winter, and the
-- time of the day changes the speed. Medians per hour and weekday or weekend, then the average change weighted by trips. Without Flex Fare.
WITH medians AS (
    SELECT hours, period, in_fee_zone, is_weekend, pickup_hour, season, count(*) AS n, percentile_cont(0.5) WITHIN GROUP (ORDER BY mph::float8) AS median
    FROM mart.speed_and_weather
    JOIN (VALUES ('all hours', true), ('all hours', false), ('dry hours', true)) AS h (hours, is_dry) USING (is_dry)
    WHERE NOT flex_fare
    GROUP BY 1, 2, 3, 4, 5, 6
),
changes AS (
    SELECT hours, period, in_fee_zone, least(a.n, b.n) AS n, 100 * (b.median / a.median - 1) AS pct
    FROM medians a
    JOIN medians b USING (hours, period, in_fee_zone, is_weekend, pickup_hour)
    WHERE a.season = '2023-24' AND b.season = '2024-25'
),
averages AS (
    SELECT hours, period, in_fee_zone, count(*) AS times_of_day, sum(n * pct) / sum(n) AS pct
    FROM changes
    GROUP BY 1, 2, 3
)
SELECT hours, period, min(times_of_day) AS times_of_day, round(max(pct) FILTER (WHERE in_fee_zone)::numeric, 1) AS zone_pct,
       round(max(pct) FILTER (WHERE NOT in_fee_zone)::numeric, 1) AS other_pct,
       round((max(pct) FILTER (WHERE in_fee_zone) - max(pct) FILTER (WHERE NOT in_fee_zone))::numeric, 1) AS difference
FROM averages
GROUP BY 1, 2
ORDER BY 1, 2;

-- B4: how much slower are wet hours than dry hours in the same weeks and at the same time of the day? Without Flex Fare,
-- times of the day with at least 100 trips on both sides, weighted by the trips in wet hours.
WITH medians AS (
    SELECT period, season, in_fee_zone, is_weekend, pickup_hour, is_dry, count(*) AS n, percentile_cont(0.5) WITHIN GROUP (ORDER BY mph::float8) AS median
    FROM mart.speed_and_weather
    WHERE NOT flex_fare
    GROUP BY 1, 2, 3, 4, 5, 6
    HAVING count(*) >= 100
)
SELECT w.period, w.season, CASE WHEN w.in_fee_zone THEN 'starts or ends in fee zone' ELSE 'other trips' END AS trip_group,
       count(*) AS times_of_day, sum(w.n) AS trips_in_wet_hours,
       round((sum(w.n * 100 * (w.median / d.median - 1)) / sum(w.n))::numeric, 1) AS pct_speed_in_wet_hours
FROM medians w
JOIN medians d USING (period, season, in_fee_zone, is_weekend, pickup_hour)
WHERE NOT w.is_dry AND d.is_dry
GROUP BY 1, 2, 3
ORDER BY 1, 2, 3 DESC;
