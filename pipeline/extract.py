"""Download raw data from Eurostat and the ECB and save it to data/raw/.

Raw files are kept on disk so a load can be re-run offline and every
number in the database can be traced back to the file it came from.
"""
from __future__ import annotations

import json
import logging
import time
from pathlib import Path

import requests

from .sources import ECB_API, ECB_SERIES, EUROSTAT_API, EUROSTAT_DATASETS, START_PERIOD

log = logging.getLogger(__name__)
RAW_DIR = Path(__file__).resolve().parent.parent / "data" / "raw"


def _get(url: str, params: dict | None = None, retries: int = 3, **kwargs) -> requests.Response:
    """GET with simple exponential backoff (public APIs throttle sometimes)."""
    for attempt in range(1, retries + 1):
        try:
            resp = requests.get(url, params=params, timeout=120, **kwargs)
            resp.raise_for_status()
            return resp
        except requests.RequestException as exc:
            if attempt == retries:
                raise
            wait = 2 ** attempt
            log.warning("Request failed (%s), retrying in %ss", exc, wait)
            time.sleep(wait)
    raise RuntimeError("unreachable")


def extract_eurostat(raw_dir: Path = RAW_DIR) -> list[Path]:
    paths = []
    for dataset, filters in EUROSTAT_DATASETS.items():
        params = {"format": "JSON", "lang": "EN", **filters}
        log.info("Eurostat: downloading %s", dataset)
        resp = _get(f"{EUROSTAT_API}/{dataset}", params=params)
        path = raw_dir / f"{dataset}.json"
        path.write_text(json.dumps(resp.json()))
        paths.append(path)
    return paths


def extract_ecb(raw_dir: Path = RAW_DIR) -> list[Path]:
    paths = []
    for name, (flow, key) in ECB_SERIES.items():
        log.info("ECB: downloading %s", name)
        resp = _get(
            f"{ECB_API}/{flow}/{key}",
            params={"format": "csvdata", "startPeriod": START_PERIOD},
        )
        path = raw_dir / f"{name}.csv"
        path.write_text(resp.text)
        paths.append(path)
    return paths


def extract_all(raw_dir: Path = RAW_DIR) -> None:
    raw_dir.mkdir(parents=True, exist_ok=True)
    extract_eurostat(raw_dir)
    extract_ecb(raw_dir)
