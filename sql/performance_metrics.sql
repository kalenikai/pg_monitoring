-- PostgreSQL performance monitoring views.
--
-- Usage:
--   psql -d your_database -f sql/performance_metrics.sql
--
-- The views are created in the "monitoring" schema and use built-in PostgreSQL
-- statistics catalogs, so they do not require extensions.

BEGIN;

CREATE SCHEMA IF NOT EXISTS monitoring;

CREATE OR REPLACE VIEW monitoring.database_performance AS
SELECT
    datname AS database_name,
    numbackends AS active_connections,
    xact_commit,
    xact_rollback,
    CASE
        WHEN xact_commit + xact_rollback = 0 THEN NULL
        ELSE round(100 * xact_commit::numeric / (xact_commit + xact_rollback), 2)
    END AS transaction_commit_pct,
    blks_read,
    blks_hit,
    CASE
        WHEN blks_hit + blks_read = 0 THEN NULL
        ELSE round(100 * blks_hit::numeric / (blks_hit + blks_read), 2)
    END AS cache_hit_pct,
    tup_returned,
    tup_fetched,
    tup_inserted,
    tup_updated,
    tup_deleted,
    temp_files,
    pg_size_pretty(temp_bytes) AS temp_bytes,
    deadlocks,
    blk_read_time AS block_read_ms,
    blk_write_time AS block_write_ms,
    stats_reset
FROM pg_stat_database
WHERE datname IS NOT NULL;

COMMENT ON VIEW monitoring.database_performance IS
    'Database-level throughput, cache hit ratio, temporary file use, and deadlock counters from pg_stat_database.';

CREATE OR REPLACE VIEW monitoring.connection_activity AS
SELECT
    datname AS database_name,
    usename AS user_name,
    application_name,
    client_addr,
    state,
    wait_event_type,
    wait_event,
    count(*) AS connection_count,
    max(now() - query_start) FILTER (WHERE query_start IS NOT NULL) AS longest_query_age,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS longest_transaction_age
FROM pg_stat_activity
GROUP BY
    datname,
    usename,
    application_name,
    client_addr,
    state,
    wait_event_type,
    wait_event;

COMMENT ON VIEW monitoring.connection_activity IS
    'Connection counts grouped by database, user, application, state, and wait event.';

CREATE OR REPLACE VIEW monitoring.long_running_activity AS
SELECT
    pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    client_addr,
    state,
    wait_event_type,
    wait_event,
    now() - query_start AS query_age,
    now() - xact_start AS transaction_age,
    left(query, 2000) AS query
FROM pg_stat_activity
WHERE query_start IS NOT NULL
  AND state <> 'idle'
ORDER BY query_age DESC;

COMMENT ON VIEW monitoring.long_running_activity IS
    'Currently running or waiting sessions ordered by query age.';

CREATE OR REPLACE VIEW monitoring.table_health AS
SELECT
    schemaname AS schema_name,
    relname AS table_name,
    n_live_tup AS estimated_live_rows,
    n_dead_tup AS estimated_dead_rows,
    CASE
        WHEN n_live_tup + n_dead_tup = 0 THEN 0
        ELSE round(100 * n_dead_tup::numeric / (n_live_tup + n_dead_tup), 2)
    END AS dead_row_pct,
    seq_scan,
    seq_tup_read,
    idx_scan,
    idx_tup_fetch,
    n_tup_ins AS rows_inserted,
    n_tup_upd AS rows_updated,
    n_tup_del AS rows_deleted,
    n_tup_hot_upd AS hot_rows_updated,
    vacuum_count,
    autovacuum_count,
    analyze_count,
    autoanalyze_count,
    last_vacuum,
    last_autovacuum,
    last_analyze,
    last_autoanalyze,
    pg_size_pretty(pg_total_relation_size(relid)) AS total_size,
    pg_total_relation_size(relid) AS total_size_bytes
FROM pg_stat_user_tables
ORDER BY total_size_bytes DESC;

COMMENT ON VIEW monitoring.table_health IS
    'User-table row churn, dead tuple estimates, scan patterns, and vacuum/analyze history.';

CREATE OR REPLACE VIEW monitoring.index_usage AS
SELECT
    schemaname AS schema_name,
    relname AS table_name,
    indexrelname AS index_name,
    idx_scan,
    idx_tup_read,
    idx_tup_fetch,
    pg_size_pretty(pg_relation_size(indexrelid)) AS index_size,
    pg_relation_size(indexrelid) AS index_size_bytes,
    i.indisunique AS is_unique,
    i.indisprimary AS is_primary,
    idx_scan = 0 AND NOT i.indisunique AND NOT i.indisprimary AS is_unused_candidate
FROM pg_stat_user_indexes s
JOIN pg_index i ON i.indexrelid = s.indexrelid
ORDER BY index_size_bytes DESC;

COMMENT ON VIEW monitoring.index_usage IS
    'User-index scan counts, size, and a conservative unused-index candidate flag.';

CREATE OR REPLACE VIEW monitoring.wait_events AS
SELECT
    COALESCE(wait_event_type, 'CPU or not waiting') AS wait_event_type,
    COALESCE(wait_event, 'CPU or not waiting') AS wait_event,
    state,
    count(*) AS session_count
FROM pg_stat_activity
GROUP BY wait_event_type, wait_event, state
ORDER BY session_count DESC;

COMMENT ON VIEW monitoring.wait_events IS
    'Current session wait-event distribution from pg_stat_activity.';

CREATE OR REPLACE VIEW monitoring.lock_waits AS
SELECT
    blocked_activity.pid AS blocked_pid,
    blocked_activity.usename AS blocked_user,
    blocked_activity.application_name AS blocked_application,
    blocked_activity.client_addr AS blocked_client_addr,
    now() - blocked_activity.query_start AS blocked_query_age,
    blocked_locks.locktype,
    blocked_locks.mode AS blocked_mode,
    blocking_activity.pid AS blocking_pid,
    blocking_activity.usename AS blocking_user,
    blocking_activity.application_name AS blocking_application,
    blocking_activity.client_addr AS blocking_client_addr,
    now() - blocking_activity.query_start AS blocking_query_age,
    left(blocked_activity.query, 2000) AS blocked_query,
    left(blocking_activity.query, 2000) AS blocking_query
FROM pg_stat_activity blocked_activity
JOIN LATERAL unnest(pg_blocking_pids(blocked_activity.pid)) AS blockers(blocking_pid)
    ON true
JOIN pg_stat_activity blocking_activity
    ON blocking_activity.pid = blockers.blocking_pid
JOIN pg_locks blocked_locks
    ON blocked_locks.pid = blocked_activity.pid
WHERE NOT blocked_locks.granted
ORDER BY blocked_query_age DESC;

COMMENT ON VIEW monitoring.lock_waits IS
    'Blocked sessions matched to currently granted locks that may be blocking them.';

CREATE OR REPLACE VIEW monitoring.replication_status AS
SELECT
    pid,
    usename AS user_name,
    application_name,
    client_addr,
    state,
    sync_state,
    sent_lsn,
    write_lsn,
    flush_lsn,
    replay_lsn,
    pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn) AS replay_lag_bytes,
    write_lag,
    flush_lag,
    replay_lag
FROM pg_stat_replication
ORDER BY replay_lag_bytes DESC NULLS LAST;

COMMENT ON VIEW monitoring.replication_status IS
    'Streaming replication client state and lag from pg_stat_replication.';

COMMIT;
