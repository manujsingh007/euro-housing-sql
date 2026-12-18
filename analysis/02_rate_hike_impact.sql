-- How much did house prices fall after the ECB started raising rates in 2022,
-- and have they recovered since?
-- Peak = highest price between one year before the first hike and the first cut.
-- Trough = lowest price after that peak.
-- Concepts: CTE chain, LAG to detect rate moves, ROW_NUMBER for "top 1 per group"
WITH dfr AS (
    SELECT effective_date, rate_pct,
           rate_pct - LAG(rate_pct) OVER (ORDER BY effective_date) AS change_pp
    FROM core.policy_rate
    WHERE rate_type = 'DFR'
),
cycle AS (                                  -- first hike after 2021 and the first cut after it
    SELECT h.first_hike,
           (SELECT min(effective_date) FROM dfr
             WHERE change_pp < 0 AND effective_date > h.first_hike) AS first_cut
    FROM (SELECT min(effective_date) AS first_hike FROM dfr
          WHERE effective_date >= DATE '2022-01-01' AND change_pp > 0) h
),
panel AS (
    SELECT p.* FROM mart.quarterly_panel p WHERE NOT p.is_aggregate
),
peak AS (
    SELECT geo, quarter_start AS peak_q, hpi AS peak_hpi, real_hpi AS peak_real
    FROM (SELECT p.*, ROW_NUMBER() OVER (PARTITION BY p.geo ORDER BY p.hpi DESC) AS rn
          FROM panel p, cycle c
          WHERE p.quarter_start BETWEEN c.first_hike - INTERVAL '1 year' AND c.first_cut) t
    WHERE rn = 1
),
trough AS (
    SELECT geo, quarter_start AS trough_q, hpi AS trough_hpi
    FROM (SELECT p.*, ROW_NUMBER() OVER (PARTITION BY p.geo ORDER BY p.hpi ASC) AS rn
          FROM panel p JOIN peak pk USING (geo)
          WHERE p.quarter_start >= pk.peak_q) t
    WHERE rn = 1
),
latest AS (
    SELECT DISTINCT ON (geo) geo, country, quarter_start, hpi, real_hpi
    FROM panel ORDER BY geo, quarter_start DESC
)
SELECT l.country,
       to_char(pk.peak_q,   'YYYY-"Q"Q')                  AS peak_quarter,
       to_char(tr.trough_q, 'YYYY-"Q"Q')                  AS trough_quarter,
       round(100 * (tr.trough_hpi / pk.peak_hpi - 1), 1)  AS peak_to_trough_pct,
       round(100 * (l.hpi / pk.peak_hpi - 1), 1)          AS peak_to_latest_pct,
       round(100 * (l.real_hpi / pk.peak_real - 1), 1)    AS real_peak_to_latest_pct,
       CASE WHEN tr.trough_hpi = pk.peak_hpi      THEN 'no fall'
            WHEN l.hpi >= pk.peak_hpi             THEN 'fully recovered'
            WHEN tr.trough_q = l.quarter_start    THEN 'still falling'
            ELSE 'recovering' END                        AS status
FROM latest l
JOIN peak pk   USING (geo)
JOIN trough tr USING (geo)
ORDER BY peak_to_trough_pct;
