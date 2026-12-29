"""Loading: running a step again changes nothing, and a load that fails leaves nothing behind."""
import pyarrow as pa
import pyarrow.parquet as pq
import pytest

import load_staging

TABLES = ["staging.yellow_trips", "staging.taxi_zones", "staging.weather_hours", "clean.reversal_pairs", "clean.trips",
          "clean.rejected_trips", "mart.dim_date", "mart.dim_zone", "mart.dim_weather_hour", "mart.fact_trips"]


@pytest.fixture
def content(query):
    return lambda: {table: sorted(query(f"SELECT t::text FROM {table} t")) for table in TABLES}


def loads(query):
    return query("SELECT file_name, count(*) FROM staging.load_log GROUP BY file_name ORDER BY file_name")


def test_second_run_skips_loaded_files_and_gives_the_same_tables(run_pipeline, content, query):
    before, log = content(), loads(query)
    assert all(before.values())
    run_pipeline()
    assert content() == before
    assert loads(query) == log


def test_reload_replaces_a_month(run_pipeline, content):
    before = content()
    run_pipeline("--reload", "2025-01")
    assert content() == before


def test_a_new_column_in_the_file_stops_the_load(con, raw_dir, tmp_path, query):
    table = pq.read_table(raw_dir / "yellow_tripdata_2025-01.parquet")
    path = tmp_path / "yellow_tripdata_2025-03.parquet"
    pq.write_table(table.append_column("new_fee", pa.array([0.0] * len(table))), path)
    with pytest.raises(ValueError, match="new_fee"):
        load_staging.load_month(con, path)
    assert query("SELECT count(*) FROM staging.load_log WHERE file_name = %s", (path.name,)) == [(0,)]


def test_a_load_that_fails_keeps_the_old_rows(con, raw_dir, tmp_path, content, monkeypatch):
    def fail(*_):
        raise RuntimeError("stopped before the log")
    # A shorter file for the same month, so that rows of the failed load would be noticed.
    path = tmp_path / "yellow_tripdata_2025-01.parquet"
    pq.write_table(pq.read_table(raw_dir / path.name).slice(0, 3), path)
    before = content()
    monkeypatch.setattr(load_staging, "write_log", fail)
    with pytest.raises(RuntimeError):
        load_staging.load_month(con, path)
    assert content() == before
