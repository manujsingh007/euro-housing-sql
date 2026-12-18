-- Which countries had the fastest house price growth over the last year?
-- Countries whose series stopped more than a year before the newest data
-- (e.g. the UK after Brexit) are left out, so the ranking compares like with like.
-- Concepts: DISTINCT ON, window functions (RANK, PERCENT_RANK), CTEs
WITH latest AS (
    SELECT DISTINCT ON (geo)
           geo, country, quarter_start, quarter_label, hpi, hpi_yoy_pct, real_hpi, price_to_rent
    FROM mart.quarterly_panel
    WHERE NOT is_aggregate
      AND hpi_yoy_pct IS NOT NULL
    ORDER BY geo, quarter_start DESC
),
current_only AS (
    SELECT * FROM latest
    WHERE quarter_start >= (SELECT max(quarter_start) FROM mart.quarterly_panel) - INTERVAL '1 year'
)
SELECT RANK() OVER (ORDER BY hpi_yoy_pct DESC)                   AS rank,
       country,
       quarter_label                                             AS latest_quarter,
       hpi_yoy_pct                                               AS yoy_growth_pct,
       round(100 * PERCENT_RANK() OVER (ORDER BY hpi_yoy_pct))::int AS percentile,
       hpi                                                       AS nominal_index_2015_100,
       real_hpi                                                  AS real_index_2015_100
FROM current_only
ORDER BY rank;
