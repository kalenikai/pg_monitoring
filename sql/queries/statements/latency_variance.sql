-- Queries with unstable latency (high stddev relative to mean).
SELECT
    left(query, 120) AS query,
    calls,
    round(mean_exec_time::numeric, 2) AS mean_ms,
    round(stddev_exec_time::numeric, 2) AS stddev_ms,
    round(min_exec_time::numeric, 2) AS min_ms,
    round(max_exec_time::numeric, 2) AS max_ms,
    round(
        (stddev_exec_time / nullif(mean_exec_time, 0))::numeric,
        2
    ) AS coeff_of_variation
FROM pg_stat_statements
WHERE calls >= 50
  AND mean_exec_time > 1
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY (stddev_exec_time / nullif(mean_exec_time, 0)) DESC NULLS LAST
LIMIT 20;
