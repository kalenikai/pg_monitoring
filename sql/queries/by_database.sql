-- Roll up execution time and calls per database.
SELECT
  d.datname AS database,
  count(*) AS statement_shapes,
  sum(s.calls) AS calls,
  round(sum(s.total_exec_time)::numeric, 1) AS total_ms,
  round(avg(s.mean_exec_time)::numeric, 2) AS avg_mean_ms
FROM pg_stat_statements s
JOIN pg_database d ON d.oid = s.dbid
GROUP BY d.datname
ORDER BY sum(s.total_exec_time) DESC;
