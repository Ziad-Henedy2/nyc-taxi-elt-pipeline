"""PostgreSQL connection built from the .env file in the project root (see .env.example)."""
import os
import sys
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

PROJECT_DIR = Path(__file__).resolve().parent.parent


def connect():
    load_dotenv(PROJECT_DIR / ".env")
    if not os.getenv("PGPASSWORD"):
        sys.exit("PGPASSWORD is not set. Copy .env.example to .env and fill it in.")
    try:
        return psycopg2.connect(
            host=os.getenv("PGHOST", "localhost"),
            port=os.getenv("PGPORT", "5432"),
            dbname=os.getenv("PGDATABASE", "nyc_taxi"),
            user=os.getenv("PGUSER", "postgres"),
            password=os.getenv("PGPASSWORD"),
        )
    except psycopg2.OperationalError as error:
        sys.exit(f"Cannot connect to PostgreSQL: {error}")
