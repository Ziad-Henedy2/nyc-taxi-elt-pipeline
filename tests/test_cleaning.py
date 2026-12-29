"""The rules in sql/clean_month.sql, tested on both sides of each limit."""
from decimal import Decimal

import pytest

from example_trips import TRIPS


@pytest.mark.parametrize("name, reason", [
    ("more than a day before the month", "pickup_far_from_file_month"),
    ("more than a day after the month", "pickup_far_from_file_month"),
    ("its reversal", "reversal_of_another_row"),
    ("reversal of a december trip", "reversal_of_another_row"),
    ("reversal with two candidates", "reversal_of_another_row"),
    ("negative without original", "negative_total_without_original"),
    ("fare above 500 for a short trip", "impossible_fare"),
    ("fare above 500 without rate code", "impossible_fare"),
])
def test_rejected_with_a_reason(find, name, reason):
    assert find("clean.rejected_trips", name)["reject_reason"] == reason
    assert find("clean.trips", name) is None


@pytest.mark.parametrize("name", [
    "ordinary trip", "one day before the month", "one day after the month",
    "fare of exactly 500", "fare above 500 for 20 miles", "fare above 500 negotiated",
])
def test_kept(find, name):
    assert find("clean.trips", name) is not None
    assert find("clean.rejected_trips", name) is None


def test_every_row_is_kept_or_rejected_once(query):
    kept = query("SELECT file_month, source_row FROM clean.trips")
    rejected = query("SELECT file_month, source_row FROM clean.rejected_trips")
    expected = [(month, number) for month, trips in TRIPS.items() for number in range(1, len(trips) + 1)]
    assert sorted(kept + rejected) == expected


@pytest.mark.parametrize("name, reversed_trip", [
    ("original", True),
    ("original in the december file", True),
    ("candidate with the same amount", True),
    ("candidate with another amount", False),
    ("same time but another zone", False),
    ("ordinary trip", False),
])
def test_only_the_original_is_marked_as_reversed(find, name, reversed_trip):
    assert find("clean.trips", name)["is_reversed"] is reversed_trip


@pytest.mark.parametrize("name, distance, minutes", [
    ("ten hours", 2, 600),
    ("over ten hours", 2, None),
    ("no duration", 2, None),
    ("dropoff before pickup", 2, None),
    ("exactly 100 mph", 100, 60),
    ("too fast", None, None),
    ("too fast and over 100 miles", None, 60),
    ("over 100 miles without duration", None, None),
    ("no distance to another zone", None, 10),
    ("no distance in one zone, 1 minute", None, 1),
])
def test_an_impossible_value_becomes_null_and_the_trip_stays(find, name, distance, minutes):
    trip = find("clean.trips", name)
    assert (trip["trip_distance"], trip["duration_minutes"]) == (distance, minutes)


@pytest.mark.parametrize("name, cancelled, distance", [
    ("no distance in one zone, 59 seconds", True, 0),
    ("no distance in one zone, 1 minute", False, None),
    ("no distance to another zone", False, None),
])
def test_likely_cancelled(find, name, cancelled, distance):
    trip = find("clean.trips", name)
    assert (trip["is_likely_cancelled"], trip["trip_distance"]) == (cancelled, distance)


@pytest.mark.parametrize("name, passengers", [("0 passengers", None), ("6 passengers", 6), ("7 passengers", None)])
def test_passenger_count(find, name, passengers):
    assert find("clean.trips", name)["passenger_count"] == passengers


def test_amounts_are_not_changed(find):
    assert find("clean.trips", "original")["total_amount"] == Decimal("20.00")
