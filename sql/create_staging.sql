-- Staging: an unchanged copy of the source files. Run by src/load_staging.py, safe to run again.

CREATE SCHEMA IF NOT EXISTS staging;

-- One partition per monthly file, so one month can be reloaded without touching the others.
-- Column types follow the Parquet files; amounts become numeric later, in the star schema.
CREATE TABLE IF NOT EXISTS staging.yellow_trips (
    file_month            text   NOT NULL,  -- month in the file name, not the pickup month
    source_row            bigint NOT NULL,  -- position in the file; with file_month it identifies a row
    vendorid              integer,
    tpep_pickup_datetime  timestamp,
    tpep_dropoff_datetime timestamp,
    passenger_count       bigint,
    trip_distance         double precision,
    ratecodeid            bigint,
    store_and_fwd_flag    text,
    pulocationid          integer,
    dolocationid          integer,
    payment_type          bigint,
    fare_amount           double precision,
    extra                 double precision,
    mta_tax               double precision,
    tip_amount            double precision,
    tolls_amount          double precision,
    improvement_surcharge double precision,
    total_amount          double precision,
    congestion_surcharge  double precision,
    airport_fee           double precision,
    cbd_congestion_fee    double precision  -- not in the files before 2025-01, NULL there
) PARTITION BY LIST (file_month);

CREATE TABLE IF NOT EXISTS staging.taxi_zones (
    locationid   integer,
    borough      text,
    zone         text,
    service_zone text
);

-- A row is written in the same transaction as the data, so it exists only for complete loads.
CREATE TABLE IF NOT EXISTS staging.load_log (
    load_id     bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    file_name   text        NOT NULL,
    rows_loaded bigint      NOT NULL,
    started_at  timestamptz NOT NULL,
    finished_at timestamptz NOT NULL
);
