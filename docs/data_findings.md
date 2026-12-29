# Data profiling findings

Observations from profiling the raw files with `python src/profile_raw.py` (full output in `docs/profile_output.txt`, per-file profiles in `docs/profiles/`). They are recorded before the cleaning rules are designed: every rule in the pipeline should trace back to evidence here.

Each observation is labelled:
- **Observed**: read directly from the profile output.
- **Hypothesis**: an interpretation that still has to be tested (see section 6).

`approx_unique` in the profile is an approximate count (HyperLogLog). It is used only as an indication, never to prove uniqueness. The quartiles (`q25`, `q50`, `q75`) are estimates too and change slightly from run to run. Exact medians come from the SQL checks.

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
| H1 | Null columns come from the same rows and the same vendor | Count rows null in all five columns; group by `VendorID` and by month | Partly confirmed: same rows, but not one vendor (see 8) |
| H2 | Large and zero distances are errors | Count trips above a distance threshold; zero-distance trips with positive fare | Supported: 129 to 172 trips per file are above 100 miles |
| H3 | Rule that assigns trips to monthly files | Count trips per month of pickup and of dropoff in each file | Revised: files are assigned mostly by pickup month (see 8) |
| H4 | Negative amounts are refunds or voids | Group negative-fare rows by `payment_type` | Supported: negatives concentrate in `payment_type` 3, 4, 2, 0 |
| H5 | Codes are documented | Compare distinct values with the official data dictionary | Values listed (see 8); meanings compared in section 9 |
| H6 | Referential integrity of location ids | Left join trips to the lookup; exact distinct count of lookup ids | Confirmed: 0 trips without a matching zone |
| H7 | `total_amount` is the sum of its components | Compare `total_amount` with the sum of the amount columns | Rejected: 27% to 36% of trips do not add up (follow-up H15) |
| H8 | `cbd_congestion_fee` depends on date and zone | Fee by day and by pickup zone in 2025-01 | Partly confirmed: fee starts 2025-01-05, depends on borough |
| H9 | Dropoff is never before pickup | Count rows where dropoff is earlier than pickup, and trip duration distribution | Observed in about 100 rows per month |
| H10 | `passenger_count = 0` means the driver did not enter a value, not an invalid trip | Count zero-passenger trips; compare their fare and distance with the rest; overlap with the null rows | Supported for zero; 7 to 9 passengers look odd (follow-up H20) |
| H11 | `RatecodeID` identifies the tariff applied to the trip | Group by `RatecodeID`: trip count, mean fare, mean distance, most frequent pickup and dropoff zones | Supported: behaves like a tariff code |
| H12 | Median fare dropped after 2024-12 although median distance did not | Fare per mile by month; share of trips by rate code and by airport zones | Observed; explanation still open (follow-up H21) |
| H13 | `store_and_fwd_flag` marks records held in the vehicle before being sent | Official data dictionary; share of `Y` by vendor and month | Values listed; meaning compared in section 9 |

## 7. Provisional design decisions

These follow from the observations above and may change once the hypotheses are tested.

1. Load every file into staging unchanged; staging keeps all rows, including the invalid ones, so cleaning can be re-run without re-extracting.
2. Staging must tolerate columns that are absent in some files (`cbd_congestion_fee` in 2024-12).
3. Invalid rows are not deleted: they go to a rejected-rows table with the reason, and the number of rejected rows per rule is reported.
4. Cleaning thresholds (distance, fare, dates) are decided from the results of section 6, not from assumptions.
5. An invalid value does not necessarily invalidate the whole row: depending on the evidence, a bad value in a non-essential column (for example `passenger_count`) can be set to NULL while the trip is kept.

## 8. Results of the first SQL checks

Source: `sql/01_hypothesis_checks.sql`, output in `docs/sql_results/01_hypothesis_checks.txt`. Row counts per file match the profile (3,668,371 / 3,475,226 / 3,577,543).

