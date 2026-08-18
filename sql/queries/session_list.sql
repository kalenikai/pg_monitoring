-- Full live session list, excluding the caller. Truncates query text.
SELECT
    pid,
    leader_pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    client_addr,
    backend_type,
    state,
    wait_event_type,
    wait_event,
    now() - backend_start AS backend_age,
    now() - xact_start AS transaction_age,
    now() - query_start AS query_age,
    now() - state_change AS state_age,
    left(query, 2000) AS query
FROM pg_stat_activity
WHERE pid <> pg_backend_pid()
ORDER BY
    CASE state
        WHEN 'active' THEN 0
        WHEN 'idle in transaction' THEN 1
        WHEN 'idle in transaction (aborted)' THEN 2
        ELSE 3
    END,
    query_age DESC NULLS LAST;
