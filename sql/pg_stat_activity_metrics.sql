-- Live session metrics from pg_stat_activity.
--
-- Usage:
--   psql -d your_database -f sql/pg_stat_activity_metrics.sql
--
-- Compatible with PostgreSQL 13+. No extensions required.
-- Query text is truncated. Grant pg_monitor so a monitoring role can
-- see other backends' queries and wait events.

BEGIN;

CREATE SCHEMA IF NOT EXISTS monitoring;

CREATE OR REPLACE VIEW monitoring.activity_overview AS
SELECT
    now() AS captured_at,
    current_setting('max_connections')::int AS max_connections,
    current_setting('superuser_reserved_connections')::int AS superuser_reserved_connections,
    current_setting('max_connections')::int
        - current_setting('superuser_reserved_connections')::int AS non_superuser_connection_limit,
    count(*) AS backends_total,
    count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
    count(*) FILTER (WHERE backend_type = 'parallel worker') AS parallel_workers,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    count(*) FILTER (WHERE state = 'idle in transaction (aborted)') AS idle_in_transaction_aborted,
    count(*) FILTER (WHERE state = 'fastpath function call') AS fastpath_function_call,
    count(*) FILTER (WHERE state IS NULL) AS background_or_untracked,
    count(*) FILTER (WHERE state = 'active' AND wait_event_type IS NOT NULL) AS active_waiting,
    count(*) FILTER (WHERE wait_event_type = 'Lock') AS waiting_on_lock,
    count(*) FILTER (WHERE backend_type = 'autovacuum worker') AS autovacuum_workers,
    count(*) FILTER (WHERE backend_type = 'walsender') AS walsenders,
    max(now() - query_start) FILTER (
        WHERE state = 'active' AND query_start IS NOT NULL
    ) AS longest_active_query,
    max(now() - xact_start) FILTER (
        WHERE xact_start IS NOT NULL
    ) AS oldest_transaction,
    max(now() - state_change) FILTER (
        WHERE state = 'idle in transaction'
    ) AS longest_idle_in_transaction,
    max(now() - backend_start) FILTER (
        WHERE backend_type = 'client backend'
    ) AS oldest_client_backend,
    round(
        100.0 * count(*) FILTER (WHERE backend_type = 'client backend')
            / NULLIF(current_setting('max_connections')::int, 0),
        2
    ) AS client_connection_pct,
    round(
        100.0 * count(*) FILTER (WHERE backend_type = 'client backend')
            / NULLIF(
                current_setting('max_connections')::int
                    - current_setting('superuser_reserved_connections')::int,
                0
            ),
        2
    ) AS non_superuser_connection_pct
FROM pg_stat_activity;

COMMENT ON VIEW monitoring.activity_overview IS
    'Instance-level connection, state, wait, and age gauges from pg_stat_activity.';

CREATE OR REPLACE VIEW monitoring.activity_by_state AS
SELECT
    COALESCE(state, 'background') AS state,
    count(*) AS session_count,
    max(now() - query_start) FILTER (WHERE query_start IS NOT NULL) AS longest_query_age,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS longest_transaction_age,
    max(now() - state_change) FILTER (WHERE state_change IS NOT NULL) AS longest_state_age,
    max(now() - backend_start) AS oldest_backend_age
FROM pg_stat_activity
GROUP BY COALESCE(state, 'background');

COMMENT ON VIEW monitoring.activity_by_state IS
    'Session counts and oldest ages grouped by pg_stat_activity.state.';

CREATE OR REPLACE VIEW monitoring.activity_by_database AS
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
GROUP BY COALESCE(datname, '[none]');

COMMENT ON VIEW monitoring.activity_by_database IS
    'Per-database connection counts, lock waits, and oldest query/transaction ages.';

CREATE OR REPLACE VIEW monitoring.activity_by_user AS
SELECT
    COALESCE(usename, '[none]') AS user_name,
    count(*) AS session_count,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    max(now() - query_start) FILTER (
        WHERE state = 'active' AND query_start IS NOT NULL
    ) AS longest_active_query,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS oldest_transaction
FROM pg_stat_activity
WHERE backend_type = 'client backend'
GROUP BY COALESCE(usename, '[none]');

COMMENT ON VIEW monitoring.activity_by_user IS
    'Client-backend counts and ages grouped by database user.';

CREATE OR REPLACE VIEW monitoring.activity_by_application AS
SELECT
    COALESCE(NULLIF(application_name, ''), '[unnamed]') AS application_name,
    count(*) AS session_count,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    max(now() - query_start) FILTER (
        WHERE state = 'active' AND query_start IS NOT NULL
    ) AS longest_active_query,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS oldest_transaction