### Missing values (H1)
- **Observed**: `passenger_count`, `RatecodeID`, `store_and_fwd_flag`, `congestion_surcharge` and `Airport_fee` are null on exactly the same rows (only two patterns exist: all null or none null). Null rows per file: 326,291 / 540,149 / 806,937.
- **Observed**: they do not come from a single vendor. Null share by `VendorID` (2024-12 / 2025-01 / 2025-02): vendor 1: 8.17% / 11.70% / 14.78%; vendor 2: 9.09% / 16.60% / 24.67%; vendor 6: 100%; vendor 7: 0%.
- **Observed**: the number of null rows over the three files (1,673,377) equals the number of trips with `payment_type = 0`.
- **Hypothesis (H14)**: the null rows are exactly the `payment_type = 0` rows. Test: `sql/02_followup_checks.sql`, H14a.

### Codes (H5, H11, H13)
- **Observed**: `VendorID` values: 1 (2,337,903), 2 (8,376,148), 6 (1,233), 7 (5,856).
- **Observed**: `payment_type` values: 0 (1,673,377), 1 (7,513,937), 2 (1,220,561), 3 (74,560), 4 (238,704), 5 (1).
- **Observed**: `RatecodeID`: 1 (79.2%), 2, 3, 4, 5, 6 (14 trips), 99 (123,211), NULL (1,673,377). Median fare and most frequent dropoff zone: code 2 is 70.00 and JFK Airport, code 3 is 86.00 and Newark Airport, code 4 is 91.20 and Outside of NYC, code 5 has a median distance of 0.17 miles with a median fare of 65.00.
- **Observed**: `store_and_fwd_flag` is `N` (8,994,591), `Y` (53,172) or NULL (1,673,377). Vendor 6 is always NULL, vendor 7 is always `N`.

### Distance (H2)
- **Observed**: percentile 99.99 of `trip_distance` is 54.77 to 58.42 miles per file, while the maximum is 228,782 to 328,827 miles. Trips over 100 miles: 129 / 162 / 172; over 1,000 miles: 82 / 116 / 141.
- **Observed**: zero-distance trips: 75,450 / 90,893 / 99,771 (2.06%, 2.62%, 2.79% of each file); 91%, 83% and 83% of them have a positive fare.

### File assignment (H3)
- **Observed**: more than 99.9% of the trips in each file were picked up in the month of the file. Trips that start before midnight on the last day of a month and end after it stay in the file of the pickup month (for example 611 trips picked up in December and dropped off in January are in the 2024-12 file). A few dozen trips per file were picked up outside the file month.

### Negative amounts (H4)
- **Observed**: share of negative `fare_amount` by `payment_type`: 0: 13.29%, 1: 0.001%, 2: 3.54%, 3: 33.13%, 4: 48.10%.

### Zones (H6)
- **Observed**: the lookup has 265 distinct ids (1 to 265); no trip has a missing pickup or dropoff id in the lookup. The lookup labels unknown places with two different borough values, `Unknown` and `N/A`.

### Amounts (H7, H8)
- **Observed**: `total_amount` differs from the sum of its components (NULL fees counted as 0) in 26.7% / 32.0% / 35.7% of the trips. The largest differences are mostly vendor 6 rows with `payment_type = 0`.
- **Observed**: `cbd_congestion_fee` is 0 until 2025-01-03, appears on 401 trips on 2025-01-04, and is charged on most Manhattan trips from 2025-01-05. Share of trips with a fee by pickup borough: Manhattan 73.69%, Queens 34.12%, Brooklyn 18.73%, Staten Island 13.73%, Bronx 7.68%.

### Time (H9)
- **Observed**: dropoff before pickup: 99 / 124 / 93 rows; zero duration: 1,124 / 1,927 / 5,071; duration over 24 hours: 18 / 20 / 16. Median duration: 13.78 / 11.70 / 12.20 minutes.

### Passengers (H10)
- **Observed**: `passenger_count = 0` in 76,804 rows, 76,516 of them from vendor 1. Their median distance is 1.40 miles, median fare 12.10, median duration 10.95 minutes.
- **Observed**: values 7, 8 and 9 appear in 15, 29 and 8 rows with unusual distance and fare.

### Fare drop (H12)
- **Observed**: median fare 14.2 / 12.8 / 13.5; median distance 1.70 / 1.70 / 1.74.
- **Observed**: the share of rate code 1 falls from 85.23% to 79.32% to 73.03% while NULL rises from 8.89% to 15.54% to 22.56%.

