-- Split one staging month into clean.trips and clean.rejected_trips. Run by src/clean_trips.py.
-- All cleaning rules are in this file. The evidence is in docs/data_findings.md, sections 12 and 14.

DELETE FROM clean.rejected_trips WHERE file_month = %(month)s;

-- Rejected: the trip cannot be placed in time, or its amount cannot be used.
INSERT INTO clean.rejected_trips
SELECT reject_reason, file_month, source_row, vendorid, tpep_pickup_datetime, tpep_dropoff_datetime,
       passenger_count, trip_distance, ratecodeid, store_and_fwd_flag, pulocationid, dolocationid,
       payment_type, fare_amount, extra, mta_tax, tip_amount, tolls_amount, improvement_surcharge,
       total_amount, congestion_surcharge, airport_fee, cbd_congestion_fee
FROM (
    SELECT s.*,
           CASE
               WHEN s.tpep_pickup_datetime < to_date(s.file_month, 'YYYY-MM') - interval '1 day'
                 OR s.tpep_pickup_datetime >= to_date(s.file_month, 'YYYY-MM') + interval '1 month 1 day'
                   THEN 'pickup_far_from_file_month'
               WHEN s.total_amount < 0 AND r.negative_row IS NOT NULL THEN 'reversal_of_another_row'
               WHEN s.total_amount < 0 THEN 'negative_total_without_original'
               WHEN s.fare_amount > 500 AND s.trip_distance < 20 AND s.ratecodeid IS DISTINCT FROM 5
                   THEN 'impossible_fare'
           END AS reject_reason
    FROM staging.yellow_trips s
    LEFT JOIN clean.reversal_pairs r ON r.negative_month = s.file_month AND r.negative_row = s.source_row
    WHERE s.file_month = %(month)s
) classified
WHERE reject_reason IS NOT NULL;

-- Everything else is kept. A single impossible value becomes NULL, the trip stays.
INSERT INTO clean.trips
WITH measured AS (
    SELECT s.*,
           extract(epoch FROM s.tpep_dropoff_datetime - s.tpep_pickup_datetime) / 60.0 AS minutes
    FROM staging.yellow_trips s
    WHERE s.file_month = %(month)s
      AND NOT EXISTS (SELECT 1 FROM clean.rejected_trips j
                      WHERE j.file_month = s.file_month AND j.source_row = s.source_row)
),
checked AS (
    SELECT m.*,
           minutes > 0 AND trip_distance / (nullif(minutes, 0) / 60.0) > 100 AS too_fast,
           trip_distance = 0 AND pulocationid = dolocationid AND minutes < 1 AS likely_cancelled
    FROM measured m
)
SELECT c.file_month, c.source_row, c.vendorid, c.tpep_pickup_datetime, c.tpep_dropoff_datetime,
       CASE WHEN minutes > 0 AND minutes <= 600 AND NOT (too_fast AND trip_distance <= 100)
            THEN minutes END,
       CASE WHEN passenger_count BETWEEN 1 AND 6 THEN passenger_count END,
       CASE WHEN likely_cancelled THEN 0
            WHEN trip_distance = 0 OR too_fast OR (trip_distance > 100 AND minutes <= 0) THEN NULL
            ELSE trip_distance END,
       ratecodeid, store_and_fwd_flag, pulocationid, dolocationid, payment_type,
       fare_amount, extra, mta_tax, tip_amount, tolls_amount, improvement_surcharge,
       congestion_surcharge, airport_fee, cbd_congestion_fee, total_amount,
       o.original_row IS NOT NULL,
       likely_cancelled
FROM checked c
LEFT JOIN (SELECT DISTINCT original_row FROM clean.reversal_pairs WHERE original_month = %(month)s) o
       ON o.original_row = c.source_row;
