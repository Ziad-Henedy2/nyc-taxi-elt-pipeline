"""The star schema: grain, extra, missing codes and the hour of the weather."""
from datetime import date
from decimal import Decimal

import pytest


def test_one_fact_row_per_clean_trip(query):
    difference = """
        (SELECT file_month, source_row, total_amount FROM {} EXCEPT ALL SELECT file_month, source_row, total_amount FROM {})
    """
    assert query(difference.format("clean.trips", "mart.fact_trips")) == []
    assert query(difference.format("mart.fact_trips", "clean.trips")) == []


@pytest.mark.parametrize("name, extra", [
    ("vendor 1", "1.00"),                         # 4.25 without 2.50 and 0.75
    ("vendor 1 at the airport", "1.00"),          # 6.00 without 2.50, 0.75 and 1.75
    ("vendor 1 Flex Fare", "4.25"),
    ("vendor 2 with a rush hour extra", "2.50"),
])
def test_extra_means_the_same_for_every_vendor(find, name, extra):
    assert find("mart.fact_trips", name)["extra"] == Decimal(extra)


def test_missing_rate_code_has_its_own_row_in_the_dimension(find, query):
    assert find("mart.fact_trips", "vendor 1 Flex Fare")["rate_code_id"] == -1
    assert query("SELECT rate_code_name FROM mart.dim_rate_code WHERE rate_code_id = -1") == [("Not recorded",)]


def test_dim_date_has_every_day_and_the_start_of_the_fee(query):
    first, last, days = query("SELECT min(date_id), max(date_id), count(*) FROM mart.dim_date")[0]
    assert (first, last) == (date(2024, 12, 10), date(2025, 2, 1))
    assert days == (last - first).days + 1
    assert query("SELECT min(date_id) FROM mart.dim_date WHERE cbd_fee_active") == [(date(2025, 1, 5),)]


def test_rain_belongs_to_the_hour_in_which_it_fell(query):
    # 1.5 mm are stored at 14:00 GMT, the end of the hour that starts at 08:00 in New York.
    hours = query("""SELECT weather_hour, temperature_c, precipitation_mm, is_dry FROM mart.dim_weather_hour
                     WHERE weather_date = '2025-01-10' ORDER BY weather_hour""")
    assert hours == [(7, 1, 0, True), (8, 2, Decimal("1.5"), False), (9, 3, 0, True), (10, 4, 0, False)]


def test_weather_uses_daylight_saving_time_in_summer(query):
    assert query("SELECT weather_hour FROM mart.dim_weather_hour WHERE weather_date = '2024-07-01'") == [(9,)]


def test_a_trip_finds_the_weather_of_its_pickup_hour(query):
    trips = query("""SELECT DISTINCT f.pickup_hour, w.is_dry FROM mart.fact_trips f
                     JOIN mart.dim_weather_hour w ON w.weather_date = f.pickup_date AND w.weather_hour = f.pickup_hour""")
    assert trips == [(8, False)]
