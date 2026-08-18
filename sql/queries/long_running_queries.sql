-- Non-idle sessions ordered by query age.
-- Raise the interval filter during incidents (default: 5 seconds).
SELECT
    pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    client_addr,
    backend_type,
    state,
    wait_event_type,
    wait_event,
    now() - query_start AS query_age,
    now() - xact_start AS transaction_age,
    left(query, 2000) AS query
FROM pg_stat_activity
WHERE state IS DISTINCT FROM 'idle'
  AND query_start IS NOT NULL
  AND now() - query_start > interval '5 seconds'
  AND pid <> pg_backend_pid()
ORDER BY query_age DESC;
