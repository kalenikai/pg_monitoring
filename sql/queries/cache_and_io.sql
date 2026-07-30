-- Buffer cache efficiency and temp I/O pressure.
SELECT
  left(query, 100) AS query,
  calls,
  round(total_exec_time::numeric, 1) AS total_ms,
  shared_blks_hit,
  shared_blks_read,
  round(
    (100.0 * shared_blks_hit / nullif(shared_blks_hit + shared_blks_read, 0))::numeric,
    2
  ) AS shared_hit_pct,
  temp_blks_read,
  temp_blks_written,
  local_blks_read,
  local_blks_written
FROM pg_stat_statements
WHERE (shared_blks_read + temp_blks_read + temp_blks_written) > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY shared_blks_read DESC, temp_blks_written DESC
LIMIT 20;
