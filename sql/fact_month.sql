-- Fill the new, still separate table of one month. Run by src/build_mart.py.
INSERT INTO {table}
SELECT file_month, source_row, pickup_at::date, extract(hour FROM pickup_at), vendor_id,
       pickup_zone_id, dropoff_zone_id, coalesce(rate_code_id, -1), payment_type,
       is_reversed, is_likely_cancelled, passenger_count, trip_distance, duration_minutes, fare_amount,
       -- Vendor 1 repeats the fees inside extra, except for payment type 0 (docs/problems_solved.md).
       CASE WHEN vendor_id = 1 AND payment_type <> 0
            THEN extra - coalesce(congestion_surcharge, 0) - coalesce(airport_fee, 0) - coalesce(cbd_congestion_fee, 0)
            ELSE extra END,
       mta_tax, tip_amount, tolls_amount, improvement_surcharge,
       congestion_surcharge, airport_fee, cbd_congestion_fee, total_amount
FROM clean.trips
WHERE file_month = %(month)s;
