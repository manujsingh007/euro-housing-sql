# European Housing Market & Interest Rates — SQL Data Pipeline

An end-to-end data engineering project: Python pulls official data from **Eurostat** and the
**European Central Bank**, loads it into **PostgreSQL** through a raw → core → mart layer model,
tests the data with SQL quality checks, and answers real-estate questions with analytical SQL.
A **Streamlit** dashboard sits on top.

![Dashboard](docs/dashboard.png)

## What it answers

| Question | Query |
|---|---|
| Where are house prices growing fastest right now? | [`01_price_growth_ranking.sql`](analysis/01_price_growth_ranking.sql) |
| How hard did prices fall after the ECB's 2022 rate hikes, and have they recovered? | [`02_rate_hike_impact.sql`](analysis/02_rate_hike_impact.sql) |
| How strongly, and with what delay, do prices react to mortgage rates? | [`03_rate_sensitivity.sql`](analysis/03_rate_sensitivity.sql) |
| Are homes expensive relative to rents compared with each country's history? | [`04_valuation_signal.sql`](analysis/04_valuation_signal.sql) |
| What was each country's longest run of falling prices? | [`05_decline_streaks.sql`](analysis/05_decline_streaks.sql) |
| Has buying become more expensive than renting? | [`06_affordability.sql`](analysis/06_affordability.sql) |
| What were the ECB's hiking and cutting cycles? | [`07_ecb_rate_cycles.sql`](analysis/07_ecb_rate_cycles.sql) |

### Findings (data loaded December 2026)

- **Germany:** prices fell **12.9%** from their peak (2022-Q2) to the trough (2024-Q1). In 2026-Q2 they
  were still 8.3% below the peak, and **20% below it after inflation**.
- **Buying vs renting in Germany:** the monthly payment on a mortgage for a typical home is up
  **90% since 2015** (index 190), while rents are up **20%** (index 120).
- **Rate sensitivity:** in Germany, a 1 percentage point rise in mortgage rates goes with about
  4 points lower house price growth, with the strongest link **3 quarters later** (correlation −0.60).
- **Valuation:** Portugal has the highest price-to-rent ratio relative to its own history
  (z-score 2.6) and the fastest price growth (+16.5% YoY in 2026-Q2).
- **History:** Ireland's 2007–2012 downturn lasted 20 consecutive quarters, the longest in the data.

## Architecture

```
Eurostat API (JSON-stat)  ─┐                    ┌─ raw.*   as downloaded, tagged by run_id
                           ├─ Python extract ──►│
ECB Data Portal (SDMX CSV) ┘   (requests)       │  core.*  typed, keyed, de-duplicated (UPSERT)
                                   │            │
                              data/raw/*        └─ mart.*  quarterly panel (materialized view),
                                                           snapshots, quality checks
                                                                 │
                                          analysis/*.sql ◄───────┤
                                          Streamlit dashboard ◄──┘
```

| Layer | Tables / views | Notes |
|---|---|---|
| raw | `eurostat_observation` (JSONB dims), `ecb_observation`, `geo_label` | Bulk-loaded with `COPY`; append-only, every row tagged with its `run_id` |
| core | `country`, `house_price_index`, `consumer_price_index`, `policy_rate`, `mortgage_rate`, `pipeline_run` | Primary keys, foreign keys, `CHECK` constraints, idempotent `INSERT … ON CONFLICT DO UPDATE` |
| mart | `quarterly_panel` (materialized), `latest_snapshot`, `policy_rate_steps`, `quality_checks` | Monthly data rolled up to quarters; growth rates, real prices, price-to-rent, rates joined in |

### Data sources

| Source | Dataset | Content |
|---|---|---|
| Eurostat | `prc_hpi_q` | House price index, quarterly, 2015 = 100, ~37 countries |
| Eurostat | `prc_hicp_minr` | Consumer prices (all items) and actual rents, monthly (ECOICOP 2) |
| ECB | `FM` (DFR, MRR_FR) | ECB deposit facility and main refinancing rates |
| ECB | `MIR` (A2C) | Interest rate on new mortgage loans to households, by country |

All are free and need no API key.

### Engineering details

- **Idempotent loads:** re-running the pipeline never duplicates data; Eurostat revisions overwrite old values.
- **All-or-nothing runs:** a run happens in one transaction. If an `error`-level quality check
  fails, the whole run is rolled back and logged as `failed` in `core.pipeline_run`, so bad data never
  reaches the dashboard.
- **Quality checks in SQL** (`sql/04_quality_checks.sql`): gaps in time series, implausible jumps,
  value ranges, future dates, unmapped country codes. The jump threshold was calibrated on the real
  data: the first run flagged the 2009 Baltic crash and Türkiye's 2022 inflation, which are real.
- **Code mapping:** Eurostat uses `EL` for Greece, the ECB uses `GR`; `core.country.ecb_code` maps them.
- **Change detection:** the ECB rate series is stored only on days the rate changed (`LAG`).
- **Tests:** `pytest` unit tests for the parsers plus an end-to-end test that loads small synthetic
  fixtures into PostgreSQL and runs every analysis query. CI runs them on GitHub Actions with a
  PostgreSQL service container.

## Run it

Requirements: Python 3.11+, Docker (or any PostgreSQL 14+).

```bash
cp .env.example .env            # optional, defaults work with docker compose
docker compose up -d db         # PostgreSQL 16 on localhost:5432
pip install -r requirements.txt
python -m pipeline.run          # download + load + transform + quality checks (~20 s)
streamlit run dashboard/app.py  # http://localhost:8501
```

Run any analysis query directly:

```bash
psql postgresql://housing:housing@localhost:5432/housing -f analysis/02_rate_hike_impact.sql
```

Tests (use a scratch database, the test drops the schemas):

```bash
DATABASE_URL=postgresql://housing:housing@localhost:5432/housing_test pytest -q
```

## Project structure

```
pipeline/     extract.py (download), parsers.py (JSON-stat, SDMX CSV), load.py (COPY + SQL), run.py (CLI)
sql/          01_schema.sql, 02_transform.sql, 03_marts.sql, 04_quality_checks.sql
analysis/     7 analytical queries (window functions, CTEs, gaps-and-islands, statistics)
dashboard/    Streamlit app; every chart can show the SQL behind it
tests/        parser unit tests, end-to-end SQL tests, synthetic fixtures
```
