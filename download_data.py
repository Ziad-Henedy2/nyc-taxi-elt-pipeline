"""Download the trip files, the zone lookup and hourly weather into data/raw (run from anywhere).

The congestion fee started on 2025-01-05. The months are the one before it, the first
two with it, and the same three months a year earlier for comparison.

Weather data by Open-Meteo.com (https://open-meteo.com/, CC BY 4.0), one file per winter for
one point in Manhattan. Times stay in GMT: with a local time zone the API uses one UTC offset
for the whole answer and ignores daylight saving time.
"""
import urllib.parse
import urllib.request
from pathlib import Path

BASE = "https://d37ci6vzurychx.cloudfront.net"
MONTHS = ["2023-12", "2024-01", "2024-02", "2024-12", "2025-01", "2025-02"]
FILES = {f"yellow_tripdata_{month}.parquet": f"{BASE}/trip-data/yellow_tripdata_{month}.parquet" for month in MONTHS}
FILES["taxi_zone_lookup.csv"] = f"{BASE}/misc/taxi_zone_lookup.csv"

WEATHER = "https://archive-api.open-meteo.com/v1/archive"
# A day more than the trips on the right side: New York is behind GMT, and rain is stored at the end of its hour.
WINTERS = {"2023-24": ("2023-11-30", "2024-03-02"), "2024-25": ("2024-11-30", "2025-03-02")}
for winter, (first_day, last_day) in WINTERS.items():
    query = {
        "latitude": 40.7790, "longitude": -73.9693,  # Central Park
        "start_date": first_day, "end_date": last_day,
        "hourly": "temperature_2m,precipitation,rain,snowfall,snow_depth,weather_code,wind_speed_10m",
        # Named, because the default model has a different error in each winter (src/check_weather_model.py).
        "models": "era5_seamless",
    }
    FILES[f"weather/open_meteo_{winter}.json"] = f"{WEATHER}?{urllib.parse.urlencode(query, safe=',')}"

out = Path(__file__).parent / "data" / "raw"

for name, url in FILES.items():
    dest = out / name
    dest.parent.mkdir(parents=True, exist_ok=True)
    if dest.exists() and dest.stat().st_size > 0:
        print(f"skip (already there): {name}")
        continue
    print(f"downloading {name} ...")
    # An interrupted download must not leave a file that the next run would skip.
    partial = dest.with_name(dest.name + ".part")
    urllib.request.urlretrieve(url, partial)
    partial.replace(dest)
    print(f"  done: {dest.stat().st_size / 1_000_000:.2f} MB")
