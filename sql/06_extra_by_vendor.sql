-- SQL checks (round 6): what is inside `extra` for the two main vendors?
-- Run with:  python src/run_sql.py sql/06_extra_by_vendor.sql
-- Files: 2023-12, 2024-01, 2024-02, 2024-12, 2025-01, 2025-02
-- The views `trips` (the monthly files stacked) and `zones` are created by src/run_sql.py.

-- X1: most frequent values of `extra` as recorded (positive totals, payment_type 0 left out).
SELECT VendorID, extra, count(*) AS trips,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY VendorID), 2) AS pct_of_vendor
FROM trips
WHERE VendorID IN (1, 2) AND payment_type <> 0 AND total_amount >= 0
GROUP BY VendorID, extra
QUALIFY row_number() OVER (PARTITION BY VendorID ORDER BY count(*) DESC, extra) <= 8
ORDER BY VendorID, trips DESC;

-- X2: the same after taking the three fee columns out of `extra` for vendor 1.
WITH net AS (
    SELECT VendorID,
           round(CASE WHEN VendorID = 1
                      THEN extra - coalesce(congestion_surcharge, 0) - coalesce(Airport_fee, 0) - coalesce(cbd_congestion_fee, 0)
                      ELSE extra END, 2) AS extra_without_fees
    FROM trips
    WHERE VendorID IN (1, 2) AND payment_type <> 0 AND total_amount >= 0
)
SELECT VendorID, extra_without_fees, count(*) AS trips,
       round(100.0 * count(*) / sum(count(*)) OVER (PARTITION BY VendorID), 2) AS pct_of_vendor
FROM net
GROUP BY VendorID, extra_without_fees
QUALIFY row_number() OVER (PARTITION BY VendorID ORDER BY count(*) DESC, extra_without_fees) <= 8
ORDER BY VendorID, trips DESC;

-- X3: one trip of each vendor, to follow the sum by hand.
SELECT DISTINCT VendorID, fare_amount, extra, mta_tax, tip_amount, tolls_amount, improvement_surcharge,
       congestion_surcharge, Airport_fee, cbd_congestion_fee, total_amount
FROM trips
WHERE (tpep_pickup_datetime = TIMESTAMP '2025-01-12 06:01:20' AND VendorID = 1 AND PULocationID = 230 AND DOLocationID = 246)
   OR (file_month = '2025-01' AND VendorID = 2 AND fare_amount = 9.3 AND tip_amount = 2.81 AND total_amount = 16.86
       AND extra = 0 AND cbd_congestion_fee = 0.75 AND CAST(tpep_pickup_datetime AS DATE) = DATE '2025-01-12')
ORDER BY VendorID;
