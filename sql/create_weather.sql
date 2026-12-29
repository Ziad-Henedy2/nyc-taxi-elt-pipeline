-- Hourly weather in staging and as a dimension. Run by src/load_weather.py, safe to run again.

-- Unchanged copy of the files: times in GMT, rain and snow as sums of the hour before the timestamp.
CREATE TABLE IF NOT EXISTS staging.weather_hours (
    time           timestamp PRIMARY KEY,
    temperature_2m double precision,
    precipitation  double precision,
    rain           double precision,
    snowfall       double precision,
    snow_depth     double precision,
    weather_code   integer,
    wind_speed_10m double precision
);

-- One row per hour in New York time. A trip finds its hour with (pickup_date, pickup_hour).
CREATE TABLE IF NOT EXISTS mart.dim_weather_hour (
    weather_date     date          NOT NULL,
    weather_hour     smallint      NOT NULL,
    temperature_c    numeric(4, 1) NOT NULL,  -- at the start of the hour, like snow depth and wind
    precipitation_mm numeric(5, 1) NOT NULL,  -- during the hour, melted snow included
    snowfall_cm      numeric(5, 2) NOT NULL,  -- during the hour
    snow_depth_m     numeric(4, 2) NOT NULL,
    wind_speed_kmh   numeric(4, 1) NOT NULL,
    is_dry           boolean       NOT NULL,  -- no rain and no snow during the hour, the street can still be wet
    PRIMARY KEY (weather_date, weather_hour)
);
