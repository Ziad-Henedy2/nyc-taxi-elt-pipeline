# Problems met and how they were solved

## 1. The amounts did not add up

**What was seen.** `total_amount` was different from the sum of the amount columns in 27% to 36% of the trips of each month (2024-12 to 2025-02).

**How it was found.** Splitting the difference by `VendorID` showed two ways of recording the same fees. The vendors are the companies that supply the meter and payment system in the taxi. The files contain four; vendors 1 and 2 have more than 99% of the trips. One trip of each, both with 2.50 + 0.75 = 3.25 of congestion fees:

| Column | Vendor 1 | Vendor 2 |
|--------|----------|----------|
| fare_amount | 8.60 | 9.30 |
| **extra** | **3.25** | **0.00** |
| mta_tax | 0.50 | 0.50 |
| tip_amount | 2.65 | 2.81 |
| improvement_surcharge | 1.00 | 1.00 |
| congestion_surcharge + cbd_congestion_fee | 3.25 | 3.25 |
| **total_amount** | **16.00** | **16.86** |

- Vendor 1 writes the fees twice: added together inside `extra`, and again in their own columns. The passenger paid them once. Adding every column gives 19.25 instead of 16.00.
- Vendor 2 writes them only in their own columns, so they have to be added. Its `extra` holds other surcharges only: it is 0.00 on 51% of the trips, and 1.00 or 2.50 on most of the others.

**Check.** For vendor 1 the sum without the fee columns matches `total_amount` in 100.00% of the trips. After the fees are taken out of its `extra`, the remaining values are the same as those of vendor 2 (0.00, 1.00, 2.50, 5.00, 6.00, 7.50) with similar shares.

**Rule.** Revenue comes from `total_amount`. The columns are never added up without treating vendor 1 separately.

`payment_type` 0 trips are a different case: their `congestion_surcharge` is NULL, and 73.22% of them have exactly 2.50 that no column explains.

Source: `sql/03_amount_and_reversal_checks.sql` (H23, H24), `sql/06_extra_by_vendor.sql`.

## 2. The cleaning queries were too slow

**Finding the original of each negative row.** The first version joined the 20 million staging rows to themselves. `EXPLAIN` showed a merge join: PostgreSQL sorted all rows on disk to find the originals of 300,103 negative rows. Now the negative rows go into a small temporary table, followed by `ANALYZE`, and the plan is a hash join that reads the other rows once. Both versions return the same 261,003 pairs.

**Marking reversed trips.** An `EXISTS` in the select list looked harmless, but the plan showed a sequential scan of the 261,003 pairs for every trip of the month, about 3 million times. The run was cancelled before it finished. Replacing it with one `LEFT JOIN` changed the estimated cost from 8.6 billion to 479 thousand, and the month (2024-01) finished in 76 seconds.

Source: `sql/build_reversal_pairs.sql`, `sql/clean_month.sql`.

## 3. Trips that last almost 24 hours

**What was seen.** 7,526 trips last between 23 and 24 hours, more than the 3,866 that last between 3 and 23 hours.

**How it was read.** Their median distance is 1.85 miles and their median fare 14.90, close to a normal trip. A taxi that was really in use for 23 hours would show it in the fare. The likely explanation is a wrong dropoff time, not a wrong trip.

**Rule.** The trip stays and counts for trips and revenue. Only `duration_minutes` becomes NULL, so averages of duration are not affected. The same rule applies to any duration above 10 hours, zero or negative.

Source: `sql/05_validation_rules.sql` (V2), findings section 14.

## 4. Two months built at the same time stopped each other

**What was seen.** The first full build of the star schema failed with `deadlock detected`. Two months run in parallel, and at the end each one replaces its partition of `mart.fact_trips`. That step locks the dimensions (new foreign keys) and the fact table (old partition removed), and each month was waiting for a lock the other one held. PostgreSQL cancelled one of them; its transaction was rolled back, so no data was damaged.

**Solution.** Filling the tables, the long part, still runs in parallel. The swap takes an advisory lock first (`pg_advisory_xact_lock`), so only one month is swapped at a time.

Source: `src/build_mart.py`.

## 5. The calendar lost a day

**What was seen.** A foreign key rejected a trip of 2025-03-01 because the date was not in `dim_date`, although the calendar was generated up to the date of the last trip.

**Cause.** `generate_series` with dates and an interval returns timestamps with time zone. The database runs in the time zone Africa/Cairo, where daylight saving time starts at midnight: on that day 00:00 does not exist, the series moved to 01:00 and stayed there, and the last day fell after the end of the range.

**Solution.** The calendar adds whole numbers of days to a date, which does not depend on a time zone. `dim_date` now has 458 days, one for each day from 2023-11-30 to 2025-03-01. Without the foreign key, the trip would have disappeared in the first join without an error.

Source: `sql/create_mart.sql`.
