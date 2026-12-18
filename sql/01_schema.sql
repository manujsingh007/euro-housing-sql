-- =====================================================================
-- 01_schema.sql
-- Three layers, a common warehouse pattern:
--   raw   : data exactly as downloaded (append-only, tagged by run)
--   core  : cleaned, typed, de-duplicated tables with keys
--   mart  : analysis-ready views the dashboard and queries read from
-- The script is idempotent: safe to run on every pipeline run.
-- =====================================================================

CREATE SCHEMA IF NOT EXISTS raw;
CREATE SCHEMA IF NOT EXISTS core;
CREATE SCHEMA IF NOT EXISTS mart;

-- ---------------------------------------------------------------------
-- Pipeline bookkeeping
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.pipeline_run (
    run_id       BIGSERIAL PRIMARY KEY,
    started_at   TIMESTAMPTZ NOT NULL DEFAULT now(),
    finished_at  TIMESTAMPTZ,
    status       TEXT NOT NULL DEFAULT 'running'
                 CHECK (status IN ('running', 'success', 'failed')),
    rows_loaded  INTEGER,
    message      TEXT
);

-- ---------------------------------------------------------------------
-- RAW layer: one generic long table per source
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS raw.eurostat_observation (
    run_id       BIGINT NOT NULL REFERENCES core.pipeline_run(run_id),
    dataset      TEXT   NOT NULL,          -- e.g. prc_hpi_q
    dims         JSONB  NOT NULL,          -- {"geo": "DE", "unit": "I15_Q", ...}
    time_period  TEXT   NOT NULL,          -- '2024-Q3' or '2024-07'
    value        NUMERIC,
    status_flag  TEXT,                     -- Eurostat flag, e.g. 'p' = provisional
    loaded_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_raw_eurostat_run ON raw.eurostat_observation (run_id, dataset);

CREATE TABLE IF NOT EXISTS raw.ecb_observation (
    run_id       BIGINT NOT NULL REFERENCES core.pipeline_run(run_id),
    series_key   TEXT   NOT NULL,          -- e.g. MIR.M.DE.B.A2C.AM.R.A.2250.EUR.N
    ref_area     TEXT,
    time_period  TEXT   NOT NULL,          -- '2024-07' or '2024-07-15'
    value        NUMERIC,
    loaded_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS ix_raw_ecb_run ON raw.ecb_observation (run_id);

CREATE TABLE IF NOT EXISTS raw.geo_label (
    run_id   BIGINT NOT NULL REFERENCES core.pipeline_run(run_id),
    geo      TEXT NOT NULL,
    label    TEXT NOT NULL
);

-- ---------------------------------------------------------------------
-- CORE layer
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS core.country (
    geo           TEXT PRIMARY KEY,        -- Eurostat code (EL = Greece)
    ecb_code      TEXT UNIQUE,             -- ECB uses GR for Greece, U2 for euro area
    name          TEXT NOT NULL,
    is_aggregate  BOOLEAN NOT NULL DEFAULT false
);

-- House price index, quarterly, 2015 = 100
CREATE TABLE IF NOT EXISTS core.house_price_index (
    geo            TEXT    NOT NULL REFERENCES core.country(geo),
    quarter_start  DATE    NOT NULL,
    hpi            NUMERIC(10,2) NOT NULL CHECK (hpi > 0),
    is_provisional BOOLEAN NOT NULL DEFAULT false,
    PRIMARY KEY (geo, quarter_start)
);

-- Consumer price indices, monthly, 2015 = 100
--   CP00  = all items (used to deflate house prices into real terms)
--   CP041 = actual rentals for housing (used for price-to-rent)
CREATE TABLE IF NOT EXISTS core.consumer_price_index (
    geo          TEXT NOT NULL REFERENCES core.country(geo),
    month_start  DATE NOT NULL,
    coicop       TEXT NOT NULL CHECK (coicop IN ('CP00', 'CP041')),
    index_value  NUMERIC(10,2) NOT NULL CHECK (index_value > 0),
    PRIMARY KEY (geo, coicop, month_start)
);

-- ECB key rates. Stored as change events (rate valid from effective_date)
CREATE TABLE IF NOT EXISTS core.policy_rate (
    rate_type       TEXT NOT NULL CHECK (rate_type IN ('MRO', 'DFR')),
    effective_date  DATE NOT NULL,
    rate_pct        NUMERIC(6,3) NOT NULL,
    PRIMARY KEY (rate_type, effective_date)
);

-- Interest rate on new mortgage loans to households, monthly, by country
CREATE TABLE IF NOT EXISTS core.mortgage_rate (
    geo          TEXT NOT NULL REFERENCES core.country(geo),
    month_start  DATE NOT NULL,
    rate_pct     NUMERIC(6,3) NOT NULL,
    PRIMARY KEY (geo, month_start)
);

-- Helpful indexes for time-range scans across all countries
CREATE INDEX IF NOT EXISTS ix_hpi_quarter ON core.house_price_index (quarter_start);
CREATE INDEX IF NOT EXISTS ix_mortgage_month ON core.mortgage_rate (month_start);