## 9. Official data dictionary

Source: TLC "Data Dictionary - Yellow Taxi Trip Records" (PDF, nyc.gov), version of 5 November 2026. Meanings below are paraphrased from it.

| Column | Dictionary says | Compared with the data |
|--------|-----------------|------------------------|
| `VendorID` | 1 Creative Mobile Technologies, 2 Curb Mobility, 6 Myle Technologies, 7 Helix | The four observed values match |
| `RatecodeID` | final rate code at trip end: 1 standard, 2 JFK, 3 Newark, 4 Nassau or Westchester, 5 negotiated, 6 group ride, 99 null or unknown | Matches the airport and out-of-city zones seen in H11; hypothesis H11 confirmed |
| `payment_type` | 0 Flex Fare, 1 credit card, 2 cash, 3 no charge, 4 dispute, 5 unknown, 6 voided | Values 0 to 5 observed, 6 absent; 3 and 4 hold the most negative fares |
| `store_and_fwd_flag` | record held in the vehicle because there was no server connection | Matches the values Y and N |
| `cbd_congestion_fee` | MTA Congestion Relief Zone fee, starting 2025-01-05 | Matches H8 |
| `Airport_fee` | applies to pickups at LaGuardia and JFK | 96% of the rows with a fee start there (H18) |
| `tip_amount` | credit-card tips only | Matches: 0.05% of the cash trips have a tip (H22) |
| `passenger_count` | number of passengers in the vehicle | Zeros come mostly from vendor 1 |
| `trip_distance` | miles reported by the taximeter | Zero and impossible values exist (H2, H30) |
| `fare_amount` | time-and-distance fare calculated by the meter | Rate code 2 has a flat fare of 70 (S4) |
| `extra` | miscellaneous extras and surcharges | Does not say that vendor 1 includes the fee columns here (H23) |
| `mta_tax` | tax triggered by the metered rate in use | Not tested |
| `tolls_amount` | all tolls paid in the trip | Not tested |
| `improvement_surcharge` | charged at the start of the trip, since 2015 | Values -1.0 to 1.0 |
| `congestion_surcharge` | New York State congestion surcharge, separate from `cbd_congestion_fee` | NULL for `payment_type` 0 |
| `total_amount` | total charged to the passenger, without cash tips | Used for revenue |
| `request_source` | origin of an e-hail request | Not in the six files used here; the loader stops if a file has it |

The dictionary does not explain why `payment_type = 0` rows have no passenger or rate code, nor why `total_amount` does not add up.

## 10. Hypotheses for the second round

Queries in `sql/02_followup_checks.sql`.

| Id | Hypothesis | Test | Status |
|----|-----------|------|--------|
| H14 | The null rows are exactly the `payment_type = 0` rows | Crosstab of `payment_type` with null `passenger_count` and `RatecodeID` | Confirmed: no exception in 10,721,140 rows (see 11) |
| H15 | The `total_amount` mismatch is concentrated in `payment_type = 0` and in vendor 6 | Mismatch share by payment type and vendor; most frequent differences | Partly rejected: vendor 1 mismatches most outside `payment_type` 0; explained in 12 |
| H16 | The share of `payment_type = 0` grows over time | Weekly share | Supported: 7% to 10% in December, 18% to 26% from mid-January, not a steady rise (see 11) |
| H17 | `cbd_congestion_fee` has a small set of values and starts on 2025-01-05 | Distinct values, trips on 2025-01-04, values above 0.75 | Confirmed with exceptions: four values; 401 trips picked up on 2025-01-04 carry the fee (see 12) |
| H18 | `Airport_fee` applies to airport pickups only | Pickup zones and values of trips with the fee | Supported: 96% of the rows start at JFK or LaGuardia (see 11) |
| H19 | Zero-distance trips are a mix of cancelled trips and short trips | Split by same pickup and dropoff zone; fare and duration | Supported: two different groups, split by same or different zone (see 11) |
| H20 | Records with 7 or more passengers are mostly errors | List the rows | Revised: all 52 rows are negotiated fares from vendor 2 (see 11) |
| H21 | The fare drop after 2024-12 comes from shorter trip durations | Median duration, speed and fare per minute; by distance bucket | Supported, not proven: duration and fare both fall within the same distance bucket (see 11) |
| H22 | Tips are recorded for credit-card payments only | Tips by `payment_type` | Mostly confirmed: 94.01% of card trips and 0.05% of cash trips have a tip (see 11) |

