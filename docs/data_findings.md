# Data profiling findings

Observations from profiling the raw files with `python src/profile_raw.py` (full output in `docs/profile_output.txt`, per-file profiles in `docs/profiles/`). They are recorded before the cleaning rules are designed: every rule in the pipeline should trace back to evidence here.

Each observation is labelled:
- **Observed**: read directly from the profile output.
- **Hypothesis**: an interpretation that still has to be tested (see section 6).

`approx_unique` in the profile is an approximate count (HyperLogLog). It is used only as an indication, never to prove uniqueness.

## 1. Files

| File | Size | Rows | Columns |
|------|------|------|---------|
| yellow_tripdata_2024-12.parquet | 61.5 MB | 3,668,371 | 19 |
| yellow_tripdata_2025-01.parquet | 59.2 MB | 3,475,226 | 20 |
| yellow_tripdata_2025-02.parquet | 60.3 MB | 3,577,543 | 20 |
| taxi_zone_lookup.csv | 12 KB | 265 | 4 |

Total trips: 10,721,140.

## 2. Schema differences between months

- **Observed**: the only change is the column `cbd_congestion_fee` (DOUBLE), present from 2025-01 and absent in 2024-12. No column was removed and no column changed type.
- **Observed**: `cbd_congestion_fee` has 0% nulls in 2025-01 and 2025-02.
- **Consequence for the design**: staging has to accept a column that exists only in some files (nullable for 2024-12).

## 3. Time range of each file

| File | Pickup min | Pickup max | Dropoff min | Dropoff max |
|------|-----------|-----------|-------------|-------------|
| 2024-12 | 2008-12-31 23:03:59 | 2025-03-23 20:42:06 | 2009-01-01 00:30:36 | 2025-03-23 22:52:56 |
| 2025-01 | 2024-12-31 20:47:55 | 2025-02-01 00:00:44 | 2024-12-18 07:52:40 | 2025-02-01 23:44:11 |
| 2025-02 | 2025-01-31 22:22:53 | 2025-03-01 00:06:32 | 2025-01-31 22:30:00 | 2025-03-01 23:13:42 |

- **Observed**: the 2024-12 file contains pickups from 2008 and from March 2025, far outside December 2024.
- **Observed**: the 2025-01 and 2025-02 files contain pickups a few hours before the first day and shortly after the last day of the month. The 2025-01 file contains a dropoff on 2024-12-18.
- **Observed**: the first rows of the 2024-12 file include a trip with pickup 2024-11-30 23:56:04 and dropoff 2024-12-01 00:28:15.
- **Hypothesis (H3)**: a trip is assigned to a monthly file by a rule that is not obvious (possibly the dropoff time). It has to be established before deciding which rows are out of range.

## 4. Columns

### Missing values
- **Observed**: `passenger_count`, `RatecodeID`, `store_and_fwd_flag`, `congestion_surcharge` and `Airport_fee` have exactly the same null percentage in each file: 8.89% (2024-12), 15.54% (2025-01), 22.56% (2025-02). All other columns have 0% nulls.
- **Hypothesis (H1)**: the same rows are null in all five columns, they come from a specific `VendorID`, and their share grows from month to month.

### Distance
| File | min | max | mean | median |
|------|-----|-----|------|--------|
| 2024-12 | 0.0 | 328,827.63 | 5.09 | 1.67 |
| 2025-01 | 0.0 | 276,423.57 | 5.86 | 1.67 |
| 2025-02 | 0.0 | 228,782.51 | 6.03 | 1.71 |

- **Observed**: the maximum distances are physically impossible for a taxi trip, and the mean is far above the median.
- **Observed**: the minimum is 0.0 in every file.
- **Hypothesis (H2)**: very large values are recording errors, and zero-distance trips include cancelled or void trips.

### Amounts
| Column | 2024-12 (min / max) | 2025-01 (min / max) | 2025-02 (min / max) |
|--------|---------------------|---------------------|---------------------|
| fare_amount | -975.0 / 3,033.1 | -900.0 / 863,372.12 | -1,807.6 / 132,531.36 |
| total_amount | -951.0 / 3,037.1 | -901.0 / 863,380.37 | -1,832.85 / 132,555.41 |
| tip_amount | -80.0 / 471.0 | -86.0 / 400.0 | -220.0 / 440.0 |
| tolls_amount | -70.38 / 120.15 | -126.94 / 170.94 | -113.93 / 115.87 |
| extra | -9.25 / 14.25 | -7.5 / 15.0 | -7.5 / 22.55 |

