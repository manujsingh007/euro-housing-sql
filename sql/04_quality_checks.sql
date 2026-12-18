-- =====================================================================
-- 04_quality_checks.sql
-- Data quality tests. Each row is one check; failed_rows must be 0.
-- The pipeline marks the run as failed if any check with
-- severity = 'error' fails, and prints warnings for the rest.
-- =====================================================================

CREATE OR REPLACE VIEW mart.quality_checks AS

-- 1. Every country should have a continuous quarterly HPI series (no gaps)
SELECT 'hpi_no_gaps' AS check_name, 'warning' AS severity, count(*) AS failed_rows
FROM (
    SELECT quarter_start,
           LAG(quarter_start) OVER (PARTITION BY geo ORDER BY quarter_start) AS prev_q
    FROM core.house_price_index
) t
WHERE prev_q IS NOT NULL AND quarter_start <> prev_q + INTERVAL '3 months'

UNION ALL
-- 2. Implausible quarter-on-quarter jumps point to a unit/parsing error.
--    Threshold calibrated on the real data: genuine extremes are the Baltic
--    crash in 2009 (Estonia -21.5% in one quarter) and Turkey's inflation
--    in 2022 (+37%), so anything above 50% is treated as broken data.
SELECT 'hpi_no_extreme_jumps', 'error', count(*)
FROM mart.quarterly_panel
WHERE abs(hpi_qoq_pct) > 50

UNION ALL
-- 3. Interest rates must be within a sane range
SELECT 'mortgage_rate_in_range', 'error', count(*)
FROM core.mortgage_rate
WHERE rate_pct NOT BETWEEN -1 AND 25

UNION ALL
SELECT 'policy_rate_in_range', 'error', count(*)
FROM core.policy_rate
WHERE rate_pct NOT BETWEEN -1 AND 10

UNION ALL
-- 4. No data from the future
SELECT 'no_future_dates', 'error', count(*)
FROM core.house_price_index
WHERE quarter_start > current_date

UNION ALL
-- 5. Core tables must not be empty
SELECT 'core_tables_not_empty', 'error',
       (CASE WHEN (SELECT count(*) FROM core.house_price_index)    = 0 THEN 1 ELSE 0 END
      + CASE WHEN (SELECT count(*) FROM core.consumer_price_index) = 0 THEN 1 ELSE 0 END
      + CASE WHEN (SELECT count(*) FROM core.policy_rate)          = 0 THEN 1 ELSE 0 END
      + CASE WHEN (SELECT count(*) FROM core.mortgage_rate)        = 0 THEN 1 ELSE 0 END)

UNION ALL
-- 6. Mortgage rates that could not be matched to a country (ECB code mapping)
SELECT 'mortgage_rates_mapped', 'warning', count(DISTINCT r.ref_area)
FROM raw.ecb_observation r
LEFT JOIN core.country c ON c.ecb_code = r.ref_area
WHERE r.series_key LIKE 'MIR.%'
  AND r.run_id = (SELECT max(run_id) FROM core.pipeline_run)
  AND c.geo IS NULL;