FROM pg_stat_activity
WHERE backend_type = 'client backend'
GROUP BY COALESCE(NULLIF(application_name, ''), '[unnamed]');

COMMENT ON VIEW monitoring.activity_by_application IS
    'Client-backend counts and ages grouped by application_name.';

CREATE OR REPLACE VIEW monitoring.activity_by_backend_type AS
SELECT
    backend_type,
    count(*) AS session_count,
    count(*) FILTER (WHERE wait_event_type IS NOT NULL) AS waiting,
    max(now() - backend_start) AS oldest_backend_age
FROM pg_stat_activity
GROUP BY backend_type;

COMMENT ON VIEW monitoring.activity_by_backend_type IS
    'Backend process counts by backend_type, including autovacuum and WAL senders.';

CREATE OR REPLACE VIEW monitoring.activity_wait_events AS
SELECT
    COALESCE(wait_event_type, 'CPU or not waiting') AS wait_event_type,
    COALESCE(wait_event, 'CPU or not waiting') AS wait_event,
    COALESCE(state, 'background') AS state,
    backend_type,
    count(*) AS session_count,
    max(now() - query_start) FILTER (WHERE query_start IS NOT NULL) AS longest_query_age,
    max(now() - state_change) FILTER (WHERE state_change IS NOT NULL) AS longest_wait_or_state_age
FROM pg_stat_activity
GROUP BY
    COALESCE(wait_event_type, 'CPU or not waiting'),
    COALESCE(wait_event, 'CPU or not waiting'),
    COALESCE(state, 'background'),
    backend_type;

COMMENT ON VIEW monitoring.activity_wait_events IS
    'Current wait-event distribution from pg_stat_activity.';

CREATE OR REPLACE VIEW monitoring.activity_sessions AS
SELECT
    pid,
    leader_pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    client_addr,
    client_port,
    backend_type,
    state,
    wait_event_type,
    wait_event,
    backend_xid,
    backend_xmin,
    backend_start,
    xact_start,
    query_start,
    state_change,
    now() - backend_start AS backend_age,
    now() - xact_start AS transaction_age,
    now() - query_start AS query_age,
    now() - state_change AS state_age,
    left(query, 2000) AS query
FROM pg_stat_activity
WHERE pid <> pg_backend_pid();

COMMENT ON VIEW monitoring.activity_sessions IS
    'One row per backend (except the caller) with ages and truncated query text.';

CREATE OR REPLACE VIEW monitoring.long_running_queries AS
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
WHERE state <> 'idle'
  AND query_start IS NOT NULL
  AND pid <> pg_backend_pid()
ORDER BY query_age DESC NULLS LAST;

COMMENT ON VIEW monitoring.long_running_queries IS
    'Non-idle sessions ordered by query age. Filter further by query_age in the caller.';

CREATE OR REPLACE VIEW monitoring.idle_in_transaction AS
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
ORDER BY transaction_age DESC NULLS LAST;

COMMENT ON VIEW monitoring.idle_in_transaction IS
    'Open transactions that are not running a statement. These hold locks and delay vacuum.';

CREATE OR REPLACE VIEW monitoring.blocking_activity AS
SELECT
    blocked.pid AS blocked_pid,
    blocked.datname AS blocked_database,
    blocked.usename AS blocked_user,
    blocked.application_name AS blocked_application,
    blocked.wait_event_type AS blocked_wait_event_type,
    blocked.wait_event AS blocked_wait_event,
    now() - blocked.query_start AS blocked_query_age,
    now() - blocked.xact_start AS blocked_transaction_age,
    left(blocked.query, 2000) AS blocked_query,
    blocker.pid AS blocking_pid,
    blocker.usename AS blocking_user,
    blocker.application_name AS blocking_application,
    blocker.state AS blocking_state,
    blocker.wait_event_type AS blocking_wait_event_type,
    blocker.wait_event AS blocking_wait_event,
    now() - blocker.query_start AS blocking_query_age,
    now() - blocker.xact_start AS blocking_transaction_age,
    left(blocker.query, 2000) AS blocking_query
FROM pg_stat_activity blocked
JOIN LATERAL unnest(pg_blocking_pids(blocked.pid)) AS blocker_pid(pid)
    ON true
JOIN pg_stat_activity blocker
    ON blocker.pid = blocker_pid.pid
ORDER BY blocked_query_age DESC NULLS LAST;

