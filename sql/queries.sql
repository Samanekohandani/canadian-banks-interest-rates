-- Big Six banks and Bank of Canada rate decisions: the main questions in SQL (SQLite)
--
-- Database: data/banks.db, built by section 9 of the notebook from its results
-- Tables:
--   banks(ticker, bank)
--   rate_decisions(announcement_date, effective_date, policy_rate, change_bps, direction)
--   event_returns(announcement_date, effective_date, direction, change_bps, bank,
--                 event_return, week_return, tsx_event_return, tsx_week_return,
--                 excess_event, excess_week)          returns are decimals, 0.01 = 1%
--   dividends(bank, year, dividend, avg_price, dividend_yield_pct)
--
-- Each query starts with a "-- name:" line so the notebook can run them one by one.


-- name: 1. Average reaction by bank and decision type (GROUP BY)
SELECT b.ticker,
       e.bank,
       e.direction,
       COUNT(*)                            AS events,
       ROUND(AVG(e.week_return) * 100, 2)  AS avg_week_return_pct,
       ROUND(AVG(e.excess_week) * 100, 2)  AS avg_excess_vs_tsx_pct
FROM event_returns AS e
JOIN banks AS b ON b.bank = e.bank
GROUP BY b.ticker, e.bank, e.direction
ORDER BY e.direction DESC, avg_excess_vs_tsx_pct DESC;


-- name: 2. Do bigger rate moves get bigger reactions? (JOIN + CASE)
SELECT d.direction,
       CASE WHEN ABS(d.change_bps) >= 50 THEN '50 bps or more' ELSE '25 bps' END AS move_size,
       COUNT(DISTINCT d.announcement_date)  AS decisions,
       ROUND(AVG(e.week_return) * 100, 2)   AS avg_bank_week_return_pct,
       ROUND(AVG(e.excess_week) * 100, 2)   AS avg_excess_vs_tsx_pct
FROM rate_decisions AS d
JOIN event_returns AS e ON e.announcement_date = d.announcement_date
GROUP BY d.direction, move_size
ORDER BY d.direction DESC, move_size;


-- name: 3. Which bank is the most rate-sensitive? (CTE + RANK window function)
WITH by_direction AS (
    SELECT bank,
           AVG(CASE WHEN direction = 'Hike' THEN excess_week END) AS after_hikes,
           AVG(CASE WHEN direction = 'Cut'  THEN excess_week END) AS after_cuts
    FROM event_returns
    GROUP BY bank
)
SELECT bank,
       ROUND(after_hikes * 100, 2)                AS after_hikes_pct,
       ROUND(after_cuts * 100, 2)                 AS after_cuts_pct,
       ROUND((after_hikes - after_cuts) * 100, 2) AS hike_minus_cut_pp,
       RANK() OVER (ORDER BY ABS(after_hikes - after_cuts) DESC) AS sensitivity_rank
FROM by_direction
ORDER BY sensitivity_rank;


-- name: 4. Robustness: does the answer change without the March 2020 crash? (two CTEs + JOIN)
WITH all_events AS (
    SELECT bank, direction, AVG(excess_week) AS avg_excess
    FROM event_returns
    GROUP BY bank, direction
),
without_march_2020 AS (
    SELECT bank, direction, AVG(excess_week) AS avg_excess
    FROM event_returns
    WHERE announcement_date NOT BETWEEN '2020-03-01' AND '2020-03-31'
    GROUP BY bank, direction
)
SELECT a.bank,
       a.direction,
       ROUND(a.avg_excess * 100, 2)                  AS all_events_pct,
       ROUND(w.avg_excess * 100, 2)                  AS without_march_2020_pct,
       ROUND((w.avg_excess - a.avg_excess) * 100, 2) AS difference_pp
FROM all_events AS a
JOIN without_march_2020 AS w ON w.bank = a.bank AND w.direction = a.direction
ORDER BY a.direction DESC, ABS(w.avg_excess - a.avg_excess) DESC;


-- name: 5. How often did each bank beat the TSX? (temporary table)
DROP TABLE IF EXISTS temp.beat_market;
CREATE TEMP TABLE beat_market AS
SELECT bank,
       direction,
       announcement_date,
       CASE WHEN excess_week > 0 THEN 1 ELSE 0 END AS beat_tsx
FROM event_returns;
SELECT bank,
       direction,
       SUM(beat_tsx)                                AS times_beat_tsx,
       COUNT(*)                                     AS events,
       ROUND(100.0 * SUM(beat_tsx) / COUNT(*), 1)   AS hit_rate_pct
FROM beat_market
GROUP BY bank, direction
ORDER BY direction DESC, hit_rate_pct DESC;


-- name: 6. Dividend leaders in the last five full years (CTE + LAG and RANK window functions)
WITH yields AS (
    SELECT bank,
           year,
           dividend,
           dividend_yield_pct,
           LAG(dividend) OVER (PARTITION BY bank ORDER BY year) AS previous_dividend
    FROM dividends
    WHERE dividend_yield_pct IS NOT NULL
)
SELECT year,
       bank,
       ROUND(dividend_yield_pct, 2)                                         AS dividend_yield_pct,
       ROUND(100.0 * (dividend - previous_dividend) / previous_dividend, 1) AS dividend_growth_pct,
       RANK() OVER (PARTITION BY year ORDER BY dividend_yield_pct DESC)     AS yield_rank
FROM yields
WHERE year >= (SELECT MAX(year) - 4 FROM dividends)
ORDER BY year DESC, yield_rank;