## 11. Results of the second round

Source: `docs/sql_results/02_followup_checks.txt`, except H31, which is in `docs/sql_results/03_amount_and_reversal_checks.txt`.

### Missing values and payment type 0 (H14, H16)
- **Observed**: all 1,673,377 rows with `payment_type = 0` have a NULL `passenger_count` and `RatecodeID`, and no other row does.
- **Observed**: the weekly share of `payment_type = 0` is between 6.94% and 10.29% in December, drops to 7.36% in the week of 2024-12-30, reaches 18.31% in the week of 2025-01-13 and peaks at 25.88% in the week of 2025-02-10. The first and last weeks are partial.
- **Consequence**: comparing months on a column that is NULL for these rows compares a different mix of trips.

### Fees (H17, H18)
- **Observed**: `cbd_congestion_fee` is 0, 0.75, -0.75, or 1.25 (11 trips, all vendor 2 with `payment_type = 0`).
- **Observed**: 705,935 trips have a non-zero `Airport_fee`: 390,841 start at JFK Airport, 288,075 at LaGuardia Airport and 25,346 in East Elmhurst. The amount is 1.75 or -1.75 except for 47 trips.
- **Hypothesis**: East Elmhurst pickups are LaGuardia trips whose location was recorded in the neighbouring zone. Not tested.

### Zero distance (H19)
- **Observed**: when pickup and dropoff zones are the same, the median duration is 0.22 to 0.23 minutes and the median fare 3.70 to 4.40.
- **Observed**: when the zones differ, the median duration is 14.70 to 17.65 minutes and the median fare 14.47 to 19.69; 134,479 of these 171,868 trips have `payment_type = 0`.
- **Hypothesis**: the first group is cancelled trips; the second is real trips whose distance was not recorded.

### Seven or more passengers (H20, H31)
- **Observed**: there are 52 such rows, all from vendor 2 with `RatecodeID = 5` (negotiated fare). 36 of them are under 1 mile, 36 last under 3 minutes and 47 have a fare between 70 and 100.

### Fare drop after December (H21)
- **Observed**: for trips of 1 to 3 miles the median duration is 12.92 / 11.23 / 11.57 minutes and the median fare 13.5 / 12.1 / 12.8 (2024-12 / 2025-01 / 2025-02). For 3 to 10 miles: 24.25 / 20.88 / 21.30 minutes and 28.2 / 24.7 / 25.4.
- **Observed**: below 1 mile the median fare stays at 7.2 while the median duration falls from 6.05 to 5.40 and 5.53 minutes.
- The data shows shorter trips in time, not why. The congestion fee started in January, but so does the quieter season; three months cannot separate the two.

### Tips (H22)
- **Observed**: a tip is recorded on 94.01% of `payment_type` 1 trips, 0.05% of type 2 and 11.97% of type 0.
- **Consequence**: tip analysis is limited to credit-card trips. A tip of 0 on a cash trip means not recorded, not that no tip was given.

## 12. Amounts, reversals and candidate rules (third round)

Queries in `sql/03_amount_and_reversal_checks.sql`, output in `docs/sql_results/03_amount_and_reversal_checks.txt`.

| Id | Hypothesis | Status |
|----|-----------|--------|
| H23 | Vendor 1 includes the congestion, airport and CBD fees in `extra` | Confirmed |
| H24 | For `payment_type = 0` the missing 2.50 is the unrecorded `congestion_surcharge` | Supported |
| H25 | Negative fare always comes with a negative total | Rejected: `payment_type = 0` behaves differently |
| H26 | A negative total is the reversal of a positive record of the same trip | Supported for 86% of the rows |
| H27 | The files contain fully duplicated rows | Rejected: none |
| H28 | Trips with a CBD fee on 2025-01-04 ended on 2025-01-05 | Supported for 397 of 401 |
| H29, H30 | An implied speed separates distance errors from long trips better than a fixed distance | Supported |

