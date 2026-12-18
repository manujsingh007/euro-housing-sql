import json
from pathlib import Path

from pipeline.parsers import parse_ecb_csv, parse_jsonstat

FIX = Path(__file__).parent / "fixtures"


def test_jsonstat_flat_index_maps_to_right_coordinates():
    # 2 geos x 3 periods, value at flat index 4 = geo B, period 2 (row-major)
    doc = {
        "id": ["geo", "time"],
        "size": [2, 3],
        "dimension": {
            "geo": {"category": {"index": {"A": 0, "B": 1}, "label": {"A": "Aland", "B": "Bland"}}},
            "time": {"category": {"index": {"2020": 0, "2021": 1, "2022": 2}}},
        },
        "value": {"0": 1.0, "4": 9.5},
        "status": {"4": "p"},
    }
    rows, labels = parse_jsonstat(doc, "test")
    assert len(rows) == 2  # sparse: missing values are skipped
    assert rows[1]["dims"] == {"geo": "B"}
    assert rows[1]["time_period"] == "2021"
    assert rows[1]["value"] == 9.5
    assert rows[1]["status_flag"] == "p"
    assert labels == {"A": "Aland", "B": "Bland"}


def test_jsonstat_dense_value_list():
    doc = {
        "id": ["geo", "time"],
        "size": [1, 2],
        "dimension": {
            "geo": {"category": {"index": ["DE"]}},
            "time": {"category": {"index": ["2020", "2021"]}},
        },
        "value": [100.0, None],
    }
    rows, _ = parse_jsonstat(doc, "test")
    assert [(r["time_period"], r["value"]) for r in rows] == [("2020", 100.0)]


def test_fixture_hpi_parses():
    rows, labels = parse_jsonstat(json.loads((FIX / "prc_hpi_q.json").read_text()), "prc_hpi_q")
    assert labels["EL"] == "Greece"
    assert {r["dims"]["geo"] for r in rows} == {"DE", "ES", "EL"}


def test_ecb_csv():
    text = "KEY,REF_AREA,TIME_PERIOD,OBS_VALUE\nMIR.M.DE.X,DE,2024-01,3.9\nMIR.M.DE.X,DE,2024-02,\n"
    rows = list(parse_ecb_csv(text))
    assert rows[0] == {"series_key": "MIR.M.DE.X", "ref_area": "DE", "time_period": "2024-01", "value": 3.9}
    assert rows[1]["value"] is None
