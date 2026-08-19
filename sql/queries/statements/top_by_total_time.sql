-- Biggest aggregate load: cheap+frequent and expensive queries both show up.
SELECT
    left(query, 120) AS query,
    calls,
    round(total_exec_time::numeric, 1) AS total_ms,
    round(mean_exec_time::numeric, 2) AS mean_ms,
    round(
        (100 * total_exec_time / nullif(sum(total_exec_time) OVER (), 0))::numeric,
        2
    ) AS pct_total_time,
    rows,
    round((rows::numeric / nullif(calls, 0)), 1) AS rows_per_call
FROM pg_stat_statements
WHERE query NOT ILIKE '%pg_stat_statements%'
ORDER BY total_exec_time DESC
LIMIT 20;
