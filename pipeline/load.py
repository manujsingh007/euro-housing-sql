"""Load raw files into PostgreSQL and run the SQL transformations."""
from __future__ import annotations

import json
import logging
from pathlib import Path

import psycopg
from psycopg.types.json import Jsonb

from .parsers import parse_ecb_csv, parse_jsonstat
from .sources import ECB_SERIES, EUROSTAT_DATASETS

log = logging.getLogger(__name__)
SQL_DIR = Path(__file__).resolve().parent.parent / "sql"


def run_sql_file(conn: psycopg.Connection, name: str) -> None:
    log.info("SQL: %s", name)
    conn.execute((SQL_DIR / name).read_text())


def start_run(conn: psycopg.Connection) -> int:
    return conn.execute("INSERT INTO core.pipeline_run DEFAULT VALUES RETURNING run_id").fetchone()[0]


def load_raw(conn: psycopg.Connection, run_id: int, raw_dir: Path) -> int:
    """Bulk-load every raw file with COPY (much faster than row-by-row INSERTs)."""
    total = 0
    labels: dict[str, str] = {}

    with conn.cursor() as cur:
        with cur.copy(
            "COPY raw.eurostat_observation (run_id, dataset, dims, time_period, value, status_flag) FROM STDIN"
        ) as copy:
            for dataset in EUROSTAT_DATASETS:
                doc = json.loads((raw_dir / f"{dataset}.json").read_text())
                rows, geo_labels = parse_jsonstat(doc, dataset)
                labels.update(geo_labels)
                for r in rows:
                    copy.write_row((run_id, r["dataset"], Jsonb(r["dims"]), r["time_period"], r["value"], r["status_flag"]))
                log.info("RAW: %s -> %d rows", dataset, len(rows))
                total += len(rows)

        with cur.copy("COPY raw.ecb_observation (run_id, series_key, ref_area, time_period, value) FROM STDIN") as copy:
            for name in ECB_SERIES:
                n = 0
                for r in parse_ecb_csv((raw_dir / f"{name}.csv").read_text()):
                    copy.write_row((run_id, r["series_key"], r["ref_area"], r["time_period"], r["value"]))
                    n += 1
                log.info("RAW: %s -> %d rows", name, n)
                total += n

        with cur.copy("COPY raw.geo_label (run_id, geo, label) FROM STDIN") as copy:
            for geo, label in labels.items():
                copy.write_row((run_id, geo, label))

    return total


def transform(conn: psycopg.Connection, run_id: int) -> None:
    conn.execute(f"SET pipeline.run_id = '{int(run_id)}'")
    run_sql_file(conn, "02_transform.sql")
    run_sql_file(conn, "03_marts.sql")
    run_sql_file(conn, "04_quality_checks.sql")


def check_quality(conn: psycopg.Connection) -> list[tuple[str, str, int]]:
    return conn.execute(
        "SELECT check_name, severity, failed_rows FROM mart.quality_checks ORDER BY check_name"
    ).fetchall()
