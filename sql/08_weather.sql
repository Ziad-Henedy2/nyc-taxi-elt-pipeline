-- SQL checks (round 8): is the weather data complete, and how different are the two winters?
-- Run with:  python src/run_sql.py sql/08_weather.sql
-- Files: 2024-12
-- The view `weather` (one row per hour, time in GMT) is created by src/run_sql.py. No trips are read here.

-- W0: hours in New York time. Both winters lie completely in standard time, 5 hours behind GMT.
-- Rain and snow are sums of the hour before the timestamp, so they belong to the local hour that starts one hour earlier.
-- The other values are measured at the timestamp itself.
CREATE TEMP TABLE local_hours AS
SELECT v.winter, v.time::timestamp - INTERVAL 5 HOUR AS hour_start, v.temperature_2m, v.snow_depth, v.wind_speed_10m,
       s.precipitation, s.rain, s.snowfall, s.weather_code
FROM weather v
JOIN weather s ON s.winter = v.winter AND s.time::timestamp = v.time::timestamp + INTERVAL 1 HOUR;

-- W1: rows per winter, duplicate hours, missing hours between the first and the last one, rows with a NULL.
SELECT winter, count(*) AS hours, count(*) - count(DISTINCT time) AS duplicate_hours,
       date_diff('hour', min(time::timestamp), max(time::timestamp)) + 1 - count(DISTINCT time) AS missing_hours,
       count(*) FILTER (WHERE temperature_2m + precipitation + rain + snowfall + snow_depth + weather_code + wind_speed_10m IS NULL) AS rows_with_null
FROM weather GROUP BY winter ORDER BY winter;

-- W2: does precipitation equal rain plus melted snow (snowfall in cm divided by 0.7, from the API documentation)?
SELECT winter, count(*) FILTER (WHERE precipitation > 0) AS hours_with_precipitation,
       round(max(abs(precipitation - rain - snowfall / 0.7)), 2) AS largest_difference_mm
FROM weather GROUP BY winter ORDER BY winter;

-- W3: totals per month in New York time.
SELECT strftime(hour_start, '%Y-%m') AS month, count(*) AS hours, round(avg(temperature_2m), 1) AS avg_temperature,
       round(sum(precipitation), 1) AS precipitation_mm, round(sum(snowfall), 1) AS snowfall_cm,
       count(*) FILTER (WHERE precipitation > 0) AS wet_hours, count(*) FILTER (WHERE snowfall > 0) AS snow_hours
FROM local_hours
WHERE strftime(hour_start, '%m') IN ('12', '01', '02')
GROUP BY 1 ORDER BY 1;

-- W4: hours by amount of precipitation, to see how many "wet" hours are close to nothing.
SELECT winter, CASE WHEN precipitation = 0 THEN '0' WHEN precipitation < 0.25 THEN '0.1 to 0.2' WHEN precipitation < 0.95 THEN '0.3 to 0.9'
                    WHEN precipitation < 2.45 THEN '1.0 to 2.4' ELSE '2.5 or more' END AS mm_in_the_hour,
       count(*) AS hours, round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY winter), 1) AS pct_of_hours
FROM local_hours
WHERE strftime(hour_start, '%m') IN ('12', '01', '02')
GROUP BY 1, 2 ORDER BY 1, 2;

-- W5: the weeks compared in the project question (sql/fee_analysis.sql, A1).
SELECT p.period, p.season, count(*) AS hours, round(100.0 * count(*) FILTER (WHERE precipitation > 0) / count(*), 1) AS pct_wet_hours,
       round(100.0 * count(*) FILTER (WHERE snowfall > 0) / count(*), 1) AS pct_snow_hours,
       round(sum(precipitation), 1) AS precipitation_mm, round(sum(snowfall), 1) AS snowfall_cm, round(avg(temperature_2m), 1) AS avg_temperature
FROM local_hours
JOIN (VALUES ('1) before the fee', '2023-24', DATE '2023-12-03', DATE '2023-12-23'),
             ('1) before the fee', '2024-25', DATE '2024-12-01', DATE '2024-12-21'),
             ('2) fee period', '2023-24', DATE '2024-01-07', DATE '2024-02-24'),
             ('2) fee period', '2024-25', DATE '2025-01-05', DATE '2025-02-22')) AS p (period, season, first_day, last_day)
  ON hour_start::date BETWEEN p.first_day AND p.last_day
GROUP BY 1, 2 ORDER BY 1, 2;
