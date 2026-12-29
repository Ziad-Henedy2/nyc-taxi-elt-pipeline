# NYC Taxi ELT Pipeline

[![tests](https://github.com/Ziad-Henedy2/nyc-taxi-elt-pipeline/actions/workflows/tests.yml/badge.svg)](https://github.com/Ziad-Henedy2/nyc-taxi-elt-pipeline/actions/workflows/tests.yml)

20,069,857 New York yellow taxi trips are loaded unchanged into PostgreSQL, cleaned with SQL and turned into a star schema. Rows that are not usable are kept in a separate table with a reason. The result answers one question: what changed in yellow taxi trips after the Manhattan congestion fee started on 2025-01-05?

The fee is 0.75 per taxi trip to, from, within or through Manhattan from 60th Street down ([MTA](https://www.mta.info/fares-tolls/tolls/congestion-relief-zone/about)). December to February with the fee is compared with the same months one year earlier, so the season is not mistaken for the fee.

| | |
|---|---|
| **Answer** | Taxi speed held up better in the fee zone than in the rest of the city, also on hours without rain or snow |
| **Data** | 6 monthly files with 20,069,857 trips, 265 taxi zones, hourly weather |
| **Model** | Star schema: one fact table with 19,769,715 trips and six dimensions |
| **Quality** | 300,142 rows rejected with a reason, no row or amount lost, 52 automated tests |
| **Tools** | Python, SQL, PostgreSQL, DuckDB, pytest |

[Result](#result) · [Data](#data) · [Pipeline](#pipeline) · [Decisions](#decisions) · [Findings](#what-the-data-showed) · [Cleaning](#cleaning) · [Star schema](#star-schema) · [Run it](#run-it) · [Limitations](#limitations) · [License](#license)

## Result

![Weekly change in median speed for the fee zone and for the other trips. After the fee starts, the fee zone is above the other trips in all seven weeks.](docs/speed_change.svg)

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

## Data

| Source | Content | Format |
|--------|---------|--------|
| [NYC TLC](https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page) yellow taxi trip records | 2023-12 to 2024-02 and 2024-12 to 2025-02, 20,069,857 trips, 338 MB | Parquet, one file per month |
| NYC TLC taxi zone lookup | 265 zones with borough and service zone | CSV |
| [Open-Meteo](https://open-meteo.com/) historical weather API (CC BY 4.0) | Hourly weather for one point in Manhattan, both winters, 4,488 hours | JSON, one file per winter |

The raw files are not in the repository; `download_data.py` fetches them.

## Pipeline

```mermaid
flowchart LR
    source["TLC trip files<br/>taxi zones<br/>Open-Meteo weather"] --> raw["data/raw<br/>files as published"]
    raw --> explore["DuckDB<br/>profile and test hypotheses"]
    raw --> staging["staging<br/>unchanged copy<br/>+ load log"]
    explore -. "cleaning rules" .-> clean
    subgraph PostgreSQL
        staging --> clean["clean.trips<br/>19,769,715 rows"]
        staging --> rejected["clean.rejected_trips<br/>300,142 rows with a reason"]
        clean --> mart["mart<br/>star schema"]
    end
    mart --> analysis["analysis<br/>fee zone against other trips"]
```

| Step | Command | Result |
|------|---------|--------|
| Download | `python download_data.py` | trip files, zones and weather in `data/raw/` |
| Profile every column | `python src/profile_raw.py` and `python src/profile_raw.py data/raw/weather` | [docs/profiles/](docs/profiles/) |
| Test the hypotheses on the files | `python src/run_sql.py sql/01_hypothesis_checks.sql`, same for 02 to 08 | [docs/sql_results/](docs/sql_results/), [docs/data_findings.md](docs/data_findings.md) |
| Load into staging | `python src/load_staging.py` | `staging.yellow_trips`, 20,069,857 rows |
| Compare staging with the files | `python src/check_staging.py` | [no differences](docs/staging_check.txt) |
| Clean | `python src/clean_trips.py` | `clean.trips`, 19,769,715 rows, and `clean.rejected_trips`, 300,142 rows |
| Check that no row and no amount got lost | `python src/check_clean.py` | [all checks passed](docs/cleaning_report.txt) |
| Build the star schema | `python src/build_mart.py` | `mart.fact_trips`, 19,769,715 rows |
| Add the weather | `python src/load_weather.py` | `mart.dim_weather_hour`, 4,486 hours |
| Check the star schema | `python src/check_mart.py` | [all checks passed](docs/star_schema_check.txt) |
| Compare the speed, trips and payments | `python src/run_analysis.py` | [docs/fee_analysis.txt](docs/fee_analysis.txt) |
| Draw the weekly speed | `python src/draw_result.py` | [docs/speed_change.svg](docs/speed_change.svg) |
| Repeat the speed comparison on dry hours | `python src/run_analysis.py sql/weather_analysis.sql` | [docs/weather_analysis.txt](docs/weather_analysis.txt) |

Every step can be run again: a loaded file is skipped, and the later steps replace their own tables.

## Decisions

- **Load first, clean inside the database (ELT).** With an unchanged copy in staging, a cleaning rule can be changed and run again without a new download or load.
- **DuckDB for exploration, PostgreSQL for the pipeline.** DuckDB queries the Parquet files directly, so the content was known before any table was designed. PostgreSQL holds the pipeline tables, with keys, partitions and a load log.
- **One partition and one transaction per month.** The data and its row in `staging.load_log` are committed together, so a month is complete or not there. `python src/load_staging.py --reload 2025-01` replaces one month. A column that staging does not know stops the load.
- **A comparison group instead of only before and after.** Weather, season or prices change the whole city. The other trips show that change, and the difference between the two groups is what is left.
- **The weather model was chosen against a station.** The two winters are compared with each other, so the model needs a similar error in both ([docs/weather_model_check.txt](docs/weather_model_check.txt)).

## What the data showed

The raw files are profiled first (`src/profile_raw.py`, no column names in the code), then each hypothesis is tested with SQL and compared with the official TLC data dictionary. The full record is in [docs/data_findings.md](docs/data_findings.md). The findings that affect the design:

- **Fees are stored differently per vendor.** Vendor 1 already includes the congestion, airport and CBD fees in `extra`; vendor 2 does not. Summing the amount columns over all vendors counts the vendor 1 fees twice. A worked example is in [docs/problems_solved.md](docs/problems_solved.md).
- **Reversed trips are two rows.** In the three months from 2024-12, 188,712 rows have a negative total, all from vendor 2, and 86% of them have a positive record of the same trip.
- **Missing values are not random.** Passenger count, rate code and three other columns are NULL on the trips with `payment_type = 0`. Their share grows from 5.33% in 2023-12 to 22.56% in 2025-02, so totals per month mix two different groups.
- **A distance limit alone would reject real trips.** In the same months, 365 of the 463 trips over 100 miles imply a speed above 100 mph; others are long trips with a matching fare.
- **The schema changes.** The 2025 files add `cbd_congestion_fee`, which the earlier files do not have.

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

```mermaid
erDiagram
    dim_date ||--o{ fact_trips : "pickup_date"
    dim_weather_hour ||--o{ fact_trips : "pickup_date, pickup_hour"
    dim_zone ||--o{ fact_trips : "pickup and dropoff zone"
    dim_vendor ||--o{ fact_trips : "vendor_id"
    dim_rate_code ||--o{ fact_trips : "rate_code_id"
    dim_payment_type ||--o{ fact_trips : "payment_type_id"
    fact_trips {
        text file_month PK
        bigint source_row PK
        date pickup_date FK
        smallint pickup_hour
        numeric trip_distance
        numeric duration_minutes
        numeric total_amount
        boolean is_reversed
    }
    dim_weather_hour {
        date weather_date PK
        smallint weather_hour PK
        numeric precipitation_mm
        boolean is_dry
    }
    dim_date {
        date date_id PK
        text season
        boolean cbd_fee_active
    }
    dim_zone {
        smallint zone_id PK
        text borough
        text zone_name
    }
```

The diagram shows the main columns; all of them are in `sql/create_mart.sql` and `sql/create_weather.sql`.

One row of `mart.fact_trips` is one trip.

- **`extra` means the same for every vendor.** The three fee columns are taken out of it for vendor 1, except for `payment_type` 0, where they were never in it. The components then add up to `total_amount` on all vendor 1 trips outside `payment_type` 0.
- **A missing rate code is a row of its own.** `rate_code_id` -1 is "Not recorded", so an inner join does not lose the trips with `payment_type` 0.
- **`dim_date` has one row per day**, with the season (2023-24 or 2024-25) and whether the congestion zone fee was active. The pickup hour is a column of the fact table.
- **`dim_weather_hour` has one row per hour**, for one point in Manhattan. The fact table already holds the date and the hour, so it did not have to be rebuilt. The source stores the rain of an hour at its end; here it is on the hour in which it fell.

`store_and_fwd_flag` and the exact timestamps stay in `clean.trips`; `(file_month, source_row)` leads back to them.

## Run it

Needs Python 3.12 and PostgreSQL 17 (the versions it was tested with). The database takes about 13 GB.

```bash
pip install -r requirements.txt
createdb -U postgres nyc_taxi    # on Windows: in the bin folder of the PostgreSQL installation
cp .env.example .env             # then set PGPASSWORD in .env
```

Then run the commands of the pipeline table from top to bottom. If a download is interrupted, start it again: finished files are skipped.

### Tests

`python -m pytest` runs the load, cleaning, star schema and weather steps on a few hand-made trips. It creates its own database (`nyc_taxi_test`) and drops it at the end.

- `tests/test_cleaning.py`: the cleaning rules on both sides of their limits, for example 600 and 601 minutes.
- `tests/test_star_schema.py`: one fact row per trip, the meaning of `extra` per vendor, and rain on the hour in which it fell.
- `tests/test_loading.py`: a second run changes nothing, and a load that fails keeps the old rows.

GitHub runs them on every push against an empty PostgreSQL 17 (`.github/workflows/tests.yml`).

The tests show that a rule does what it says. The `check_*.py` scripts show that the real data adds up after the rules ran.

### Where things are

- `sql/clean_month.sql`: all cleaning rules. `sql/fee_analysis.sql` and `sql/weather_analysis.sql`: the queries behind the result.
- `docs/data_findings.md`: what was observed, which hypotheses were tested and how they ended.
- `docs/problems_solved.md`: problems met, how they were found and solved.

## Limitations

- Three weeks before the fee are a short base for the comparison.
- 9.3% of the other trips pay the fee too. The files have no route, so it cannot be checked that they passed through the zone.
- The weather is calculated by a model for one point. A dry hour can still have a wet street.
- The analysis queries have no tests of their own. The weather analysis repeats the medians of the first analysis from a separate table and gets the same values.
- New months have to be added to the list in `download_data.py`. Nothing runs on a schedule.

## License

The code is under the [MIT License](LICENSE). The data is not part of the repository and keeps the terms of its sources.
