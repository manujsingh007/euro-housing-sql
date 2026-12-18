-- ECB deposit rate cycles: when did each hiking / cutting phase start and end?
-- Concepts: LAG, running SUM over a change flag to number the cycles
WITH moves AS (
    SELECT effective_date, rate_pct,
           rate_pct - LAG(rate_pct) OVER (ORDER BY effective_date) AS change_pp
    FROM core.policy_rate
    WHERE rate_type = 'DFR'
),
directed AS (
    SELECT *, CASE WHEN change_pp > 0 THEN 'hiking' ELSE 'cutting' END AS direction
    FROM moves WHERE change_pp <> 0
),
with_prev AS (
    SELECT *, LAG(direction) OVER (ORDER BY effective_date) AS prev_direction
    FROM directed
),
numbered AS (                -- a new cycle starts whenever the direction flips
    SELECT *,
           SUM(CASE WHEN direction = prev_direction THEN 0 ELSE 1 END)
               OVER (ORDER BY effective_date) AS cycle_no
    FROM with_prev
)
SELECT cycle_no,
       direction,
       min(effective_date)                      AS first_move,
       max(effective_date)                      AS last_move,
       count(*)                                 AS decisions,
       sum(change_pp)                           AS total_change_pp,
       (array_agg(rate_pct ORDER BY effective_date DESC))[1] AS rate_after_cycle
FROM numbered
GROUP BY cycle_no, direction
ORDER BY cycle_no;
