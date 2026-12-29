# NYC Taxi ELT Pipeline

An ELT pipeline over New York City yellow taxi trip records. Raw monthly files are extracted and loaded unchanged into PostgreSQL staging tables, then validated and transformed inside the database into a star schema for analysis.

> **Status:** work in progress. Extraction, profiling, loading into PostgreSQL, cleaning, the star schema, hourly weather, the analysis of the project question and the tests are done; a final review of the documentation is left.

The question behind the choice of months: what changed in yellow taxi trips after the Manhattan congestion fee started on 2025-01-05? Each month is compared with the same month one year earlier, so the season is not mistaken for the fee. The fee is 0.75 per taxi trip to, from, within or through Manhattan from 60th Street down ([MTA](https://www.mta.info/fares-tolls/tolls/congestion-relief-zone/about)).

## Result

Change against the same weeks one year earlier, for trips that start or end in the fee zone and for all other trips:

| | Fee zone, before the fee | Fee zone, with the fee | Other trips, before the fee | Other trips, with the fee |
|---|---|---|---|---|
| Trips per day | +9.4% | +20.1% | +13.9% | +22.6% |
| Trips per day, without Flex Fare | +5.2% | +0.9% | +10.8% | +3.2% |
| Paid per day, without Flex Fare | +7.4% | +1.2% | +13.5% | +1.1% |
| Median speed, 1 to 3 miles, without Flex Fare | -5.8% | +0.6% | -4.6% | -2.6% |

"Before the fee" is 3 weeks in December, "with the fee" is 7 weeks in January and February.

- **Speed is where the fee zone differs.** In each of the 7 weeks its change in speed was 2.1 to 4.3 percentage points better than for the other trips. In the 3 weeks before the fee it was not (0.4, -3.3 and -0.3).
- **The number of trips did not fall behind.** Fee zone trips grew more slowly than the others before the fee as well.
- **Most of the growth is Flex Fare**, trips with a price agreed in an app before the ride. They grew in both groups, so counting them without a separate line would look like an effect of the fee.
- **Rain and snow do not explain it.** The speed difference between the two groups with the fee is 3.1 points on all hours and 3.5 on hours without rain or snow, compared at the same time of the day ([docs/weather_analysis.txt](docs/weather_analysis.txt)).

This is a comparison, not proof that the fee caused the difference: there are only three weeks before the fee, and 9.3% of the other trips pay it too, probably because they pass through the zone. Queries in `sql/fee_analysis.sql`, full output in [docs/fee_analysis.txt](docs/fee_analysis.txt), discussion in the findings, section 16.

## Why ELT

Raw data is loaded first and transformed afterwards, inside the database:

- the untouched source data stays available, so cleaning rules can be changed and re-run without downloading or re-reading the files;
- transformations are set-based SQL inside the database, so rows do not travel back and forth to Python;
- every rule is applied in one place and can be traced back to evidence found while profiling the data.

## Data

| Source | Content | Format |
|--------|---------|--------|
| NYC TLC Yellow Taxi Trip Records | Trips for 2023-12 to 2024-02 and 2024-12 to 2025-02 (20,069,857 trips) | Parquet, one file per month |
| NYC TLC Taxi Zone Lookup | 265 zones with borough and service zone | CSV |
| [Open-Meteo](https://open-meteo.com/) historical weather API (CC BY 4.0) | Hourly weather for one point in Manhattan, both winters (4,488 hours) | JSON, one file per winter |

The raw files are not stored in the repository (`data/raw/` is git-ignored); `download_data.py` fetches them.

## Pipeline

```
sources -> extract -> profile and check -> staging (raw, in PostgreSQL) -> validate and clean -> star schema -> SQL analytics
                        (DuckDB)                    |                            |
                                                load log                   rejected rows
```

The steps in the order they were done:

| # | Step | Command | What it produces |
|---|------|---------|------------------|
| 1 | Download the monthly files, unmodified | `python download_data.py` | 6 Parquet files and the zone lookup in `data/raw/` |
| 2 | Look at the content of every file with DuckDB: rows, columns, types, missing values, ranges, schema changes | `python src/profile_raw.py` | [docs/profiles/](docs/profiles/) |
| 3 | Write down what was observed and what is only a hypothesis | | [docs/data_findings.md](docs/data_findings.md), sections 1 to 6 |
| 4 | Test each hypothesis with SQL on the files, then compare with the TLC data dictionary | `python src/run_sql.py sql/01_hypothesis_checks.sql` (then 02 and 03) | [docs/sql_results/](docs/sql_results/), findings 8 to 12 |
| 5 | Add the same months one year earlier and check that the findings hold | `python src/run_sql.py sql/04_comparison_months.sql` | findings, section 13 |
| 6 | Load the files unchanged into PostgreSQL | `python src/load_staging.py` | `staging.yellow_trips`, 20,069,857 rows |
| 7 | Compare the loaded tables with the files | `python src/check_staging.py` | [docs/staging_check.txt](docs/staging_check.txt), no differences |
| 8 | Measure the candidate cleaning rules, then split the rows into kept and rejected | `python src/clean_trips.py` | `clean.trips`, 19,769,715 rows, and `clean.rejected_trips`, 300,142 rows |
| 9 | Check that no row and no amount got lost | `python src/check_clean.py` | [docs/cleaning_report.txt](docs/cleaning_report.txt), all checks passed |
| 10 | Build the star schema | `python src/build_mart.py` | `mart.fact_trips`, 19,769,715 rows, and five dimensions |
| 11 | Check it against the clean trips | `python src/check_mart.py` | [docs/star_schema_check.txt](docs/star_schema_check.txt), all checks passed |
| 12 | Compare trips in the fee zone with the others, before and after the fee | `python src/run_analysis.py` | [docs/fee_analysis.txt](docs/fee_analysis.txt) |
| 13 | Profile the hourly weather and compare the two winters | `python src/profile_raw.py data/raw/weather`, `python src/run_sql.py sql/08_weather.sql` | findings, section 17 |
| 14 | Compare two weather models with the Central Park station | `python src/check_weather_model.py` | [docs/weather_model_check.txt](docs/weather_model_check.txt) |
| 15 | Load the weather and add it to the star schema, then run step 11 again | `python src/load_weather.py` | `mart.dim_weather_hour`, 4,486 hours |
| 16 | Repeat the speed comparison on hours without rain or snow | `python src/run_analysis.py sql/weather_analysis.sql` | [docs/weather_analysis.txt](docs/weather_analysis.txt) |

### Tests

`python -m pytest` runs the real load, cleaning, star schema and weather steps on a few hand-made trips, in a database of its own (`nyc_taxi_test`, created and dropped by the tests). The database with the real trips is not touched.

- `tests/test_cleaning.py`: every cleaning rule on both sides of its limit, for example 600 and 601 minutes.
- `tests/test_star_schema.py`: one fact row per trip, the meaning of `extra` per vendor, and rain on the hour in which it fell.
- `tests/test_loading.py`: a second run changes nothing, and a load that fails keeps the old rows.

The tests show that a rule does what it says. The `check_*.py` scripts show that the real data adds up after the rules ran.

DuckDB is used for steps 2 to 5 because it queries Parquet files directly, so the content was known before any table was designed.

## What the data showed

The raw files are profiled first (`src/profile_raw.py`, no column names in the code), then each hypothesis is tested with SQL and compared with the official TLC data dictionary. The full record is in [docs/data_findings.md](docs/data_findings.md). The findings that affect the design:

- **Fees are stored differently per vendor.** Vendor 1 already includes the congestion, airport and CBD fees in `extra`; vendor 2 does not. Summing the amount columns over all vendors counts the vendor 1 fees twice. A worked example is in [docs/problems_solved.md](docs/problems_solved.md).
- **Reversed trips are two rows.** In the three months from 2024-12, 188,712 rows have a negative total, all from vendor 2, and 86% of them have a positive record of the same trip.
- **Missing values are not random.** Passenger count, rate code and three other columns are NULL on the trips with `payment_type = 0`. Their share grows from 5.33% in 2023-12 to 22.56% in 2025-02, so totals per month mix two different groups.
- **A distance limit alone would reject real trips.** In the same months, 365 of the 463 trips over 100 miles imply a speed above 100 mph; others are long trips with a matching fare.
- **The schema changes.** The 2025 files add `cbd_congestion_fee`, which the earlier files do not have.

## Loading into staging

`src/load_staging.py` copies each file unchanged into `staging.yellow_trips`, a table with one partition per monthly file.

- **One transaction per file.** The data and its row in `staging.load_log` are committed together, so a file is either complete or not there. The number of rows is compared with the file before the commit.
- **Running it twice loads nothing twice.** A file that is in the log is skipped. `--reload 2025-01` replaces one month by truncating only its partition.
- **New columns stop the load.** A column that staging does not know raises an error instead of being dropped silently.
- **The content is checked, not only the count.** `src/check_staging.py` compares every column of every month with the source file (non-null count, sum, minimum, maximum); the result is in [docs/staging_check.txt](docs/staging_check.txt).

## Cleaning

A trip is rejected only if it cannot be placed in time or its amount cannot be used. If a single value is impossible, that value becomes NULL and the trip stays. Rejected rows keep their original values and a reason; nothing is deleted, and staging is not changed.

| Rejected because | Rows |
|------------------|------|
| Negative total that reverses another row of the same trip | 261,002 |
| Negative total without an original | 39,100 |
| Picked up more than one day outside the month of the file | 22 |
| Fare above 500 for less than 20 miles without a negotiated rate | 18 |

| Kept, but changed or marked | Rows |
|-----------------------------|------|
| Charged and then reversed: `is_reversed`, to be left out of revenue (7,147,732.60 in total) | 261,001 |
| No distance, same zone, under one minute: `is_likely_cancelled` | 123,744 |
| Distance set to NULL: not recorded, or above 100 mph | 325,883 |
| Duration set to NULL: zero, negative, above 10 hours, or above 100 mph for 100 miles or less | 25,899 |
| Passenger count set to NULL: 0 or above 6 | 184,975 |

The rules are in `sql/clean_month.sql`; the evidence for each one is in the findings, sections 12 and 14. Known limits: a real trip longer than 10 hours loses its duration, and a reversal is treated as complete even when its amount differs from the original.

## Star schema

```
                 dim_date
                    |
 dim_vendor --- fact_trips --- dim_zone (pickup and dropoff)
                 |      |
      dim_rate_code   dim_payment_type

 dim_weather_hour: joined on pickup_date and pickup_hour
```

One row of `mart.fact_trips` is one trip.

- **`extra` means the same for every vendor.** The three fee columns are taken out of it for vendor 1, except for `payment_type` 0, where they were never in it. The components then add up to `total_amount` on all vendor 1 trips outside `payment_type` 0.
- **A missing rate code is a row of its own.** `rate_code_id` -1 is "Not recorded", so an inner join does not lose the trips with `payment_type` 0.
- **`dim_date` has one row per day**, with the season (2023-24 or 2024-25) and whether the congestion zone fee was active. The pickup hour is a column of the fact table.
- **`dim_weather_hour` has one row per hour**, for one point in Manhattan. The fact table already holds the date and the hour, so it did not have to be rebuilt. The source stores the rain of an hour at its end; here it is on the hour in which it fell.
- **Months are swapped in.** A month is built as a separate table, gets its primary and foreign keys, and then replaces the old partition in the same transaction.

`store_and_fwd_flag` and the exact timestamps stay in `clean.trips`; `(file_month, source_row)` leads back to them.

## Repository layout

```
download_data.py       downloads the trip files and the weather into data/raw
requirements.txt       Python dependencies
src/profile_raw.py     data profiling for a folder of Parquet, CSV or Open-Meteo JSON files
src/run_sql.py         runs a file of SQL checks on the raw files with DuckDB
sql/0*.sql             the checks, one file per round
src/load_staging.py    loads the raw files into PostgreSQL staging
src/check_staging.py   compares staging with the raw files
src/clean_trips.py     splits staging into kept and rejected trips
src/check_clean.py     checks the clean tables and reports what each rule did
src/build_mart.py      builds the star schema
src/check_mart.py      checks the star schema against the clean trips
src/run_analysis.py    runs an analysis on the star schema (default: the project question)
src/load_weather.py    loads the hourly weather and builds its dimension
src/check_weather_model.py   compares two weather models with a weather station
src/db.py              database connection from .env
tests/                 tests and their hand-made trips
sql/create_staging.sql staging tables and load log
sql/create_clean.sql, sql/build_reversal_pairs.sql, sql/clean_month.sql   clean tables and cleaning rules
sql/create_mart.sql, sql/fact_month.sql   star schema
sql/create_weather.sql, sql/fill_dim_weather_hour.sql   weather tables
sql/fee_analysis.sql, sql/weather_analysis.sql   queries behind the result
docs/data_findings.md  findings, hypotheses and their results
docs/problems_solved.md   problems met, how they were found and solved
docs/sql_results/      output of the checks
docs/profile_output.txt, docs/profiles/   profiling output
```

## Getting started

```bash
pip install -r requirements.txt
python download_data.py          # downloads the trip files and the weather into data/raw
python src/profile_raw.py        # profiles every file in data/raw
python src/run_sql.py sql/01_hypothesis_checks.sql              # same for the 02 to 08 files
```

The next steps need a running PostgreSQL (tested with version 17) and an empty database:

```bash
createdb -U postgres nyc_taxi
cp .env.example .env             # then set PGPASSWORD in .env
python src/load_staging.py       # loads every file that is not loaded yet
python src/check_staging.py      # compares the tables with the files
python src/clean_trips.py        # applies the cleaning rules
python src/check_clean.py        # checks the result
python src/build_mart.py         # builds the star schema
python src/load_weather.py       # adds the hourly weather
python src/check_mart.py         # checks it
python src/run_analysis.py       # answers the project question
python src/run_analysis.py sql/weather_analysis.sql   # repeats it on dry hours
python -m pytest                 # tests the rules in a separate database
```

## Roadmap

- [x] Extract: download script for the trip files
- [x] Profile the raw data and document findings and hypotheses
- [x] Verify the hypotheses with SQL and compare them with the official data dictionary
- [x] Load raw files into PostgreSQL staging tables, with a load log
- [x] Validation rules with a rejected-rows table
- [x] Star schema
- [x] Analytical queries for the project question
- [x] Weather enrichment from the Open-Meteo API
- [x] Tests

## Tech

Python, DuckDB, pandas, PyArrow, PostgreSQL, SQL.