COMMENT ON VIEW monitoring.blocking_activity IS
    'Blocked sessions matched to blocking PIDs via pg_blocking_pids().';

CREATE OR REPLACE VIEW monitoring.vacuum_horizon AS
SELECT
    pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    backend_type,
    state,
    backend_xid,
    backend_xmin,
    age(backend_xmin) AS xmin_age,
    now() - xact_start AS transaction_age,
    now() - backend_start AS backend_age,
    left(query, 2000) AS query
FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL
   OR backend_xid IS NOT NULL
ORDER BY age(backend_xmin) DESC NULLS LAST, transaction_age DESC NULLS LAST;

COMMENT ON VIEW monitoring.vacuum_horizon IS
    'Backends whose xid/xmin can hold back VACUUM and freeze progress.';

CREATE OR REPLACE VIEW monitoring.activity_gauges AS
WITH overview AS (
    SELECT * FROM monitoring.activity_overview
),
labeled_states AS (
    SELECT
        'pg_stat_activity_sessions'::text AS metric,
        jsonb_build_object('state', COALESCE(state, 'background')) AS labels,
        count(*)::numeric AS value
    FROM pg_stat_activity
    GROUP BY COALESCE(state, 'background')
),
labeled_backends AS (
    SELECT
        'pg_stat_activity_backends'::text AS metric,
        jsonb_build_object('backend_type', backend_type) AS labels,
        count(*)::numeric AS value
    FROM pg_stat_activity
    GROUP BY backend_type
),
labeled_databases AS (
    SELECT
        'pg_stat_activity_client_backends'::text AS metric,
        jsonb_build_object(
            'database', COALESCE(datname, '[none]'),
            'state', COALESCE(state, 'background')
        ) AS labels,
        count(*)::numeric AS value
    FROM pg_stat_activity
    WHERE backend_type = 'client backend'
    GROUP BY COALESCE(datname, '[none]'), COALESCE(state, 'background')
),
labeled_waits AS (
    SELECT
        'pg_stat_activity_waiting'::text AS metric,
        jsonb_build_object(
            'wait_event_type', COALESCE(wait_event_type, 'CPU or not waiting'),
            'wait_event', COALESCE(wait_event, 'CPU or not waiting')
        ) AS labels,
        count(*)::numeric AS value
    FROM pg_stat_activity
    GROUP BY
        COALESCE(wait_event_type, 'CPU or not waiting'),
        COALESCE(wait_event, 'CPU or not waiting')
),
scalars AS (
    SELECT * FROM (
        SELECT
            'pg_stat_activity_max_connections'::text AS metric,
            '{}'::jsonb AS labels,
            max_connections::numeric AS value
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_superuser_reserved_connections',
            '{}'::jsonb,
            superuser_reserved_connections
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_client_backends_total',
            '{}'::jsonb,
            client_backends
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_connection_pct',
            '{}'::jsonb,
            COALESCE(client_connection_pct, 0)
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_active_waiting',
            '{}'::jsonb,
            active_waiting
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_waiting_on_lock',
            '{}'::jsonb,
            waiting_on_lock
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_max_query_seconds',
            '{}'::jsonb,
            COALESCE(EXTRACT(EPOCH FROM longest_active_query), 0)
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_max_tx_seconds',
            '{}'::jsonb,
            COALESCE(EXTRACT(EPOCH FROM oldest_transaction), 0)
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_max_idle_in_transaction_seconds',
            '{}'::jsonb,
            COALESCE(EXTRACT(EPOCH FROM longest_idle_in_transaction), 0)
        FROM overview
        UNION ALL
        SELECT
            'pg_stat_activity_oldest_client_backend_seconds',
            '{}'::jsonb,
            COALESCE(EXTRACT(EPOCH FROM oldest_client_backend), 0)
        FROM overview
    ) s
)
SELECT metric, labels, value FROM scalars
UNION ALL
SELECT metric, labels, value FROM labeled_states
UNION ALL
SELECT metric, labels, value FROM labeled_backends
UNION ALL
SELECT metric, labels, value FROM labeled_databases
UNION ALL
SELECT metric, labels, value FROM labeled_waits;

COMMENT ON VIEW monitoring.activity_gauges IS
    'Numeric gauges with JSON labels, suitable for exporters and periodic scrapes.';

