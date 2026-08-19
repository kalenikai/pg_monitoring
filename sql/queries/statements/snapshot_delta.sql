-- Compare the two most recent snapshots (requires monitoring schema + two captures).
SELECT
    left(query, 120) AS query,
    database_name,
    delta_calls,
    delta_exec_ms,
    calls_per_sec,
    exec_ms_per_sec,
    delta_shared_blks_read,
    delta_temp_blks_written,
    delta_wal_bytes
FROM monitoring.statements_snapshot_delta
ORDER BY delta_exec_ms DESC
LIMIT 20;
