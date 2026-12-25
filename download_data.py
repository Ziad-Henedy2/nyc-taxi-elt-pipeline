"""Download the trip files and the zone lookup into data/raw (run from anywhere).

The congestion fee started on 2025-01-05. The months are the one before it, the first
two with it, and the same three months a year earlier for comparison.
"""
import urllib.request
from pathlib import Path

BASE = "https://d37ci6vzurychx.cloudfront.net"
MONTHS = ["2023-12", "2024-01", "2024-02", "2024-12", "2025-01", "2025-02"]
FILES = {f"yellow_tripdata_{month}.parquet": f"{BASE}/trip-data/yellow_tripdata_{month}.parquet" for month in MONTHS}
FILES["taxi_zone_lookup.csv"] = f"{BASE}/misc/taxi_zone_lookup.csv"

out = Path(__file__).parent / "data" / "raw"
out.mkdir(parents=True, exist_ok=True)

for name, url in FILES.items():
    dest = out / name
    if dest.exists() and dest.stat().st_size > 0:
        print(f"skip (already there): {name}")
        continue
    print(f"downloading {name} ...")
    # An interrupted download must not leave a file that the next run would skip.
    partial = dest.with_name(dest.name + ".part")
    urllib.request.urlretrieve(url, partial)
    partial.replace(dest)
    print(f"  done: {dest.stat().st_size / 1_000_000:.1f} MB")
