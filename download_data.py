"""Download the sample data for project 1 into data/raw (run from anywhere)."""
import urllib.request
from pathlib import Path

BASE = "https://d37ci6vzurychx.cloudfront.net"
FILES = {
    "yellow_tripdata_2024-12.parquet": f"{BASE}/trip-data/yellow_tripdata_2024-12.parquet",
    "yellow_tripdata_2025-01.parquet": f"{BASE}/trip-data/yellow_tripdata_2025-01.parquet",
    "yellow_tripdata_2025-02.parquet": f"{BASE}/trip-data/yellow_tripdata_2025-02.parquet",
    "taxi_zone_lookup.csv": f"{BASE}/misc/taxi_zone_lookup.csv",
}

out = Path(__file__).parent / "data" / "raw"
out.mkdir(parents=True, exist_ok=True)

for name, url in FILES.items():
    dest = out / name
    if dest.exists() and dest.stat().st_size > 0:
        print(f"skip (already there): {name}")
        continue
    print(f"downloading {name} ...")
    urllib.request.urlretrieve(url, dest)
    print(f"  done: {dest.stat().st_size / 1_000_000:.1f} MB")
