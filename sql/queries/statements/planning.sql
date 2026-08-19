-- Planning-time heavy statements (enable pg_stat_statements.track_planning).
SELECT
    left(query, 120) AS query,
    plans,
    calls,
    round(total_plan_time::numeric, 2) AS total_plan_ms,
    round(mean_plan_time::numeric, 2) AS mean_plan_ms,
    round(max_plan_time::numeric, 2) AS max_plan_ms,
    round(total_exec_time::numeric, 1) AS total_exec_ms,
    round(mean_exec_time::numeric, 2) AS mean_exec_ms
FROM pg_stat_statements
WHERE plans > 0
  AND total_plan_time > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY total_plan_time DESC
LIMIT 20;
