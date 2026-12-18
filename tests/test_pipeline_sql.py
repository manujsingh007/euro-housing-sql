"""End-to-end test: load the (synthetic) fixtures into a real PostgreSQL
database, run all transformations, quality checks and analysis queries.

Needs DATABASE_URL to point at a scratch database. WARNING: drops the
raw/core/mart schemas in that database.
"""
from pathlib import Path

import pytest

from pipeline import run
from pipeline.db import connect

ROOT = Path(__file__).resolve().parent.parent
FIX = Path(__file__).parent / "fixtures"


@pytest.fixture(scope="module")
def conn():
    try:
        c = connect()
    except Exception as exc:  # pragma: no cover
        pytest.skip(f"no database: {exc}")
    c.execute("DROP SCHEMA IF EXISTS mart, core, raw CASCADE")
    c.commit()
    assert run.main(["--skip-extract", "--raw-dir", str(FIX)]) == 0
    yield c
    c.close()


def test_run_recorded_as_success(conn):
    status, rows = conn.execute(
        "SELECT status, rows_loaded FROM core.pipeline_run ORDER BY run_id DESC LIMIT 1"
    ).fetchone()
    assert status == "success" and rows > 0


def test_policy_rate_keeps_only_changes(conn):
    # fixture has every rate twice (two consecutive days); only changes are kept
    n = conn.execute("SELECT count(*) FROM core.policy_rate WHERE rate_type = 'DFR'").fetchone()[0]
    assert n == 6


def test_greece_mapped_between_eurostat_and_ecb(conn):
    n = conn.execute("SELECT count(*) FROM core.mortgage_rate WHERE geo = 'EL'").fetchone()[0]
    assert n > 0


def test_rerun_is_idempotent(conn):
    before = conn.execute("SELECT count(*) FROM core.house_price_index").fetchone()[0]
    assert run.main(["--skip-extract", "--raw-dir", str(FIX)]) == 0
    after = conn.execute("SELECT count(*) FROM core.house_price_index").fetchone()[0]
    assert before == after


def test_yoy_growth_is_correct(conn):
    yoy = conn.execute(
        "SELECT hpi_yoy_pct FROM mart.quarterly_panel WHERE geo = 'DE' ORDER BY quarter_start DESC LIMIT 1"
    ).fetchone()[0]
    hpi = [r[0] for r in conn.execute(
        "SELECT hpi FROM core.house_price_index WHERE geo = 'DE' ORDER BY quarter_start DESC LIMIT 5"
    )]
    assert float(yoy) == pytest.approx(100 * (float(hpi[0]) / float(hpi[4]) - 1), abs=0.01)


def test_no_quality_errors(conn):
    errors = conn.execute(
        "SELECT check_name FROM mart.quality_checks WHERE severity='error' AND failed_rows > 0"
    ).fetchall()
    assert errors == []


@pytest.mark.parametrize("path", sorted((ROOT / "analysis").glob("*.sql")), ids=lambda p: p.name)
def test_analysis_queries_run(conn, path):
    rows = conn.execute(path.read_text()).fetchall()
    assert len(rows) > 0
