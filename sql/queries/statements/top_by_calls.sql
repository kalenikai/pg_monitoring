-- Hottest query shapes — useful for spotting N+1 / chatty app patterns.
SELECT
    left(query, 120) AS query,
    calls,
    round(mean_exec_time::numeric, 3) AS mean_ms,
    round(total_exec_time::numeric, 1) AS total_ms,
    round((rows::numeric / nullif(calls, 0)), 2) AS rows_per_call
FROM pg_stat_statements
WHERE query NOT ILIKE '%pg_stat_statements%'
ORDER BY calls DESC
LIMIT 20;
