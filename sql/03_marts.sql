-- =====================================================================
-- 03_marts.sql
-- Analysis-ready layer. One quarterly panel (country x quarter) that joins
-- every source, plus small views the dashboard reads directly.
-- Rebuilt on every pipeline run.
-- =====================================================================

DROP MATERIALIZED VIEW IF EXISTS mart.quarterly_panel CASCADE;

CREATE MATERIALIZED VIEW mart.quarterly_panel AS
WITH cpi_q AS (                 -- monthly CPI -> quarterly average
    SELECT geo,
           date_trunc('quarter', month_start)::date AS quarter_start,
           avg(index_value) FILTER (WHERE coicop = 'CP00')  AS cpi,
           avg(index_value) FILTER (WHERE coicop = 'CP041') AS rent_index
    FROM core.consumer_price_index
    GROUP BY 1, 2
),
mortgage_q AS (                 -- monthly mortgage rate -> quarterly average
    SELECT geo,
           date_trunc('quarter', month_start)::date AS quarter_start,
           avg(rate_pct) AS mortgage_rate_pct
    FROM core.mortgage_rate
    GROUP BY 1, 2
)
SELECT h.geo,
       c.name                                   AS country,
       c.is_aggregate,
       h.quarter_start,
       to_char(h.quarter_start, 'YYYY-"Q"Q')    AS quarter_label,
       h.hpi,
       h.is_provisional,
       -- growth rates with window functions
       round(100 * (h.hpi / LAG(h.hpi, 1) OVER w - 1), 2) AS hpi_qoq_pct,
       round(100 * (h.hpi / LAG(h.hpi, 4) OVER w - 1), 2) AS hpi_yoy_pct,
       round(q.cpi, 2)                          AS cpi,
       round(q.rent_index, 2)                   AS rent_index,
       -- inflation-adjusted house prices (2015 = 100)
       round(100 * h.hpi / NULLIF(q.cpi, 0), 2) AS real_hpi,
       -- price-to-rent index: >100 means prices rose faster than rents since 2015
       round(100 * h.hpi / NULLIF(q.rent_index, 0), 2) AS price_to_rent,
       round(m.mortgage_rate_pct, 2)            AS mortgage_rate_pct,
       pr.rate_pct                              AS ecb_deposit_rate_pct
FROM core.house_price_index h
JOIN core.country c         USING (geo)
LEFT JOIN cpi_q q           USING (geo, quarter_start)
LEFT JOIN mortgage_q m      USING (geo, quarter_start)
-- ECB deposit rate in force on the last day of the quarter
LEFT JOIN LATERAL (
    SELECT p.rate_pct
    FROM core.policy_rate p
    WHERE p.rate_type = 'DFR'
      AND p.effective_date <= (h.quarter_start + INTERVAL '3 months - 1 day')
    ORDER BY p.effective_date DESC
    LIMIT 1
) pr ON true
WINDOW w AS (PARTITION BY h.geo ORDER BY h.quarter_start);

CREATE UNIQUE INDEX ux_quarterly_panel ON mart.quarterly_panel (geo, quarter_start);

-- ---------------------------------------------------------------------
-- Latest snapshot per country (used for the dashboard KPI tiles).
-- Series that stopped over a year before the newest data are left out.
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.latest_snapshot AS
SELECT * FROM (
    SELECT DISTINCT ON (geo)
           geo, country, quarter_start, quarter_label, hpi, hpi_yoy_pct, real_hpi,
           price_to_rent, mortgage_rate_pct
    FROM mart.quarterly_panel
    WHERE NOT is_aggregate
    ORDER BY geo, quarter_start DESC
) t
WHERE quarter_start >= (SELECT max(quarter_start) FROM mart.quarterly_panel) - INTERVAL '1 year';

-- ---------------------------------------------------------------------
-- ECB rates as validity intervals (valid_from .. valid_to), for charts
-- ---------------------------------------------------------------------
CREATE OR REPLACE VIEW mart.policy_rate_steps AS
SELECT rate_type,
       effective_date                                   AS valid_from,
       COALESCE(LEAD(effective_date) OVER (PARTITION BY rate_type ORDER BY effective_date) - 1,
                current_date)                           AS valid_to,
       rate_pct
FROM core.policy_rate;
