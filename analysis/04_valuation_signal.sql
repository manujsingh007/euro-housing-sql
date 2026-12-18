-- Are houses expensive relative to rents compared with each country's own history?
-- z-score of the price-to-rent ratio against its long-run mean.
-- Concepts: window aggregates over the whole partition (AVG/STDDEV OVER),
--           FILTER, CASE bucketing
WITH stats AS (
    SELECT geo, country, quarter_start, quarter_label, price_to_rent,
           AVG(price_to_rent)    OVER (PARTITION BY geo) AS long_run_avg,
           STDDEV(price_to_rent) OVER (PARTITION BY geo) AS long_run_sd,
           COUNT(price_to_rent)  OVER (PARTITION BY geo) AS n_quarters
    FROM mart.quarterly_panel
    WHERE NOT is_aggregate AND price_to_rent IS NOT NULL
)
SELECT DISTINCT ON (geo)
       country,
       quarter_label                                            AS latest_quarter,
       price_to_rent,
       round(long_run_avg, 1)                                   AS long_run_avg,
       round((price_to_rent - long_run_avg) / NULLIF(long_run_sd, 0), 2) AS z_score,
       CASE WHEN (price_to_rent - long_run_avg) / NULLIF(long_run_sd, 0) >  1 THEN 'expensive vs history'
            WHEN (price_to_rent - long_run_avg) / NULLIF(long_run_sd, 0) < -1 THEN 'cheap vs history'
            ELSE 'normal range' END                             AS signal
FROM stats
WHERE n_quarters >= 20
ORDER BY geo, quarter_start DESC;
