# NYC Taxi ELT Pipeline

An ELT pipeline over New York City yellow taxi trip records. Raw monthly files are extracted and loaded unchanged into PostgreSQL staging tables, then validated and transformed inside the database into a star schema for analysis.

> **Status:** work in progress. Extraction and data profiling are done; loading, transformation and analytics are planned (see [Roadmap](#roadmap)).

## Why ELT

Raw data is loaded first and transformed afterwards, inside the database:

- the untouched source data stays available, so cleaning rules can be changed and re-run without downloading or re-reading the files;
- set-based SQL handles tens of millions of rows better than row-by-row processing in Python;
- every rule is applied in one place and can be traced back to evidence found while profiling the data.

## Data

| Source | Content | Format |
|--------|---------|--------|
| NYC TLC Yellow Taxi Trip Records | Trips for 2024-12, 2025-01 and 2025-02 (about 10.7 million trips) | Parquet, one file per month |
| NYC TLC Taxi Zone Lookup | 265 zones with borough and service zone | CSV |
| Open-Meteo API (planned) | Hourly weather to enrich trips | JSON |

The raw files are not stored in the repository (`data/raw/` is git-ignored); `download_data.py` fetches them.

## Pipeline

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

## Data profiling

The raw files are profiled before any cleaning rule is written (`src/profile_raw.py`). The script makes no assumption about column names, so it works on any Parquet or CSV file. Findings, and the hypotheses still to be verified, are documented in [docs/data_findings.md](docs/data_findings.md). Highlights so far:

- the 2025 files add a column, `cbd_congestion_fee`, that does not exist in the 2024-12 file (schema drift);
- five columns have exactly the same share of missing values per file (8.89%, 15.54% and 22.56% for 2024-12, 2025-01 and 2025-02);
- timestamps fall far outside the file's month (pickups as early as 2008 in the 2024-12 file);
- distances and fares contain impossible values (hundreds of thousands of miles, fares above 800,000), and every amount column contains negative values.

## Repository layout

```
download_data.py       downloads the sample files into data/raw
requirements.txt       Python dependencies
src/profile_raw.py     data profiling for any Parquet/CSV folder
docs/data_findings.md  profiling findings and open hypotheses
docs/profile_output.txt, docs/profiles/   profiling output
```

## Getting started

```bash
pip install -r requirements.txt
python download_data.py          # downloads the sample files into data/raw
python src/profile_raw.py        # profiles every file in data/raw
```

## Roadmap

- [x] Extract: download script for the sample files
- [x] Profile the raw data and document findings and hypotheses
- [ ] Verify the hypotheses with SQL and compare them with the official data dictionary
- [ ] Load raw files into PostgreSQL staging tables
- [ ] Validation rules with a rejected-rows table
- [ ] Star schema and incremental loading with a load log
- [ ] Weather enrichment from the Open-Meteo API
- [ ] Analytical queries and tests

## Tech

Python, DuckDB, pandas, PyArrow, PostgreSQL, SQL.