CREATE TABLE IF NOT EXISTS monitoring.activity_snapshot (
    captured_at timestamptz NOT NULL,
    max_connections int NOT NULL,
    client_backends int NOT NULL,
    active int NOT NULL,
    idle int NOT NULL,
    idle_in_transaction int NOT NULL,
    idle_in_transaction_aborted int NOT NULL,
    active_waiting int NOT NULL,
    waiting_on_lock int NOT NULL,
    autovacuum_workers int NOT NULL,
    longest_active_query_seconds double precision,
    oldest_transaction_seconds double precision,
    longest_idle_in_transaction_seconds double precision,
    client_connection_pct numeric,
    PRIMARY KEY (captured_at)
);

CREATE TABLE IF NOT EXISTS monitoring.activity_state_snapshot (
    captured_at timestamptz NOT NULL,
    state text NOT NULL,
    session_count int NOT NULL,
    longest_query_seconds double precision,
    longest_transaction_seconds double precision,
    PRIMARY KEY (captured_at, state)
);

CREATE TABLE IF NOT EXISTS monitoring.activity_wait_snapshot (
    captured_at timestamptz NOT NULL,
    wait_event_type text NOT NULL,
    wait_event text NOT NULL,
    state text NOT NULL,
    backend_type text NOT NULL,
    session_count int NOT NULL,
    PRIMARY KEY (captured_at, wait_event_type, wait_event, state, backend_type)
);

CREATE INDEX IF NOT EXISTS activity_state_snapshot_captured_idx
    ON monitoring.activity_state_snapshot (captured_at DESC);

CREATE INDEX IF NOT EXISTS activity_wait_snapshot_captured_idx
    ON monitoring.activity_wait_snapshot (captured_at DESC);

CREATE OR REPLACE FUNCTION monitoring.capture_activity_snapshot()
RETURNS timestamptz
LANGUAGE plpgsql
AS $$
DECLARE
    ts timestamptz := clock_timestamp();
BEGIN
    INSERT INTO monitoring.activity_snapshot (
        captured_at,
        max_connections,
        client_backends,
        active,
        idle,
        idle_in_transaction,
        idle_in_transaction_aborted,
        active_waiting,
        waiting_on_lock,
        autovacuum_workers,
        longest_active_query_seconds,
        oldest_transaction_seconds,
        longest_idle_in_transaction_seconds,
        client_connection_pct
    )
    SELECT
        ts,
        max_connections,
        client_backends,
        active,
        idle,
        idle_in_transaction,
        idle_in_transaction_aborted,
        active_waiting,
        waiting_on_lock,
        autovacuum_workers,
        EXTRACT(EPOCH FROM longest_active_query),
        EXTRACT(EPOCH FROM oldest_transaction),
        EXTRACT(EPOCH FROM longest_idle_in_transaction),
        client_connection_pct
    FROM monitoring.activity_overview;

    INSERT INTO monitoring.activity_state_snapshot (
        captured_at,
        state,
        session_count,
        longest_query_seconds,
        longest_transaction_seconds
    )
    SELECT
        ts,
        state,
        session_count,
        EXTRACT(EPOCH FROM longest_query_age),
        EXTRACT(EPOCH FROM longest_transaction_age)
    FROM monitoring.activity_by_state;

    INSERT INTO monitoring.activity_wait_snapshot (
        captured_at,
        wait_event_type,
        wait_event,
        state,
        backend_type,
        session_count
    )
    SELECT
        ts,
        wait_event_type,
        wait_event,
        state,
        backend_type,
        session_count
    FROM monitoring.activity_wait_events;

    RETURN ts;
END;
$$;

COMMENT ON FUNCTION monitoring.capture_activity_snapshot() IS
    'Store one point-in-time sample of pg_stat_activity aggregates.';

CREATE OR REPLACE FUNCTION monitoring.prune_activity_snapshots(older_than interval DEFAULT interval '7 days')
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    deleted bigint := 0;
    n bigint;
BEGIN
    DELETE FROM monitoring.activity_snapshot
    WHERE captured_at < clock_timestamp() - older_than;
    GET DIAGNOSTICS n = ROW_COUNT;
    deleted := deleted + n;

    DELETE FROM monitoring.activity_state_snapshot
    WHERE captured_at < clock_timestamp() - older_than;
    GET DIAGNOSTICS n = ROW_COUNT;
    deleted := deleted + n;

    DELETE FROM monitoring.activity_wait_snapshot
    WHERE captured_at < clock_timestamp() - older_than;
    GET DIAGNOSTICS n = ROW_COUNT;
    deleted := deleted + n;

    RETURN deleted;
END;
$$;

COMMENT ON FUNCTION monitoring.prune_activity_snapshots(interval) IS
    'Delete activity snapshot rows older than the given interval (default 7 days).';

COMMIT;