### Why `total_amount` does not add up (H23, H24)
- **Observed**: for vendor 1 (without `payment_type` 0), `total_amount` equals the sum of the components in 8.80% of the trips when the three fee columns are added, and in 100.00% when they are not. Its `extra` column already contains them.
- **Observed**: for vendor 2 the opposite holds: 99.43% of the trips match with the fees added.
- **Observed**: for `payment_type = 0`, 73.22% of the trips have exactly 2.50 not explained by the recorded columns and 13.90% have nothing unexplained. The 2.50 appears on 82.99% of the Manhattan pickups and on 16% to 25% of the pickups in the other four boroughs.
- **Consequence**: adding `extra` and the fee columns over all vendors counts the vendor 1 fees twice. `total_amount` is the column to use for revenue.
- **Open**: the remaining differences for `payment_type = 0` (5.50, 3.50, 7.50 and others) and the vendor 6 and 7 rows are not explained.

### Negative amounts (H25, H26)
- **Observed**: 188,712 rows have a negative `total_amount`, all from vendor 2. 163,108 of them (86%) have a positive record with the same vendor, times and zones, and for 160,744 the positive total is the exact opposite.
- **Observed**: the same trip key appears more than once in 163,125 groups, and all but 17 contain a negative row. No row is duplicated in full.
- **Observed**: 217,789 rows with `payment_type = 0` have a negative `fare_amount` and a positive `total_amount` (medians -4.75 and 3.48).
- **Hypothesis**: the negative fare for `payment_type = 0` is an adjustment against a price agreed in advance. Neither the data nor the dictionary confirms it.
- **Consequence**: a trip with a reversal is two rows, so counting rows counts it twice.

### CBD fee before its start date (H28)
- **Observed**: of the 401 trips picked up on 2025-01-04 with a fee, 397 ended on or after 2025-01-05. The other 4 are not explained.

### Size of the candidate rules (H29, H30)

| Condition | 2024-12 | 2025-01 | 2025-02 |
|-----------|---------|---------|---------|
| Pickup outside the month of the file | 34 | 22 | 31 |
| Dropoff before pickup | 99 | 124 | 93 |
| Zero duration | 1,124 | 1,927 | 5,071 |
| Longer than 24 hours | 18 | 20 | 16 |
| Over 100 miles | 129 | 162 | 172 |
| Zero distance | 75,450 | 90,893 | 99,771 |
| Negative total | 70,496 | 63,037 | 55,179 |
| Negative fare with a total of 0 or more | 8,524 | 81,402 | 127,864 |
| Fare above 1,000 | 6 | 3 | 6 |

- **Observed**: 365 of the 463 trips over 100 miles imply an average speed above 100 mph. Among the other 98 are long trips with a matching fare, for example 255.33 miles for 2,450.90 with `RatecodeID` 4. A fixed distance limit would reject both.
- **Observed**: fares above 1,000 include such long trips, and also three trips of 1.6 to 2.2 miles with fares of 863,372.12, 132,531.36 and 3,033.10.

## 13. The same months one year earlier (fourth round)

Sections 1 to 12 cover 2024-12 to 2025-02. To compare the months around the start of the congestion fee with the same season, 2023-12, 2024-01 and 2024-02 were added: 3,376,567, 2,964,624 and 3,007,526 trips, 20,069,857 trips over the six files. Queries in `sql/04_comparison_months.sql`, output in `docs/sql_results/04_comparison_months.txt`, profiles in `docs/profiles/`.

- **Observed**: the three files have the same 19 columns, types and names as 2024-12.
- **Observed (H32)**: `passenger_count` is NULL on exactly the `payment_type = 0` trips in all six files.
- **Observed (H33)**: vendor 1 includes the fees in `extra` in all six files (100.00% match). For vendor 2, 98.65% to 99.86% of the trips match with the fees added.
- **Observed (H34)**: all negative totals come from vendor 2, and 83.33% to 88.77% of them per file have a positive record of the same trip.
- **Observed (H35)**: a negative fare with a total of 0 or more is rare before 2025 (2,064 to 8,524 rows per file) and frequent after (81,402 and 127,864).

