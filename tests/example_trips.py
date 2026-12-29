"""Hand-made input for the tests. Every trip is an ordinary one, except for the columns written next to its name."""
from datetime import datetime, timedelta


def at(text):
    return datetime.fromisoformat(text)


def trip_row(changes):
    """One row in the format of the source files. "minutes" sets the dropoff time."""
    changes = dict(changes)
    minutes = changes.pop("minutes", 10)
    row = {
        "VendorID": 2, "tpep_pickup_datetime": at("2025-01-10 08:20"), "tpep_dropoff_datetime": None, "passenger_count": 1,
        "trip_distance": 2.0, "RatecodeID": 1, "store_and_fwd_flag": "N", "PULocationID": 1, "DOLocationID": 2,
        "payment_type": 1, "fare_amount": 10.0, "extra": 0.0, "mta_tax": 0.5, "tip_amount": 2.0, "tolls_amount": 0.0,
        "improvement_surcharge": 1.0, "total_amount": 16.75, "congestion_surcharge": 2.5, "Airport_fee": 0.0,
        "cbd_congestion_fee": 0.75,
    }
    row.update(changes)
    row["tpep_dropoff_datetime"] = row["tpep_pickup_datetime"] + timedelta(minutes=minutes)
    return row


def pickup(text, **changes):
    return {"tpep_pickup_datetime": at(text), **changes}


# A negative row finds its original by vendor, times and zones, so these trips have pickup times of their own.
TRIPS = {
    "2024-12": {
        "ordinary trip in december": pickup("2024-12-10 08:20"),
        "original in the december file": pickup("2024-12-31 23:50", total_amount=20.0),
    },
    "2025-01": {
        "ordinary trip": {},
        # pickup time against the month of the file
        "more than a day before the month": pickup("2024-12-30 23:59"),
        "one day before the month": pickup("2024-12-31 00:00"),
        "one day after the month": pickup("2025-02-01 23:59"),
        "more than a day after the month": pickup("2025-02-02 00:00"),
        # negative totals
        "original": pickup("2025-01-11 10:00", total_amount=20.0),
        "its reversal": pickup("2025-01-11 10:00", total_amount=-20.0),
        "reversal of a december trip": pickup("2024-12-31 23:50", total_amount=-20.0),
        "candidate with another amount": pickup("2025-01-11 11:00", total_amount=35.0),
        "candidate with the same amount": pickup("2025-01-11 11:00", total_amount=20.0),
        "reversal with two candidates": pickup("2025-01-11 11:00", total_amount=-20.0),
        "negative without original": pickup("2025-01-11 12:00", total_amount=-20.0),
        "same time but another zone": pickup("2025-01-11 12:00", total_amount=20.0, DOLocationID=3),
        # fares
        "fare above 500 for a short trip": {"fare_amount": 500.01, "trip_distance": 19.99, "minutes": 60},
        "fare above 500 without rate code": {"fare_amount": 500.01, "trip_distance": 19.99, "minutes": 60, "RatecodeID": None},
        "fare of exactly 500": {"fare_amount": 500.0, "trip_distance": 19.99, "minutes": 60},
        "fare above 500 for 20 miles": {"fare_amount": 500.01, "trip_distance": 20.0, "minutes": 60},
        "fare above 500 negotiated": {"fare_amount": 500.01, "trip_distance": 19.99, "minutes": 60, "RatecodeID": 5},
        # duration
        "ten hours": {"minutes": 600},
        "over ten hours": {"minutes": 601},
        "no duration": {"minutes": 0},
        "dropoff before pickup": {"minutes": -5},
        # distance
        "exactly 100 mph": {"trip_distance": 100.0, "minutes": 60},
        "too fast": {"trip_distance": 50.0, "minutes": 10},
        "too fast and over 100 miles": {"trip_distance": 200.0, "minutes": 60},
        "over 100 miles without duration": {"trip_distance": 100.01, "minutes": 0},
        "no distance to another zone": {"trip_distance": 0.0},
        "no distance in one zone, 59 seconds": {"trip_distance": 0.0, "DOLocationID": 1, "minutes": 59 / 60},
        "no distance in one zone, 1 minute": {"trip_distance": 0.0, "DOLocationID": 1, "minutes": 1},
        # passengers
        "0 passengers": {"passenger_count": 0},
        "6 passengers": {"passenger_count": 6},
        "7 passengers": {"passenger_count": 7},
        # extra: vendor 1 repeats the fees in it, except for payment type 0
        "vendor 1": {"VendorID": 1, "extra": 4.25},
        "vendor 1 at the airport": {"VendorID": 1, "extra": 6.0, "Airport_fee": 1.75},
        "vendor 1 Flex Fare": {"VendorID": 1, "extra": 4.25, "payment_type": 0, "congestion_surcharge": None,
                               "Airport_fee": None, "RatecodeID": None, "passenger_count": None},
        "vendor 2 with a rush hour extra": {"extra": 2.5},
    },
}

ZONES = """"LocationID","Borough","Zone","service_zone"
1,"Manhattan","First zone","Yellow Zone"
2,"Manhattan","Second zone","Yellow Zone"
3,"Queens","Third zone","Boro Zone"
"""


def weather(first_hour, temperature, precipitation, snowfall):
    hours = len(temperature)
    return {
        "time": [(at(first_hour) + timedelta(hours=i)).strftime("%Y-%m-%dT%H:%M") for i in range(hours)],
        "temperature_2m": temperature, "precipitation": precipitation, "rain": precipitation, "snowfall": snowfall,
        "snow_depth": [0.0] * hours, "weather_code": [0] * hours, "wind_speed_10m": [10.0] * hours,
    }


# Times are GMT. 13:00 is 08:00 in New York in winter and 09:00 in summer.
WEATHER = {
    "2024-25": weather("2025-01-10T12:00", [1.0, 2.0, 3.0, 4.0, 5.0], [0.0, 0.0, 1.5, 0.0, 0.0], [0.0, 0.0, 0.0, 0.0, 0.07]),
    "summer": weather("2024-07-01T13:00", [25.0, 26.0], [0.0, 0.0], [0.0, 0.0]),
}
