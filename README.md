# NYC Taxi ELT Pipeline

An ELT pipeline over New York City yellow taxi trip records. Raw monthly files are extracted and loaded unchanged into PostgreSQL staging tables, then validated and transformed inside the database into a star schema for analysis.

> **Status:** work in progress. Extraction, profiling and the SQL checks on the raw data are done; loading, transformation and analytics are planned (see [Roadmap](#roadmap)).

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

## Planned pipeline

```
sources -> extract -> staging (raw, in PostgreSQL) -> validate and clean -> star schema -> SQL analytics
                                  |                            |
                              load log                   rejected rows
```

| Stage | Purpose |
|-------|---------|
| Extract | Download or read source files without modifying them |
| Staging | Raw copy of every file in PostgreSQL, bulk-loaded with `COPY` |
| Validate and clean | Rule-based checks; invalid rows are moved to a rejected-rows table together with the reason instead of being deleted |
| Star schema | `fact_trips` (one row per trip) with zone, date/time, payment type, rate code and weather dimensions |
| Load log | Records which files were loaded, so re-running never duplicates data and new months load incrementally |
| Analytics | SQL queries on the star schema |

## What the data showed

The raw files are profiled first (`src/profile_raw.py`, no column names in the code), then each hypothesis is tested with SQL and compared with the official TLC data dictionary. The full record is in [docs/data_findings.md](docs/data_findings.md). The findings that affect the design:

- **Fees are stored differently per vendor.** Vendor 1 already includes the congestion, airport and CBD fees in `extra`; vendor 2 does not. Summing the amount columns over all vendors counts the vendor 1 fees twice.
- **Reversed trips are two rows.** In the three months from 2024-12, 188,712 rows have a negative total, all from vendor 2, and 86% of them have a positive record of the same trip.
- **Missing values are not random.** Passenger count, rate code and three other columns are NULL on the trips with `payment_type = 0`. Their share grows from 5.33% in 2023-12 to 22.56% in 2025-02, so totals per month mix two different groups.
- **A distance limit alone would reject real trips.** In the same months, 365 of the 463 trips over 100 miles imply a speed above 100 mph; others are long trips with a matching fare.
- **The schema changes.** The 2025 files add `cbd_congestion_fee`, which the earlier files do not have.

## Repository layout

```
download_data.py       downloads the trip files into data/raw
requirements.txt       Python dependencies
src/profile_raw.py     data profiling for any Parquet/CSV folder
src/run_sql.py         runs a file of SQL checks on the raw files with DuckDB
sql/                   the checks, one file per round
docs/data_findings.md  findings, hypotheses and their results
docs/sql_results/      output of the checks
docs/profile_output.txt, docs/profiles/   profiling output
```

## Getting started

```bash
pip install -r requirements.txt
python download_data.py          # downloads the trip files into data/raw
python src/profile_raw.py        # profiles every file in data/raw
python src/run_sql.py sql/01_hypothesis_checks.sql              # same for the 02 to 04 files
```

## Roadmap

- [x] Extract: download script for the trip files
- [x] Profile the raw data and document findings and hypotheses
- [x] Verify the hypotheses with SQL and compare them with the official data dictionary
- [ ] Load raw files into PostgreSQL staging tables
- [ ] Validation rules with a rejected-rows table
- [ ] Star schema and incremental loading with a load log
- [ ] Weather enrichment from the Open-Meteo API
- [ ] Analytical queries and tests

## Tech

Python, DuckDB, pandas, PyArrow, PostgreSQL, SQL.
