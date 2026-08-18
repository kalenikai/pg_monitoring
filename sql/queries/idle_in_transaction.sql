-- Open transactions that are not running a statement.
-- These hold locks, pin xmin, and can block autovacuum.
SELECT
    pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    client_addr,
    state,
    now() - xact_start AS transaction_age,
    now() - state_change AS idle_age,
    now() - query_start AS time_since_last_query,
    left(query, 2000) AS last_query
FROM pg_stat_activity
WHERE state IN ('idle in transaction', 'idle in transaction (aborted)')
  AND now() - state_change > interval '5 seconds'
ORDER BY transaction_age DESC NULLS LAST;
