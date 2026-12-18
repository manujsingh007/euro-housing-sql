"""Turn the downloaded files into flat rows for the RAW tables.

Kept free of any database code so it can be unit-tested on small fixtures.
"""
from __future__ import annotations

import csv
import io
from itertools import product
from typing import Iterator


def parse_jsonstat(doc: dict, dataset: str) -> tuple[list[dict], dict[str, str]]:
    """Flatten a Eurostat JSON-stat 2.0 response.

    JSON-stat stores values in one flat array ordered like a nested loop
    over all dimensions (row-major). We rebuild the coordinates of each
    position from the dimension sizes.

    Returns (rows, geo_labels).
    """
    dim_ids: list[str] = doc["id"]
    sizes: list[int] = doc["size"]
    values = doc.get("value", {})
    status = doc.get("status", {}) or {}

    # values/status may be a dict {"<flat index>": v} (sparse) or a list (dense)
    if isinstance(values, list):
        values = {str(i): v for i, v in enumerate(values) if v is not None}
    if isinstance(status, list):
        status = {str(i): s for i, s in enumerate(status) if s}

    # position -> category code, per dimension
    codes_by_dim: list[list[str]] = []
    for dim in dim_ids:
        index = doc["dimension"][dim]["category"]["index"]
        if isinstance(index, list):
            ordered = index
        else:
            ordered = [code for code, _ in sorted(index.items(), key=lambda kv: kv[1])]
        codes_by_dim.append(ordered)

    rows = []
    for flat_idx, coords in enumerate(product(*[range(n) for n in sizes])):
        key = str(flat_idx)
        if key not in values:
            continue
        dims = {dim: codes_by_dim[d][pos] for d, (dim, pos) in enumerate(zip(dim_ids, coords))}
        time_period = dims.pop("time")
        rows.append(
            {
                "dataset": dataset,
                "dims": dims,
                "time_period": time_period,
                "value": values[key],
                "status_flag": status.get(key),
            }
        )

    geo_labels = dict(doc["dimension"].get("geo", {}).get("category", {}).get("label", {}))
    return rows, geo_labels


def parse_ecb_csv(text: str) -> Iterator[dict]:
    """Parse an ECB Data Portal response requested with format=csvdata."""
    reader = csv.DictReader(io.StringIO(text))
    for rec in reader:
        value = rec.get("OBS_VALUE", "").strip()
        yield {
            "series_key": rec["KEY"],
            "ref_area": rec.get("REF_AREA"),
            "time_period": rec["TIME_PERIOD"],
            "value": float(value) if value not in ("", "NaN") else None,
        }
