"""Pipeline entry point.

    python -m pipeline.run                 # download + load + transform + test
    python -m pipeline.run --skip-extract  # reuse files already in data/raw
"""
from __future__ import annotations

import argparse
import logging
import sys
from pathlib import Path

from . import extract, load
from .db import connect

log = logging.getLogger("pipeline")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="European housing market data pipeline")
    parser.add_argument("--skip-extract", action="store_true", help="do not download, use data/raw")
    parser.add_argument("--raw-dir", type=Path, default=extract.RAW_DIR)
    args = parser.parse_args(argv)
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)-7s %(message)s")

    if not args.skip_extract:
        extract.extract_all(args.raw_dir)

    with connect() as conn:
        load.run_sql_file(conn, "01_schema.sql")
        run_id = load.start_run(conn)
        conn.commit()  # keep the run record even if the load fails
        log.info("Started run %s", run_id)

        try:
            rows = load.load_raw(conn, run_id, args.raw_dir)
            load.transform(conn, run_id)
            results = load.check_quality(conn)
        except Exception as exc:
            conn.rollback()
            conn.execute(
                "UPDATE core.pipeline_run SET status='failed', finished_at=now(), message=%s WHERE run_id=%s",
                (str(exc)[:500], run_id),
            )
            conn.commit()
            log.exception("Run %s failed", run_id)
            return 1

        errors = [r for r in results if r[2] > 0 and r[1] == "error"]
        for name, severity, failed in results:
            mark = "OK  " if failed == 0 else ("FAIL" if severity == "error" else "WARN")
            log.info("check %-26s %s (%d)", name, mark, failed)

        if errors:
            # Roll back the whole run: bad data never reaches the dashboard
            conn.rollback()
            conn.execute(
                "UPDATE core.pipeline_run SET status='failed', finished_at=now(), message=%s WHERE run_id=%s",
                ("quality checks failed: " + ", ".join(e[0] for e in errors), run_id),
            )
            conn.commit()
            log.error("Quality checks failed, run %s rolled back", run_id)
            return 1

        conn.execute(
            "UPDATE core.pipeline_run SET status='success', finished_at=now(), rows_loaded=%s WHERE run_id=%s",
            (rows, run_id),
        )
        conn.commit()
        log.info("Run %s finished: %d raw rows loaded", run_id, rows)
    return 0


if __name__ == "__main__":
    sys.exit(main())
