"""Load the hourly weather files into staging and build mart.dim_weather_hour.

Everything is replaced in one transaction, so running it again gives the same tables.

Usage (from the project root, after src/build_mart.py):
    python src/load_weather.py
"""
import json
import sys

from psycopg2.extras import execute_values

from db import PROJECT_DIR, connect

FILES = sorted((PROJECT_DIR / "data" / "raw" / "weather").glob("open_meteo_*.json"))
SQL_DIR = PROJECT_DIR / "sql"


def main():
    if not FILES:
        sys.exit("No weather files in data/raw/weather. Run:  python download_data.py")
    con = connect()
    with con, con.cursor() as cur:
        cur.execute((SQL_DIR / "create_weather.sql").read_text(encoding="utf-8"))
        cur.execute("TRUNCATE staging.weather_hours")
        for path in FILES:
            hourly = json.loads(path.read_text(encoding="utf-8"))["hourly"]
            rows = list(zip(*hourly.values(), strict=True))
            # The primary key on time stops the load if two files contain the same hour.
            execute_values(cur, f"INSERT INTO staging.weather_hours ({', '.join(hourly)}) VALUES %s", rows, page_size=1000)
            print(f"{path.name}: {len(rows):,} hours in staging.weather_hours")
        cur.execute((SQL_DIR / "fill_dim_weather_hour.sql").read_text(encoding="utf-8"))
        cur.execute("SELECT count(*), count(*) FILTER (WHERE is_dry) FROM mart.dim_weather_hour")
        hours, dry = cur.fetchone()
        print(f"mart.dim_weather_hour: {hours:,} hours, {dry:,} of them dry")
    con.close()


if __name__ == "__main__":
    main()
