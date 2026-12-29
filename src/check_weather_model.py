"""Compare two Open-Meteo weather models with the measurements of the Central Park station.

The two winters are compared with each other, so the error of the model has to be similar in
both. Station data: NOAA daily summaries, station USW00094728. Nothing is saved in data/raw.
The result is written to docs/weather_model_check.txt.

Usage (from the project root):
    python src/check_weather_model.py
"""
import json
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import pandas as pd

OUTPUT = Path(__file__).resolve().parent.parent / "docs" / "weather_model_check.txt"
STATION = "https://www.ncei.noaa.gov/access/services/data/v1"
WEATHER = "https://archive-api.open-meteo.com/v1/archive"
WINTERS = {"2023-24": ("2023-12-01", "2024-02-29"), "2024-25": ("2024-12-01", "2025-02-28")}
MODELS = ["era5_seamless", "ecmwf_ifs"]
WET_DAY_MM = 1


def get(url, query):
    with urllib.request.urlopen(f"{url}?{urllib.parse.urlencode(query)}", timeout=30) as response:
        return json.load(response)


def station_rain(winter):
    first, last = WINTERS[winter]
    days = pd.DataFrame(get(STATION, {"dataset": "daily-summaries", "stations": "USW00094728", "startDate": first,
                                      "endDate": last, "dataTypes": "PRCP", "units": "metric", "format": "json"}))
    return pd.to_numeric(days.set_index("DATE")["PRCP"])


def model_rain(winter, model):
    first, last = WINTERS[winter]
    day_after = str((pd.Timestamp(last) + pd.Timedelta(days=1)).date())
    hours = pd.DataFrame(get(WEATHER, {"latitude": 40.7790, "longitude": -73.9693, "start_date": first, "end_date": day_after,
                                       "hourly": "precipitation", "models": model})["hourly"])
    # GMT to New York standard time, and one hour more because the value is the sum of the hour before.
    day = (pd.to_datetime(hours["time"]) - pd.Timedelta(hours=6)).dt.strftime("%Y-%m-%d")
    return hours.groupby(day)["precipitation"].sum()


def main():
    with ThreadPoolExecutor(3) as pool:
        measured = {winter: pool.submit(station_rain, winter) for winter in WINTERS}
        modelled = {(model, winter): pool.submit(model_rain, winter, model) for model in MODELS for winter in WINTERS}
    rows = []
    for (model, winter), answer in modelled.items():
        station = measured[winter].result()
        rain = answer.result().reindex(station.index)
        rows.append({
            "model": model, "winter": winter, "days": len(station), "station_mm": round(station.sum(), 1),
            "model_mm": round(rain.sum(), 1), "difference_pct": round(100 * (rain.sum() / station.sum() - 1), 1),
            "same_wet_or_dry_pct": round(100 * ((rain >= WET_DAY_MM) == (station >= WET_DAY_MM)).mean(), 1),
        })
    text = ("Precipitation of two weather models against the Central Park station (NOAA USW00094728), December to February.\n"
            f"A wet day has {WET_DAY_MM} mm or more.\n\n" + pd.DataFrame(rows).to_string(index=False))
    print(text)
    OUTPUT.write_text(text + "\n", encoding="utf-8")


if __name__ == "__main__":
    main()
