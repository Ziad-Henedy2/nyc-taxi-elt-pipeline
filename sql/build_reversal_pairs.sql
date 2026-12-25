-- Same trip = same vendor, times and zones (findings, section 12). The search covers all months
-- because an original can be in the file of another month. If a negative row has several positive
-- records, the one with the closest amount is its original.

-- The negative rows go to a small analyzed table first, so that PostgreSQL hashes them and reads
-- the other rows once. Joining staging to itself directly made it sort all rows on disk.
CREATE TEMP TABLE negative_rows ON COMMIT DROP AS
SELECT file_month, source_row, vendorid, tpep_pickup_datetime, tpep_dropoff_datetime,
       pulocationid, dolocationid, total_amount
FROM staging.yellow_trips
WHERE total_amount < 0;

ANALYZE negative_rows;

TRUNCATE clean.reversal_pairs;

INSERT INTO clean.reversal_pairs
SELECT DISTINCT ON (n.file_month, n.source_row)
       n.file_month, n.source_row, p.file_month, p.source_row
FROM negative_rows n
JOIN staging.yellow_trips p
  ON  p.vendorid = n.vendorid
  AND p.tpep_pickup_datetime = n.tpep_pickup_datetime
  AND p.tpep_dropoff_datetime = n.tpep_dropoff_datetime
  AND p.pulocationid = n.pulocationid
  AND p.dolocationid = n.dolocationid
WHERE p.total_amount >= 0
ORDER BY n.file_month, n.source_row, abs(p.total_amount + n.total_amount), p.file_month, p.source_row;
