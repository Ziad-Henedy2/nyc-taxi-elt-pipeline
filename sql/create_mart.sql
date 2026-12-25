-- Star schema: one fact table and five dimensions. Run by src/build_mart.py, safe to run again.
-- Code meanings: TLC data dictionary for yellow taxi trip records, 5 November 2026.

CREATE SCHEMA IF NOT EXISTS mart;

CREATE TABLE IF NOT EXISTS mart.dim_vendor (
    vendor_id   smallint PRIMARY KEY,
    vendor_name text NOT NULL
);
INSERT INTO mart.dim_vendor VALUES
    (1, 'Creative Mobile Technologies'), (2, 'Curb Mobility'), (6, 'Myle Technologies'), (7, 'Helix')
ON CONFLICT (vendor_id) DO UPDATE SET vendor_name = excluded.vendor_name;

-- -1 stands for a missing code, so that an inner join does not lose the trip.
CREATE TABLE IF NOT EXISTS mart.dim_rate_code (
    rate_code_id   smallint PRIMARY KEY,
    rate_code_name text NOT NULL
);
INSERT INTO mart.dim_rate_code VALUES
    (-1, 'Not recorded'), (1, 'Standard rate'), (2, 'JFK'), (3, 'Newark'), (4, 'Nassau or Westchester'),
    (5, 'Negotiated fare'), (6, 'Group ride'), (99, 'Unknown')
ON CONFLICT (rate_code_id) DO UPDATE SET rate_code_name = excluded.rate_code_name;

CREATE TABLE IF NOT EXISTS mart.dim_payment_type (
    payment_type_id   smallint PRIMARY KEY,
    payment_type_name text NOT NULL
);
INSERT INTO mart.dim_payment_type VALUES
    (0, 'Flex Fare'), (1, 'Credit card'), (2, 'Cash'), (3, 'No charge'), (4, 'Dispute'), (5, 'Unknown'), (6, 'Voided trip')
ON CONFLICT (payment_type_id) DO UPDATE SET payment_type_name = excluded.payment_type_name;

CREATE TABLE IF NOT EXISTS mart.dim_zone (
    zone_id      smallint PRIMARY KEY,
    borough      text NOT NULL,
    zone_name    text NOT NULL,
    service_zone text NOT NULL
);
INSERT INTO mart.dim_zone
SELECT locationid, borough, zone, service_zone FROM staging.taxi_zones
ON CONFLICT (zone_id) DO UPDATE
SET borough = excluded.borough, zone_name = excluded.zone_name, service_zone = excluded.service_zone;

CREATE TABLE IF NOT EXISTS mart.dim_date (
    date_id         date PRIMARY KEY,
    year            smallint NOT NULL,
    month           smallint NOT NULL,
    day             smallint NOT NULL,
    weekday         text     NOT NULL,
    is_weekend      boolean  NOT NULL,
    season          text,              -- '2023-24' or '2024-25' for December to February, else NULL
    cbd_fee_active  boolean  NOT NULL  -- the congestion zone fee started on 2025-01-05
);
INSERT INTO mart.dim_date
SELECT d, extract(year FROM d), extract(month FROM d), extract(day FROM d),
       to_char(d, 'FMDay'), extract(isodow FROM d) >= 6,
       CASE WHEN d >= '2023-12-01' AND d < '2024-03-01' THEN '2023-24'
            WHEN d >= '2024-12-01' AND d < '2025-03-01' THEN '2024-25' END,
       d >= '2025-01-05'
-- Whole days are added to a date. A series of timestamps depends on the time zone of the server
-- and lost the last day where daylight saving time starts at midnight.
FROM (
    SELECT first_day + generate_series(0, last_day - first_day) AS d
    FROM (SELECT min(pickup_at)::date AS first_day, max(pickup_at)::date AS last_day FROM clean.trips) span
) days
ON CONFLICT (date_id) DO NOTHING;

-- Grain: one row per trip. (file_month, source_row) leads back to clean.trips and staging.
CREATE TABLE IF NOT EXISTS mart.fact_trips (
    file_month            text     NOT NULL,
    source_row            bigint   NOT NULL,
    pickup_date           date     NOT NULL REFERENCES mart.dim_date,
    pickup_hour           smallint NOT NULL,
    vendor_id             smallint NOT NULL REFERENCES mart.dim_vendor,
    pickup_zone_id        smallint NOT NULL REFERENCES mart.dim_zone,
    dropoff_zone_id       smallint NOT NULL REFERENCES mart.dim_zone,
    rate_code_id          smallint NOT NULL REFERENCES mart.dim_rate_code,
    payment_type_id       smallint NOT NULL REFERENCES mart.dim_payment_type,
    is_reversed           boolean  NOT NULL,
    is_likely_cancelled   boolean  NOT NULL,
    passenger_count       smallint,
    trip_distance         numeric(8, 2),
    duration_minutes      numeric(6, 2),
    fare_amount           numeric(10, 2) NOT NULL,
    extra                 numeric(10, 2) NOT NULL,  -- without the fees below, for every vendor
    mta_tax               numeric(10, 2) NOT NULL,
    tip_amount            numeric(10, 2) NOT NULL,
    tolls_amount          numeric(10, 2) NOT NULL,
    improvement_surcharge numeric(10, 2) NOT NULL,
    congestion_surcharge  numeric(10, 2),
    airport_fee           numeric(10, 2),
    cbd_congestion_fee    numeric(10, 2),
    total_amount          numeric(10, 2) NOT NULL,
    PRIMARY KEY (file_month, source_row)
) PARTITION BY LIST (file_month);