Rows per month (reversal rows included), with and without `payment_type = 0`:

| Month | 2023-24 | 2024-25 | Change | 2023-24 without type 0 | 2024-25 without type 0 | Change |
|-------|---------|---------|--------|------------------------|------------------------|--------|
| December | 3,376,567 | 3,668,371 | +8.6% | 3,196,564 | 3,342,080 | +4.6% |
| January | 2,964,624 | 3,475,226 | +17.2% | 2,824,462 | 2,935,077 | +3.9% |
| February | 3,007,526 | 3,577,543 | +19.0% | 2,821,916 | 2,770,606 | -1.8% |

- **Observed**: most of the growth in January and all of the growth in February is in `payment_type = 0`. December is before the fee. February 2024 has 29 days, February 2025 has 28.
- **Consequence**: a comparison of total trips has to show `payment_type = 0` separately, otherwise a change in that group reads as an effect of the fee.

## 14. What the unusual rows look like (fifth round)

All six months. Queries in `sql/05_validation_rules.sql`, output in `docs/sql_results/05_validation_rules.txt`. The rules themselves are not decided here.

- **Observed (V1)**: 163 trips were picked up outside the month of their file. 141 of them are within one day of it; 22 are further away (2002-12-31 to 2025-03-23).
- **Observed (V2)**: 7,526 trips last 23 to 24 hours, more than the 3,866 that last 3 to 23 hours. Their median distance is 1.85 miles and their median fare 14.90, close to those of normal trips (1.70 miles, 13.50).
- **Hypothesis**: in the 23 to 24 hour trips the dropoff time is wrong, not the trip.
- **Observed (V2)**: the 446 trips with a dropoff before the pickup have a median distance of 5.21 miles and a median total of 24.90; 397 of them have `payment_type = 0`. The 10,740 trips with zero duration have a median distance of 0.62 miles and a median fare of 11.16.
- **Observed (V3)**: 5,893 trips imply more than 100 mph. For the 473 over 100 miles the duration and fare look normal (medians 19.00 minutes and 19.22), so the distance is the wrong value. 4,770 others last under 1 minute, and the data does not say whether the distance or the time is wrong.
- **Observed (V4)**: 18 trips have a fare above 500 for less than 20 miles without a negotiated rate. Two of them hold 995,935.78 of `total_amount`.
- **Observed (V5)**: of the 468,043 trips with zero distance, 144,621 stay in the same zone for under 1 minute (median fare 3.00, median duration 0.18 minutes) and 278,315 change zone and last 1 minute or more (median 15.62 minutes, fare 16.30).
- **Observed (V7)**: of the 300,103 rows with a negative total, 261,003 have a positive record of the same trip and 39,100 do not. The positive records add up to 7,148,429, so keeping them as normal trips would overstate revenue by that amount.
- **Observed (V8)**: `passenger_count` is 0 on 184,813 rows and above 6 on 207; `RatecodeID` is 99 on 205,232.
- **Observed (X1, X2)**: `extra` is 0.00 on 6.93% of the vendor 1 trips and on 51.00% of the vendor 2 trips. Without the three fee columns, the vendor 1 share becomes 55.10%, and both vendors have the same six most frequent values (`sql/06_extra_by_vendor.sql`; `payment_type` 0 and negative totals left out).

## 15. Which columns go together with a different kind of trip

Queries in `sql/07_what_shapes_a_trip.sql`, output in `docs/sql_results/07_what_shapes_a_trip.txt`. S2 to S9 use the 19,097,270 trips with a positive fare, distance and duration, up to 10 hours and 100 mph.

