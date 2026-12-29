-- Rebuild the weather dimension from staging. Run by src/load_weather.py.
TRUNCATE mart.dim_weather_hour;
INSERT INTO mart.dim_weather_hour
SELECT start_of_hour::date, extract(hour FROM start_of_hour), temperature_2m, precipitation, snowfall, snow_depth,
       wind_speed_10m, precipitation = 0 AND snowfall = 0
FROM (
    SELECT s.time AT TIME ZONE 'UTC' AT TIME ZONE 'America/New_York' AS start_of_hour,
           s.temperature_2m, s.snow_depth, s.wind_speed_10m, e.precipitation, e.snowfall
    FROM staging.weather_hours s
    -- The rain of an hour is stored at its end, in the next row.
    JOIN staging.weather_hours e ON e.time = s.time + interval '1 hour'
) hours;
