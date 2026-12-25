-- Clean layer: every staging row goes to exactly one of clean.trips and clean.rejected_trips.
-- Run by src/clean_trips.py, safe to run again. (file_month, source_row) leads back to staging.

CREATE SCHEMA IF NOT EXISTS clean;

-- A negative row and the positive record of the same trip that it reverses.
CREATE TABLE IF NOT EXISTS clean.reversal_pairs (
    negative_month text   NOT NULL,
    negative_row   bigint NOT NULL,
    original_month text   NOT NULL,
    original_row   bigint NOT NULL,
    PRIMARY KEY (negative_month, negative_row)
);

CREATE TABLE IF NOT EXISTS clean.trips (
    file_month            text      NOT NULL,
    source_row            bigint    NOT NULL,
    vendor_id             smallint  NOT NULL,
    pickup_at             timestamp NOT NULL,
    dropoff_at            timestamp NOT NULL,
    duration_minutes      numeric(6, 2),  -- NULL when the recorded times cannot be right
    passenger_count       smallint,       -- NULL when 0, above 6 or missing
    trip_distance         numeric(8, 2),  -- miles; NULL when impossible or not recorded
    rate_code_id          smallint,
    store_and_fwd_flag    text,
    pickup_zone_id        smallint  NOT NULL,
    dropoff_zone_id       smallint  NOT NULL,
    payment_type          smallint  NOT NULL,
    fare_amount           numeric(10, 2) NOT NULL,
    extra                 numeric(10, 2) NOT NULL,
    mta_tax               numeric(10, 2) NOT NULL,
    tip_amount            numeric(10, 2) NOT NULL,
    tolls_amount          numeric(10, 2) NOT NULL,
    improvement_surcharge numeric(10, 2) NOT NULL,
    congestion_surcharge  numeric(10, 2),
    airport_fee           numeric(10, 2),
    cbd_congestion_fee    numeric(10, 2),
    total_amount          numeric(10, 2) NOT NULL,
    is_reversed           boolean   NOT NULL,  -- charged and then reversed: leave out of revenue
    is_likely_cancelled   boolean   NOT NULL,  -- no distance, same zone, under one minute
    PRIMARY KEY (file_month, source_row)
) PARTITION BY LIST (file_month);

-- The staging row as it was, with the first rule that rejected it.
CREATE TABLE IF NOT EXISTS clean.rejected_trips (
    reject_reason text NOT NULL,
    LIKE staging.yellow_trips,
    PRIMARY KEY (file_month, source_row)
);
