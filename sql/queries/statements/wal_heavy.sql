-- WAL-heavy statements. Identifies write amplification.
SELECT
    left(query, 120) AS query,
    calls,
    round(total_exec_time::numeric, 1) AS total_ms,
    wal_records,
    wal_fpi,
    pg_size_pretty(wal_bytes::bigint) AS wal_bytes,
    round((wal_bytes::numeric / nullif(calls, 0)), 0) AS wal_bytes_per_call
FROM pg_stat_statements
WHERE wal_bytes > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY wal_bytes DESC
LIMIT 20;
