-- What was the longest run of consecutive quarterly price falls per country?
-- Classic "gaps and islands" problem.
-- Concepts: ROW_NUMBER difference trick to label islands, GROUP BY island
WITH flagged AS (
    SELECT geo, country, quarter_start, hpi_qoq_pct,
           ROW_NUMBER() OVER (PARTITION BY geo ORDER BY quarter_start)
         - ROW_NUMBER() OVER (PARTITION BY geo, (hpi_qoq_pct < 0) ORDER BY quarter_start) AS island
    FROM mart.quarterly_panel
    WHERE NOT is_aggregate AND hpi_qoq_pct IS NOT NULL
),
streaks AS (
    SELECT geo, country, island,
           min(quarter_start) AS start_q,
           max(quarter_start) AS end_q,
           count(*)           AS quarters,
           round(sum(hpi_qoq_pct), 1) AS approx_total_change_pct
    FROM flagged
    WHERE hpi_qoq_pct < 0
    GROUP BY geo, country, island
)
SELECT DISTINCT ON (geo)
       country,
       to_char(start_q, 'YYYY-"Q"Q') AS streak_start,
       to_char(end_q,   'YYYY-"Q"Q') AS streak_end,
       quarters                      AS consecutive_falling_quarters,
       approx_total_change_pct
FROM streaks
ORDER BY geo, quarters DESC, start_q DESC;