- **Observed**: all amount columns contain negative values in every file; `mta_tax` (-0.5 to 10.5), `improvement_surcharge` (-1.0 to 1.0), `congestion_surcharge` (-2.5 to 2.5) and `Airport_fee` (min -1.75) too.
- **Observed**: `fare_amount` reaches 863,372.12 in 2025-01 (standard deviation 463 against a median of 12.26) and 132,531.36 in 2025-02.
- **Observed**: median `fare_amount` is 14.21 (2024-12), 12.26 (2025-01) and 12.78 (2025-02), while median `trip_distance` is 1.67, 1.67 and 1.71.
- **Hypothesis (H4)**: negative amounts are refunds, disputes or voided trips, related to `payment_type`.
- **Hypothesis (H7)**: `total_amount` equals the sum of its components, and the extreme values break that equality.

### Fees that changed between months
- **Observed**: `Airport_fee` maximum is 1.75 in 2024-12 and 6.75 in 2025-01 and 2025-02.
- **Observed**: `cbd_congestion_fee` maximum is 0.75 in 2025-01 and 1.25 in 2025-02; in both files the lower quartile is 0.0 and the median and upper quartile are 0.75 (mean 0.48 in 2025-01, 0.54 in 2025-02). The first rows of 2025-01 show 0.0 and the first rows of 2025-02 show 0.75.
- **Hypothesis (H8)**: the fee is applied only from a certain date and only for certain zones, so values of 0.0 are concentrated early in January.

### Codes
- **Observed**: `VendorID` ranges 1 to 7 with an approximate distinct count of 4 in every file.
- **Observed**: `payment_type` ranges 0 to 4 in 2024-12 and 2025-02, and 0 to 5 in 2025-01.
- **Observed**: `RatecodeID` ranges 1 to 99 (approximately 7 distinct values) in every file.
- **Observed**: `store_and_fwd_flag` takes only the values `N` and `Y`.
- **Observed**: `passenger_count` ranges 0 to 9 in every file.
- **Hypothesis (H5)**: the meaning of code values (`0` and `5` in `payment_type`, `99` in `RatecodeID`, the values of `VendorID`) is defined in the official data dictionary, not inferable from the data alone.

### Locations
- **Observed**: `PULocationID` and `DOLocationID` range 1 to 265 in every file, the same range as `LocationID` in the zone lookup.
- **Hypothesis (H6)**: every location id in the trips exists in the lookup, and the lookup ids are unique (to be verified with exact distinct counts and a join).

## 5. Zone lookup (taxi_zone_lookup.csv)

- **Observed**: 265 rows, columns `LocationID` (1 to 265), `Borough`, `Zone`, `service_zone`; 0% nulls.
- **Observed**: `Borough` has about 8 distinct values and its maximum value alphabetically is `Unknown`; `service_zone` has about 5.
- **Open**: which ids are labelled `Unknown`, and whether they are used by trips.

## 6. Hypotheses to test

| Id | Hypothesis | Test | Status |
|----|-----------|------|--------|
| H1 | Null columns come from the same rows and the same vendor | Count rows null in all five columns; group by `VendorID` and by month | Open |
| H2 | Large and zero distances are errors | Count trips above a distance threshold; zero-distance trips with positive fare | Open |
| H3 | Rule that assigns trips to monthly files | Count trips per month of pickup and of dropoff in each file | Open |
| H4 | Negative amounts are refunds or voids | Group negative-fare rows by `payment_type` | Open |
| H5 | Codes are documented | Compare distinct values with the official data dictionary | Open |
| H6 | Referential integrity of location ids | Left join trips to the lookup; exact distinct count of lookup ids | Open |
| H7 | `total_amount` is the sum of its components | Compare `total_amount` with the sum of the amount columns | Open |
| H8 | `cbd_congestion_fee` depends on date and zone | Fee by day and by pickup zone in 2025-01 | Open |
| H9 | Dropoff is never before pickup | Count rows where dropoff is earlier than pickup, and trip duration distribution | Open |
| H10 | `passenger_count = 0` means the driver did not enter a value, not an invalid trip | Count zero-passenger trips; compare their fare and distance with the rest; overlap with the null rows | Open |
| H11 | `RatecodeID` identifies the tariff applied to the trip | Group by `RatecodeID`: trip count, mean fare, mean distance, most frequent pickup and dropoff zones | Open |
| H12 | Median fare dropped after 2024-12 although median distance did not | Fare per mile by month; share of trips by rate code and by airport zones | Open |
| H13 | `store_and_fwd_flag` marks records held in the vehicle before being sent | Official data dictionary; share of `Y` by vendor and month | Open |

## 7. Provisional design decisions

These follow from the facts above and may change once the hypotheses are tested.

1. Load every file into staging unchanged; staging keeps all rows, including the invalid ones, so cleaning can be re-run without re-extracting.
2. Staging must tolerate columns that are absent in some files (`cbd_congestion_fee` in 2024-12).
3. Invalid rows are not deleted: they go to a rejected-rows table with the reason, and the number of rejected rows per rule is reported.
4. Cleaning thresholds (distance, fare, dates) are decided from the results of section 6, not from assumptions.
5. An invalid value does not necessarily invalidate the whole row: depending on the evidence, a bad value in a non-essential column (for example `passenger_count`) can be set to NULL while the trip is kept.