- **Observed (S1)**: distinct values: 4 vendors, 7 rate codes, 6 payment types, 2 store-and-forward flags, 10 passenger counts, 263 pickup zones, 261 dropoff zones.
- **Observed (S2)**: share of the variation in fare that goes with each column alone: pickup zone 31.9%, pickup borough 28.1%, dropoff zone 26.2%, rate code 24.4%, dropoff borough 20.3%. Passenger count, payment type, store-and-forward flag, month, hour, weekday and vendor are each below 1%. The shares overlap (an airport zone and rate code 2 describe the same trips) and must not be added up.
- **Observed (S4)**: rate code 2 has a fare of exactly 70 on 100.0% of its trips; its median distance is 17.91 miles against 1.60 for rate code 1.
- **Observed (S5)**: payment type hardly changes distance or fare but changes the tip: 94.8% of type 1 trips have one, 0.0% of type 2.
- **Observed (S9)**: the hour changes the speed more than the distance: median 16.5 mph at 5:00 and 8.2 mph at 14:00 and 15:00.
- **Observed (S10)**: vendor 7 records the same pickup and dropoff time on all of its 5,856 trips, so it has no usable duration. Vendor 6 has a median fare of 2.90 with a median total of 34.38.
- These are associations. They do not show that a column causes the difference.

## 16. The project question: what changed after the congestion zone fee

Queries in `sql/fee_analysis.sql`, output in `docs/fee_analysis.txt`. Trips are compared with the same weeks one year earlier, in whole weeks: 3 weeks before Christmas, when neither year had the fee, and 7 weeks from early January, when only 2025 had it. Reversed and likely cancelled trips are left out.

