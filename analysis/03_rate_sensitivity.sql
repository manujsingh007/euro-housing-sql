-- How strongly do house prices react to mortgage rates, and with what delay?
-- For each country we correlate the yearly change in the mortgage rate with
-- house price growth 0 to 6 quarters later and keep the strongest lag.
-- Concepts: generate_series, self-join on shifted dates, corr()/regr_slope(),
--           DISTINCT ON to pick the best row per group
WITH rate_change AS (
    SELECT geo, quarter_start,
           mortgage_rate_pct - LAG(mortgage_rate_pct, 4)
               OVER (PARTITION BY geo ORDER BY quarter_start) AS rate_change_pp
    FROM mart.quarterly_panel
    WHERE NOT is_aggregate
),
pairs AS (
    SELECT r.geo, lag_q.n AS lag_quarters, r.rate_change_pp, p.hpi_yoy_pct
    FROM rate_change r
    CROSS JOIN generate_series(0, 6) AS lag_q(n)
    JOIN mart.quarterly_panel p
      ON p.geo = r.geo
     AND p.quarter_start = r.quarter_start + make_interval(months => 3 * lag_q.n)
    WHERE r.rate_change_pp IS NOT NULL AND p.hpi_yoy_pct IS NOT NULL
),
stats AS (
    SELECT geo, lag_quarters,
           count(*)                                    AS n_obs,
           round(corr(hpi_yoy_pct, rate_change_pp)::numeric, 2)        AS correlation,
           round(regr_slope(hpi_yoy_pct, rate_change_pp)::numeric, 2)  AS pct_growth_per_1pp_rate
    FROM pairs
    GROUP BY geo, lag_quarters
    HAVING count(*) >= 12
)
SELECT DISTINCT ON (s.geo)
       c.name AS country,
       s.lag_quarters        AS strongest_lag_quarters,
       s.correlation,
       s.pct_growth_per_1pp_rate,
       s.n_obs
FROM stats s
JOIN core.country c USING (geo)
ORDER BY s.geo, s.correlation ASC NULLS LAST;   -- most negative = strongest dampening effect
