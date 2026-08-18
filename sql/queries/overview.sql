-- Instance-level gauges: connection capacity, session states, and oldest work.
SELECT
    now() AS captured_at,
    current_setting('max_connections')::int AS max_connections,
    current_setting('superuser_reserved_connections')::int AS superuser_reserved,
    count(*) AS backends_total,
    count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    count(*) FILTER (WHERE state = 'idle in transaction (aborted)') AS idle_in_transaction_aborted,
    count(*) FILTER (WHERE state = 'active' AND wait_event_type IS NOT NULL) AS active_waiting,
    count(*) FILTER (WHERE wait_event_type = 'Lock') AS waiting_on_lock,
    count(*) FILTER (WHERE backend_type = 'autovacuum worker') AS autovacuum_workers,
    max(now() - query_start) FILTER (
        WHERE state = 'active' AND query_start IS NOT NULL
    ) AS longest_active_query,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS oldest_transaction,
    max(now() - state_change) FILTER (
        WHERE state = 'idle in transaction'
    ) AS longest_idle_in_transaction,
    round(
        100.0 * count(*) FILTER (WHERE backend_type = 'client backend')
            / NULLIF(current_setting('max_connections')::int, 0),
        2
    ) AS client_connection_pct
FROM pg_stat_activity;