- **Observed (A0, A2)**: on trips that start and end in the same zone, 37 zones carry the fee on 91.7% of the trips or more. They are used as the fee zones, because no column names them. 72.7% of the 15,690,312 trips compared start or end in one of them.
- **Official definition**: the [MTA](https://www.mta.info/fares-tolls/tolls/congestion-relief-zone/about) sets the zone as Manhattan south of and including 60 Street, without the FDR Drive, the West Side Highway and the Hugh L. Carey Tunnel connections. A taxi passenger pays 0.75 for each trip to, from, within or through it. This is not the older New York State [congestion surcharge](https://www.nyc.gov/site/tlc/about/congestion-surcharge.page) of 2.50 (`congestion_surcharge`), which covers Manhattan south of 96th Street and is charged in both years compared here.
- **Observed (A8)**: from 2025-01-06, the fee is on 99.6% of the trips inside the 37 zones, 98.4% of those leaving them, 95.9% of those entering them, and 9.3% of the trips that start and end outside. The last group fits the "through" in the official definition; the files hold no route, so it cannot be checked per trip.
- **Consequence**: the group of other trips is not free of the fee. That works against finding a difference between the groups.
- **Observed (A3)**: trips per day grew by 20.1% in the fee zones and 22.6% elsewhere. Without Flex Fare the growth is 0.9% and 3.2%.
- **Observed (A3)**: fee zone trips already grew more slowly than the others in December, before the fee (9.4% against 13.9%). The gap did not widen after the fee started.
- **Observed (A4, A7)**: on trips of 1 to 3 miles without Flex Fare, the median speed changed by +0.6% in the fee zones and by -2.6% elsewhere. In December both had fallen, by 5.8% and 4.6%. In each of the 7 weeks with the fee, the change in the fee zones was 2.1 to 4.3 percentage points better than elsewhere; in the 3 weeks before it the difference was 0.4, -3.3 and -0.3.
- **Observed (A5)**: the amount paid per day grew by 15.2% in the fee zones and 14.1% elsewhere, but by 1.2% and 1.1% without Flex Fare. `total_amount` includes tips, tolls and fees, so this is not driver income.
- **Hypothesis**: the fee made trips in the zone faster. The weekly result is consistent with it, but the two groups also differ in other ways, there are only 3 weeks before the fee to compare with, and the trips outside the zone may be affected by the fee too.

### What `payment_type = 0` is

The dictionary calls it "Flex Fare trip". According to the TLC [rule package](https://rules.cityofnewyork.us/rule/flex-fare-rule-package/), it is a binding price agreed in a licensed e-hail app before the ride instead of the metered fare. It ran as a pilot first and became permanent in September 2024.

- **Observed (A3)**: Flex Fare trips per day grew from 3,818 to 17,446 in the fee zones and from 1,280 to 6,410 elsewhere. It grew in both groups, and it was already growing in December (74.2% and 61.0%).
- **Observed (A6)**: in the fee period of 2025 a Flex Fare trip has a median of 2.27 miles, 14.05 minutes and 19.22 paid, against 1.61 miles, 11.38 minutes and 20.50 for the other trips.
- **Hypothesis**: the five empty columns come from the way app trips are recorded. No source was found that explains them.
- The data does not show whether Flex Fare brought new passengers or moved existing ones from the meter to the app.

## 17. Hourly weather of the two winters

Weather can change the speed of a trip, so the two winters are compared before the result of section 16 is used. Source: [Open-Meteo](https://open-meteo.com/en/docs/historical-weather-api) historical weather API, one point in Manhattan for the whole city. Queries in `sql/08_weather.sql`, output in `docs/sql_results/08_weather.txt`, profiles in `docs/profiles/open_meteo_*.csv`.

- **Official definition**: temperature, snow depth and wind are values at the timestamp. Precipitation, rain and snowfall are sums of the hour before it, so the rain of 08:00 to 09:00 is stored at 09:00. Daylight saving time is ignored inside one answer, so the files are kept in GMT.
- **Observed (W1)**: 2,256 and 2,232 hours, without a missing hour, a duplicate hour or an empty value.
- **Observed (W2)**: precipitation equals rain plus snowfall in cm divided by 0.7, up to 0.1 mm. It already includes the snow, so the two must not be added up.
- **Observed (W4)**: 81.7% and 84.7% of the hours are dry. Another 5.8% in each winter have only 0.1 to 0.2 mm.
- **Observed (W5)**: the change in rain goes in opposite directions in the two periods compared in section 16. In the 3 weeks before the fee, the share of wet hours rises from 13.7% to 20.4%. In the 7 weeks with the fee it falls from 19.8% to 14.2%.
- **Hypothesis (H36)**: part of the better speed in the fee zones comes from the weather. That needs rain to slow the fee zones more than the other zones, because both groups get the same weather. Test: the comparison of section 16 on dry hours only.

### Which weather model

The data is calculated by a weather model, not measured in the street. `src/check_weather_model.py` compares two models with the daily rain of the Central Park station (NOAA USW00094728), output in `docs/weather_model_check.txt`.

- **Observed**: `era5_seamless` has 7.2% more precipitation than the station in the first winter and 12.0% more in the second. `ecmwf_ifs` has 26.4% more in the first and 2.2% less in the second.
- **Decision**: `era5_seamless`, because the winters are compared with each other and its error is similar in both.
- **Limit**: rain in one part of the city only is not visible, because there is one point for all zones.

## 18. Does the weather explain the speed in the fee zones?

Queries in `sql/weather_analysis.sql`, output in `docs/weather_analysis.txt`. Trips of 1 to 3 miles, joined to the weather of the pickup hour. A dry hour has no rain and no snow at all. "Difference" is the change in the fee zones minus the change elsewhere, in percentage points, without Flex Fare.

- **Observed (B1)**: every trip has a weather hour. In the weeks with the fee, 83.3% and 84.0% of the trips are in dry hours. In the weeks before it, 88.4% and 80.4%.
- **Observed (B2)**: the rows for all hours repeat the medians of A4. On dry hours the difference with the fee is 4.4 instead of 3.2, and before the fee -1.6 instead of -1.1.
- **Observed (B3)**: dry hours do not fall at the same time of the day in both winters. At the same time of the day, the difference with the fee is 3.1 on all hours and 3.5 on dry hours. Before the fee it is -1.4 and -0.7. The step between the two periods is therefore about the same: 4.5 and 4.2 points.
- **H36 not supported**: without the wet hours the difference stays. Rain and snow during the trip do not explain it.
- **Observed (B4)**: wet hours are between 5.4% faster and 2.9% slower than dry hours at the same time of the day, without a stable gap between the two groups. There are few wet hours, and they fall on particular days, so this is not a measurement of what rain does to speed.
- **Limits**: a dry hour can have a wet or snowy street from the hours before. The weather is one point for the whole city. Accidents and road works are not in the data.
