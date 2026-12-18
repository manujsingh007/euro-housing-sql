-- Buying vs renting: how has the monthly mortgage payment on a typical home
-- changed compared with rents?
-- Payment index = annuity payment for a loan proportional to the house price
-- index, at that quarter's mortgage rate, 25-year term. Rebased so 2015 = 100
-- (falls back to the first available quarter if a country has no 2015 data).
-- Concepts: math in SQL (annuity formula), rebasing with windowed AVG ... FILTER
WITH payments AS (
    SELECT geo, country, quarter_start, quarter_label, rent_index, mortgage_rate_pct,
           hpi * (mortgage_rate_pct / 1200)
               / (1 - power(1 + mortgage_rate_pct / 1200, -300)) AS payment_raw
    FROM mart.quarterly_panel
    WHERE NOT is_aggregate
      AND mortgage_rate_pct > 0
      AND rent_index IS NOT NULL
),
rebased AS (
    SELECT *,
           100 * payment_raw / COALESCE(
               AVG(payment_raw) FILTER (WHERE extract(year FROM quarter_start) = 2015)
                   OVER (PARTITION BY geo),
               FIRST_VALUE(payment_raw) OVER (PARTITION BY geo ORDER BY quarter_start)
           ) AS payment_index
    FROM payments
)
SELECT geo, country, quarter_start, quarter_label,
       round(mortgage_rate_pct, 2)        AS mortgage_rate_pct,
       round(payment_index, 1)            AS mortgage_payment_index,
       round(rent_index, 1)               AS rent_index,
       round(payment_index / rent_index * 100, 1) AS buy_vs_rent_ratio
FROM rebased
ORDER BY geo, quarter_start;
