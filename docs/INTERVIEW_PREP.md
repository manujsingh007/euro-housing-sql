# Interview prep: how to explain this project

## 30-second pitch

"I built a small data warehouse for European housing data. A Python pipeline downloads house
prices and consumer prices from Eurostat and interest rates from the ECB, bulk-loads them into
PostgreSQL in three layers (raw, core, mart), runs data quality checks in SQL and rolls back the
whole run if a check fails. On top I wrote analytical SQL, for example how far prices fell after the
2022 rate hikes and how many quarters it takes for mortgage rates to show up in prices, plus a
Streamlit dashboard. It runs in Docker and has tests in GitHub Actions."

## Walk through the flow (follow it in the code)

1. `pipeline/extract.py` calls two REST APIs with `requests` (with retry and backoff) and saves the
   raw files to `data/raw/`. Why keep files? Reproducibility: you can reload without downloading.
2. `pipeline/parsers.py` flattens the formats. JSON-stat stores all values in one flat array; the
   position encodes the coordinates (row-major order, like a nested loop over dimensions).
3. `pipeline/load.py` uses PostgreSQL `COPY` to bulk-load into `raw.*`. `COPY` is much faster than
   many single `INSERT`s.
4. `sql/02_transform.sql` moves data from raw to core with `INSERT … ON CONFLICT DO UPDATE` (an
   upsert). That makes runs idempotent: running twice gives the same result.
5. `sql/03_marts.sql` builds `mart.quarterly_panel`, one row per country and quarter, with
   everything joined. It is a materialized view, so the dashboard reads precomputed results.
6. `sql/04_quality_checks.sql` defines checks as a view. `pipeline/run.py` reads it and rolls back
   the whole transaction if an error-level check fails.

## SQL concepts to know (and where they are used)

| Concept | Where | One-line explanation |
|---|---|---|
| CTE (`WITH`) | all analysis files | Named sub-queries that make a long query readable step by step |
| `LAG` / `LEAD` | 02_transform (rate changes), quarterly_panel (growth), policy_rate_steps | Look at the previous / next row in a window |
| `PARTITION BY` | everywhere | Window restarts per group (per country) without collapsing rows like `GROUP BY` |
| `ROW_NUMBER` top-1-per-group | 02_rate_hike_impact | Number rows per country by price, keep `rn = 1` to get the peak |
| `DISTINCT ON` | 01, 04, latest_snapshot | PostgreSQL shortcut for "first row per group" given an `ORDER BY` |
| `RANK` vs `ROW_NUMBER` | 01 | `RANK` gives ties the same number and skips; `ROW_NUMBER` is always unique |
| Gaps and islands | 05_decline_streaks | Difference of two `ROW_NUMBER`s is constant inside a streak, so it labels the streak |
| Running sum over a flag | 07_ecb_rate_cycles | `SUM(new_cycle_flag) OVER (ORDER BY date)` numbers the cycles |
| `LATERAL` join | quarterly_panel | For each quarter, find the ECB rate valid on its last day (a per-row sub-query) |
| `FILTER` | quarterly_panel, 06 | Conditional aggregation: `avg(x) FILTER (WHERE coicop='CP00')` |
| `corr`, `regr_slope` | 03_rate_sensitivity | Built-in statistics aggregates |
| `generate_series` | 03 | Creates the lags 0..6 to test each delay in one query |
| JSONB | raw.eurostat_observation | Stores varying dimensions; read with `dims ->> 'geo'` |
| Constraints | 01_schema | PK, FK, `CHECK (hpi > 0)` stop bad data at the database level |
| Indexes | 01_schema | Composite PK `(geo, quarter_start)` serves the most common lookups |

## Likely questions

**Why three layers?** Raw keeps the original data so you can always rebuild. Core is clean and typed
with keys. Mart is shaped for analysis. If a transformation has a bug, fix it and rebuild from raw.

**What does idempotent mean here?** Running the same load twice leaves the database in the same
state. The upserts and primary keys make that true. There is a test for it.

**How do you handle revisions?** Eurostat revises recent quarters. `ON CONFLICT DO UPDATE` overwrites
the old value. Provisional values are flagged (`is_provisional`).

**What happens if the source sends bad data?** Quality checks run inside the same transaction. On
error, everything is rolled back and the run is logged as failed. Story to tell: the first real run
failed the "extreme jump" check because of the 2009 Baltic crash and Türkiye's inflation. Those
were real, so I recalibrated the threshold to 50% rather than deleting the data.

**Why a materialized view and not a normal view?** The panel joins five tables and uses window
functions; precomputing it once per load makes the dashboard fast. Trade-off: it must be refreshed
(here it is rebuilt every run).

**Correlation is not causation?** Correct. Query 03 shows association with a lag, nothing more. To
go further you would control for income, supply, etc., e.g. with a regression in Python.

**How would you scale it?** Schedule it (cron, Airflow, or GitHub Actions on a schedule), load
incrementally with `startPeriod` instead of full history, partition large fact tables by date, and
move transformations into dbt.

**How could AI / LLMs fit in?** (pbb mentions GenAI) A text-to-SQL assistant over the mart schema, or
an LLM that writes a quarterly market commentary from the query results.

## Things to try yourself before an interview

- Add a country filter parameter to a query and run it with `psql -v`.
- Add a new quality check (e.g. mortgage rate missing for a euro-area country).
- Run `EXPLAIN ANALYZE` on query 03 and see which index is used.
