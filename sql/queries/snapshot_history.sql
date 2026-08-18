-- Recent overview samples from monitoring.capture_activity_snapshot().
SELECT
    captured_at,
    client_backends,
    active,
    idle,
    idle_in_transaction,
    active_waiting,
    waiting_on_lock,
    round(longest_active_query_seconds::numeric, 2) AS longest_active_query_seconds,
    round(oldest_transaction_seconds::numeric, 2) AS oldest_transaction_seconds,
    round(longest_idle_in_transaction_seconds::numeric, 2) AS longest_idle_in_transaction_seconds,
    client_connection_pct
FROM monitoring.activity_snapshot
ORDER BY captured_at DESC
LIMIT 50;
