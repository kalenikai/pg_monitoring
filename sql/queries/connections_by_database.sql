-- Per-database client and total backend counts.
SELECT
    COALESCE(datname, '[none]') AS database_name,
    count(*) AS backends_total,
    count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    count(*) FILTER (WHERE wait_event_type = 'Lock') AS waiting_on_lock,
    max(now() - query_start) FILTER (
        WHERE state = 'active' AND query_start IS NOT NULL
    ) AS longest_active_query,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS oldest_transaction
FROM pg_stat_activity
GROUP BY COALESCE(datname, '[none]')
ORDER BY client_backends DESC, backends_total DESC;
