-- =====================================================================
-- 02_transform.sql
-- RAW -> CORE for one pipeline run.
-- The run to process is passed in as a session setting:
--     SET pipeline.run_id = '42';
-- Every statement is an UPSERT, so re-running a load never creates
-- duplicates and revised values (Eurostat revises often) overwrite old ones.
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. Countries: names come from the Eurostat label dimension
-- ---------------------------------------------------------------------
INSERT INTO core.country (geo, ecb_code, name, is_aggregate)
SELECT DISTINCT ON (geo)
       geo,
       CASE geo
           WHEN 'EL' THEN 'GR'           -- Greece: Eurostat EL, ECB GR
           WHEN 'EA' THEN 'U2'           -- euro area (changing composition)
           ELSE CASE WHEN length(geo) = 2 AND geo <> 'EU' THEN geo END
       END                              AS ecb_code,
       label                            AS name,
       (length(geo) > 2 OR geo IN ('EA', 'EU')) AS is_aggregate
FROM raw.geo_label
WHERE run_id = current_setting('pipeline.run_id')::bigint
ORDER BY geo, label
ON CONFLICT (geo) DO UPDATE
   SET name = EXCLUDED.name,
       ecb_code = EXCLUDED.ecb_code,
       is_aggregate = EXCLUDED.is_aggregate;

-- ---------------------------------------------------------------------
-- 2. House price index  ('2024-Q3' -> 2024-07-01)
-- ---------------------------------------------------------------------
INSERT INTO core.house_price_index (geo, quarter_start, hpi, is_provisional)
SELECT r.dims ->> 'geo',
       make_date(split_part(r.time_period, '-Q', 1)::int,
                 (split_part(r.time_period, '-Q', 2)::int - 1) * 3 + 1, 1),
       r.value,
       coalesce(r.status_flag, '') LIKE '%p%'
FROM raw.eurostat_observation r
JOIN core.country c ON c.geo = r.dims ->> 'geo'
WHERE r.run_id = current_setting('pipeline.run_id')::bigint
  AND r.dataset = 'prc_hpi_q'
  AND r.dims ->> 'unit' = 'I15_Q'
  AND r.dims ->> 'purchase' = 'TOTAL'
  AND r.value IS NOT NULL
ON CONFLICT (geo, quarter_start) DO UPDATE
   SET hpi = EXCLUDED.hpi,
       is_provisional = EXCLUDED.is_provisional;

-- ---------------------------------------------------------------------
-- 3. Consumer prices: all items + actual rentals  ('2024-07' -> 2024-07-01)
--    Since Feb 2026 Eurostat publishes HICP as prc_hicp_minr (ECOICOP ver. 2,
--    dimension "coicop18", all items = TOTAL). We store all items as CP00.
-- ---------------------------------------------------------------------
INSERT INTO core.consumer_price_index (geo, month_start, coicop, index_value)
SELECT r.dims ->> 'geo',
       to_date(r.time_period, 'YYYY-MM'),
       CASE coalesce(r.dims ->> 'coicop18', r.dims ->> 'coicop')
            WHEN 'TOTAL' THEN 'CP00' ELSE 'CP041' END,
       r.value
FROM raw.eurostat_observation r
JOIN core.country c ON c.geo = r.dims ->> 'geo'
WHERE r.run_id = current_setting('pipeline.run_id')::bigint
  AND r.dataset = 'prc_hicp_minr'
  AND r.dims ->> 'unit' = 'I15'
  AND coalesce(r.dims ->> 'coicop18', r.dims ->> 'coicop') IN ('TOTAL', 'CP00', 'CP041')
  AND r.value IS NOT NULL
ON CONFLICT (geo, coicop, month_start) DO UPDATE
   SET index_value = EXCLUDED.index_value;

-- ---------------------------------------------------------------------
-- 4. ECB policy rates.
--    The ECB publishes a value for every business day; we only keep the
--    days on which the rate actually changed (LAG over the daily series).
-- ---------------------------------------------------------------------
WITH daily AS (
    SELECT CASE WHEN series_key LIKE '%.MRR_FR.%' THEN 'MRO'
                WHEN series_key LIKE '%.DFR.%'    THEN 'DFR' END AS rate_type,
           time_period::date AS obs_date,
           value             AS rate_pct
    FROM raw.ecb_observation
    WHERE run_id = current_setting('pipeline.run_id')::bigint
      AND series_key LIKE 'FM.%'
      AND value IS NOT NULL
),
with_prev AS (
    SELECT *, LAG(rate_pct) OVER (PARTITION BY rate_type ORDER BY obs_date) AS prev_rate
    FROM daily
    WHERE rate_type IS NOT NULL
)
INSERT INTO core.policy_rate (rate_type, effective_date, rate_pct)
SELECT rate_type, obs_date, rate_pct
FROM with_prev
WHERE prev_rate IS NULL OR rate_pct <> prev_rate
ON CONFLICT (rate_type, effective_date) DO UPDATE
   SET rate_pct = EXCLUDED.rate_pct;

-- ---------------------------------------------------------------------
-- 5. Mortgage rates (ECB MIR statistics), mapped to Eurostat country codes
-- ---------------------------------------------------------------------
INSERT INTO core.mortgage_rate (geo, month_start, rate_pct)
SELECT c.geo,
       to_date(r.time_period, 'YYYY-MM'),
       r.value
FROM raw.ecb_observation r
JOIN core.country c ON c.ecb_code = r.ref_area
WHERE r.run_id = current_setting('pipeline.run_id')::bigint
  AND r.series_key LIKE 'MIR.%'
  AND r.value IS NOT NULL
ON CONFLICT (geo, month_start) DO UPDATE
   SET rate_pct = EXCLUDED.rate_pct;
