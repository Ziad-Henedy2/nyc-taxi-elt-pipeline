# NYC Taxi ELT Pipeline

An ELT pipeline over New York City yellow taxi trip records. Raw monthly files are extracted and loaded unchanged into PostgreSQL staging tables, then validated and transformed inside the database into a star schema for analysis.

> **Status:** work in progress. Extraction, profiling, the SQL checks and the load into PostgreSQL staging are done; transformation and analytics are planned (see [Roadmap](#roadmap)).

The question behind the choice of months: what changed in yellow taxi trips after the Manhattan congestion fee started on 2025-01-05? Each month is compared with the same month one year earlier, so the season is not mistaken for the fee.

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
| Open-Meteo API (planned) | Hourly weather to enrich trips | JSON |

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

Planned: invalid rows go to a rejected-rows table with the reason instead of being deleted; the rest goes to a star schema, `fact_trips` (one row per trip) with zone, date/time, payment type, rate code and weather dimensions; the analytical queries run on that schema.

DuckDB is used for steps 2 to 5 because it queries Parquet files directly, so the content was known before any table was designed.

## What the data showed

The raw files are profiled first (`src/profile_raw.py`, no column names in the code), then each hypothesis is tested with SQL and compared with the official TLC data dictionary. The full record is in [docs/data_findings.md](docs/data_findings.md). The findings that affect the design:

- **Fees are stored differently per vendor.** Vendor 1 already includes the congestion, airport and CBD fees in `extra`; vendor 2 does not. Summing the amount columns over all vendors counts the vendor 1 fees twice.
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

## Repository layout

```
download_data.py       downloads the trip files into data/raw
requirements.txt       Python dependencies
src/profile_raw.py     data profiling for any Parquet/CSV folder
src/run_sql.py         runs a file of SQL checks on the raw files with DuckDB
sql/0*.sql             the checks, one file per round
src/load_staging.py    loads the raw files into PostgreSQL staging
src/check_staging.py   compares staging with the raw files
src/db.py              database connection from .env
sql/create_staging.sql staging tables and load log
docs/data_findings.md  findings, hypotheses and their results
docs/sql_results/      output of the checks
docs/profile_output.txt, docs/profiles/   profiling output
```

## Getting started

```bash
pip install -r requirements.txt
python download_data.py          # downloads the trip files into data/raw
python src/profile_raw.py        # profiles every file in data/raw
python src/run_sql.py sql/01_hypothesis_checks.sql              # same for the 02 to 05 files
```

The next steps need a running PostgreSQL (tested with version 17) and an empty database:

```bash
createdb -U postgres nyc_taxi
cp .env.example .env             # then set PGPASSWORD in .env
python src/load_staging.py       # loads every file that is not loaded yet
python src/check_staging.py      # compares the tables with the files
```

## Roadmap

- [x] Extract: download script for the trip files
- [x] Profile the raw data and document findings and hypotheses
- [x] Verify the hypotheses with SQL and compare them with the official data dictionary
- [x] Load raw files into PostgreSQL staging tables, with a load log
- [ ] Validation rules with a rejected-rows table
- [ ] Star schema
- [ ] Weather enrichment from the Open-Meteo API
- [ ] Analytical queries and tests

## Tech

Python, DuckDB, pandas, PyArrow, PostgreSQL, SQL.
