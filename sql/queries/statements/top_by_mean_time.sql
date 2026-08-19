-- Slowest average queries (filters one-off noise).
SELECT
    left(query, 120) AS query,
    calls,
    round(mean_exec_time::numeric, 2) AS mean_ms,
    round(min_exec_time::numeric, 2) AS min_ms,
    round(max_exec_time::numeric, 2) AS max_ms,
    round(stddev_exec_time::numeric, 2) AS stddev_ms,
    round(total_exec_time::numeric, 1) AS total_ms,
    round((rows::numeric / nullif(calls, 0)), 1) AS rows_per_call
FROM pg_stat_statements
WHERE calls >= 10
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY mean_exec_time DESC
LIMIT 20;
