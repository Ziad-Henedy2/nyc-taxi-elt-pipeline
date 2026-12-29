"""Run the real pipeline on a few hand-made files, in a database of its own.

The scripts read the database name from PGDATABASE. It is set here before they connect, and a
value that is already set wins over .env, so the tests never touch the database with the real trips.
"""
import json
import os
import sys

import psycopg2
import pyarrow as pa
import pyarrow.parquet as pq
import pytest

TEST_DATABASE = "nyc_taxi_test"
os.environ["PGDATABASE"] = TEST_DATABASE

import build_mart
import clean_trips
import load_staging
import load_weather
from db import connect
from example_trips import TRIPS, WEATHER, ZONES, trip_row


@pytest.fixture(scope="session")
def database():
    # The first connect() goes to the default database, because the test database may not exist yet.
    os.environ["PGDATABASE"] = "postgres"
    admin = connect()
    os.environ["PGDATABASE"] = TEST_DATABASE
    admin.autocommit = True
    with admin.cursor() as cur:
        cur.execute(f"DROP DATABASE IF EXISTS {TEST_DATABASE} WITH (FORCE)")
        cur.execute(f"CREATE DATABASE {TEST_DATABASE}")
    yield
    with admin.cursor() as cur:
        cur.execute(f"DROP DATABASE IF EXISTS {TEST_DATABASE} WITH (FORCE)")
    admin.close()


def write_month(path, trips):
    columns = trip_row({})
    rows = [trip_row(trip) for trip in trips]
    types = {name: pa.timestamp("us") if name.startswith("tpep") else pa.string() if name == "store_and_fwd_flag"
             else pa.int64() if isinstance(value, int) else pa.float64() for name, value in columns.items()}
    pq.write_table(pa.Table.from_pylist(rows, schema=pa.schema(types.items())), path)


@pytest.fixture(scope="session")
def raw_dir(tmp_path_factory):
    raw = tmp_path_factory.mktemp("raw")
    (raw / "taxi_zone_lookup.csv").write_text(ZONES, encoding="utf-8")
    for month, trips in TRIPS.items():
        write_month(raw / f"yellow_tripdata_{month}.parquet", trips.values())
    for name, hourly in WEATHER.items():
        (raw / f"open_meteo_{name}.json").write_text(json.dumps({"hourly": hourly}), encoding="utf-8")
    return raw


@pytest.fixture(scope="session")
def run_pipeline(database, raw_dir):
    """A function that runs every step from the raw files to the star schema."""
    def run(*staging_arguments):
        with pytest.MonkeyPatch.context() as patch:
            patch.setattr(load_staging, "RAW_DIR", raw_dir)
            patch.setattr(load_staging, "ZONES_FILE", raw_dir / "taxi_zone_lookup.csv")
            patch.setattr(load_weather, "FILES", sorted(raw_dir.glob("open_meteo_*.json")))
            patch.setattr(sys, "argv", ["load_staging.py", *staging_arguments])
            load_staging.main()
            patch.setattr(sys, "argv", ["other steps"])
            clean_trips.main()
            build_mart.main()
            load_weather.main()
    return run


@pytest.fixture(scope="session")
def pipeline(run_pipeline):
    run_pipeline()


@pytest.fixture
def con(pipeline):
    connection = connect()
    assert connection.info.dbname == TEST_DATABASE
    yield connection
    connection.close()


@pytest.fixture
def query(con):
    def run(sql, parameters=None):
        with con, con.cursor() as cur:
            cur.execute(sql, parameters)
            return cur.fetchall()
    return run


@pytest.fixture
def find(con):
    """Return the row of one example trip in a table as a dictionary, or None."""
    def run(table, name):
        month, number = next((month, list(trips).index(name) + 1) for month, trips in TRIPS.items() if name in trips)
        with con, con.cursor() as cur:
            cur.execute(f"SELECT * FROM {table} WHERE file_month = %s AND source_row = %s", (month, number))
            row = cur.fetchone()
            return dict(zip([column.name for column in cur.description], row)) if row else None
    return run
