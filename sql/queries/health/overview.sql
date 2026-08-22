-- Standalone health-score overview (no monitoring schema required).
-- Formulas match docs/health_score_formulas.md and sql/health_score.sql.
-- Usage: psql -d your_database -f sql/queries/health/overview.sql

WITH conn AS (
    SELECT
        current_setting('max_connections')::int AS max_connections,
        current_setting('superuser_reserved_connections')::int AS superuser_reserved,
        count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
        count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
        count(*) FILTER (WHERE wait_event_type = 'Lock') AS waiting_on_lock,
        COALESCE(EXTRACT(EPOCH FROM max(now() - state_change) FILTER (
            WHERE state = 'idle in transaction'
        )), 0) AS longest_idle_in_xact_seconds,
        COALESCE(EXTRACT(EPOCH FROM max(now() - query_start) FILTER (
            WHERE state = 'active' AND query_start IS NOT NULL
        )), 0) AS longest_active_query_seconds,
        COALESCE(EXTRACT(EPOCH FROM max(now() - xact_start) FILTER (
            WHERE xact_start IS NOT NULL
        )), 0) AS oldest_transaction_seconds
    FROM pg_stat_activity
),
db AS (
    SELECT
        CASE
            WHEN sum(blks_hit) + sum(blks_read) = 0 THEN NULL
            ELSE round(100.0 * sum(blks_hit)::numeric / (sum(blks_hit) + sum(blks_read)), 2)
        END AS cache_hit_pct,
        CASE
            WHEN sum(xact_commit) + sum(xact_rollback) = 0 THEN NULL
            ELSE round(100.0 * sum(xact_commit)::numeric / (sum(xact_commit) + sum(xact_rollback)), 2)
        END AS commit_pct,
        COALESCE(sum(temp_files), 0) AS temp_files,
        COALESCE(sum(deadlocks), 0) AS deadlocks
    FROM pg_stat_database
    WHERE datname IS NOT NULL
),
tables AS (
    SELECT
        count(*) FILTER (
            WHERE n_live_tup + n_dead_tup > 1000
              AND n_dead_tup::numeric / NULLIF(n_live_tup + n_dead_tup, 0) > 0.10
        ) AS tables_dead_gt_10pct,
        count(*) FILTER (
            WHERE n_live_tup + n_dead_tup > 1000
              AND n_dead_tup::numeric / NULLIF(n_live_tup + n_dead_tup, 0) > 0.20
        ) AS tables_dead_gt_20pct,
        COALESCE(max(
            CASE
                WHEN n_live_tup + n_dead_tup = 0 THEN 0
                ELSE 100.0 * n_dead_tup::numeric / (n_live_tup + n_dead_tup)
            END
        ), 0) AS max_dead_row_pct,
        count(*) FILTER (
            WHERE n_dead_tup > 10000
              AND COALESCE(last_autovacuum, last_vacuum) IS NULL
        ) AS tables_never_vacuumed_with_dead,
        count(*) FILTER (
            WHERE n_dead_tup > 10000
              AND COALESCE(last_autovacuum, last_vacuum) < now() - interval '7 days'
        ) AS tables_stale_vacuum_with_dead
    FROM pg_stat_user_tables
),
repl AS (
    SELECT
        count(*) AS replica_count,
        COALESCE(max(EXTRACT(EPOCH FROM COALESCE(replay_lag, write_lag, flush_lag))), 0) AS max_replay_lag_seconds,
        COALESCE(max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)), 0) AS max_replay_lag_bytes
    FROM pg_stat_replication
),
horizon AS (
    SELECT
        current_setting('autovacuum_freeze_max_age')::bigint AS freeze_max_age,
        COALESCE(max(age(datfrozenxid)), 0) AS max_datfrozenxid_age
    FROM pg_database
    WHERE datallowconn
),
bgwriter AS (
    SELECT
        CASE
            WHEN checkpoints_timed + checkpoints_req = 0 THEN 0
            ELSE round(100.0 * checkpoints_req::numeric / (checkpoints_timed + checkpoints_req), 2)
        END AS checkpoint_req_pct,
        CASE
            WHEN buffers_checkpoint + buffers_clean + buffers_backend = 0 THEN NULL
            ELSE round(
                100.0 * buffers_backend::numeric
                    / (buffers_checkpoint + buffers_clean + buffers_backend),
                2
            )
        END AS backend_written_buffers_pct
    FROM pg_stat_bgwriter
),
locks AS (
    SELECT
        count(*) FILTER (WHERE NOT granted) AS ungranted_locks,
        (
            SELECT count(*)
            FROM pg_stat_activity a
            WHERE cardinality(pg_blocking_pids(a.pid)) > 0
        ) AS blocked_backends
    FROM pg_locks
),
signals AS (
    SELECT
        round(100.0 * c.client_backends / NULLIF(c.max_connections - c.superuser_reserved, 0), 2) AS connection_pct,
        c.idle_in_transaction,
        c.longest_idle_in_xact_seconds,
        c.longest_active_query_seconds,
        c.oldest_transaction_seconds,
        c.waiting_on_lock,
        l.blocked_backends,
        l.ungranted_locks,
        d.cache_hit_pct,
        d.commit_pct,
        d.temp_files,
        d.deadlocks,
        t.tables_dead_gt_10pct,
        t.tables_dead_gt_20pct,
        round(t.max_dead_row_pct, 2) AS max_dead_row_pct,
        t.tables_never_vacuumed_with_dead,
        t.tables_stale_vacuum_with_dead,
        r.replica_count,
        round(r.max_replay_lag_seconds::numeric, 2) AS max_replay_lag_seconds,
        r.max_replay_lag_bytes,
        round(100.0 * h.max_datfrozenxid_age::numeric / NULLIF(h.freeze_max_age, 0), 2) AS xid_age_pct,
        b.checkpoint_req_pct,
        b.backend_written_buffers_pct
    FROM conn c, db d, tables t, repl r, horizon h, bgwriter b, locks l
),
categories AS (
    SELECT * FROM (
        SELECT 'connections'::text AS category, 0.15::numeric AS weight,
            GREATEST(0, 100
                - CASE WHEN COALESCE(connection_pct, 0) <= 60 THEN 0
                       WHEN connection_pct <= 80 THEN (connection_pct - 60)
                       WHEN connection_pct <= 90 THEN 20 + (connection_pct - 80) * 2.5
                       ELSE 45 + LEAST(40, (connection_pct - 90) * 4) END
                - CASE WHEN idle_in_transaction = 0 THEN 0
                       WHEN longest_idle_in_xact_seconds < 30 THEN LEAST(10, idle_in_transaction * 2)
                       WHEN longest_idle_in_xact_seconds < 300 THEN 10 + LEAST(20, idle_in_transaction * 3)
                       ELSE 25 + LEAST(25, idle_in_transaction * 4) END
                - CASE WHEN longest_active_query_seconds < 60 THEN 0
                       WHEN longest_active_query_seconds < 300 THEN 5
                       WHEN longest_active_query_seconds < 1800 THEN 12
                       ELSE 20 END
            ) AS score
        FROM signals
        UNION ALL
        SELECT 'performance', 0.15,
            GREATEST(0, 100
                - CASE WHEN cache_hit_pct IS NULL THEN 0
                       WHEN cache_hit_pct >= 99 THEN 0
                       WHEN cache_hit_pct >= 95 THEN (99 - cache_hit_pct) * 4
                       WHEN cache_hit_pct >= 90 THEN 16 + (95 - cache_hit_pct) * 6
                       ELSE 46 + LEAST(40, (90 - cache_hit_pct) * 2) END
                - CASE WHEN commit_pct IS NULL THEN 0
                       WHEN commit_pct >= 99 THEN 0
                       WHEN commit_pct >= 95 THEN (99 - commit_pct) * 2
                       ELSE 8 + LEAST(20, (95 - commit_pct) * 1.5) END
                - CASE WHEN temp_files = 0 THEN 0 WHEN temp_files < 100 THEN 5
                       WHEN temp_files < 1000 THEN 12 ELSE 20 END
                - LEAST(15, deadlocks * 3)
            )
        FROM signals
        UNION ALL
        SELECT 'storage', 0.15,
            GREATEST(0, 100
                - LEAST(30, tables_dead_gt_10pct * 4)
                - LEAST(40, tables_dead_gt_20pct * 8)
                - CASE WHEN max_dead_row_pct < 10 THEN 0
                       WHEN max_dead_row_pct < 20 THEN (max_dead_row_pct - 10)
                       WHEN max_dead_row_pct < 40 THEN 10 + (max_dead_row_pct - 20)
                       ELSE 30 + LEAST(20, (max_dead_row_pct - 40) * 0.5) END
            )
        FROM signals
        UNION ALL
        SELECT 'replication', 0.10,
            CASE WHEN replica_count = 0 THEN 100
                 ELSE GREATEST(0, 100
                     - CASE WHEN max_replay_lag_seconds < 1 THEN 0
                            WHEN max_replay_lag_seconds < 5 THEN max_replay_lag_seconds * 4
                            WHEN max_replay_lag_seconds < 30 THEN 20 + (max_replay_lag_seconds - 5) * 2
                            WHEN max_replay_lag_seconds < 300 THEN 70 + LEAST(20, (max_replay_lag_seconds - 30) * 0.1)
                            ELSE 95 END
                     - CASE WHEN max_replay_lag_bytes < 1048576 THEN 0
                            WHEN max_replay_lag_bytes < 10485760 THEN 5
                            WHEN max_replay_lag_bytes < 104857600 THEN 15
                            ELSE 25 END
                 ) END
        FROM signals
        UNION ALL
        SELECT 'maintenance', 0.10,
            GREATEST(0, 100
                - LEAST(40, tables_never_vacuumed_with_dead * 10)
                - LEAST(40, tables_stale_vacuum_with_dead * 8)
                - CASE WHEN oldest_transaction_seconds < 300 THEN 0
                       WHEN oldest_transaction_seconds < 3600 THEN 10
                       WHEN oldest_transaction_seconds < 21600 THEN 25
                       ELSE 40 END
            )
        FROM signals
        UNION ALL
        SELECT 'horizon', 0.15,
            GREATEST(0, 100
                - CASE WHEN COALESCE(xid_age_pct, 0) < 50 THEN 0
                       WHEN xid_age_pct < 75 THEN (xid_age_pct - 50) * 0.8
                       WHEN xid_age_pct < 90 THEN 20 + (xid_age_pct - 75) * 2.5
                       WHEN xid_age_pct < 100 THEN 57.5 + (xid_age_pct - 90) * 3.5
                       ELSE 95 END
            )
        FROM signals
        UNION ALL
        SELECT 'wal_checkpoint', 0.10,
            GREATEST(0, 100
                - CASE WHEN checkpoint_req_pct < 5 THEN 0
                       WHEN checkpoint_req_pct < 10 THEN (checkpoint_req_pct - 5) * 2
                       WHEN checkpoint_req_pct < 25 THEN 10 + (checkpoint_req_pct - 10) * 2
                       ELSE 40 + LEAST(30, (checkpoint_req_pct - 25) * 1.5) END
                - CASE WHEN COALESCE(backend_written_buffers_pct, 0) < 5 THEN 0
                       WHEN backend_written_buffers_pct < 10 THEN (backend_written_buffers_pct - 5) * 2
                       WHEN backend_written_buffers_pct < 25 THEN 10 + (backend_written_buffers_pct - 10)
                       ELSE 25 + LEAST(25, (backend_written_buffers_pct - 25) * 0.5) END
            )
        FROM signals
        UNION ALL
        SELECT 'locks', 0.10,
            GREATEST(0, 100
                - LEAST(50, blocked_backends * 15)
                - LEAST(30, waiting_on_lock * 10)
                - LEAST(20, ungranted_locks * 2)
            )
        FROM signals
    ) c
),
agg AS (
    SELECT round(sum(score * weight) / NULLIF(sum(weight), 0), 2) AS health_score
    FROM categories
)
SELECT
    now() AS captured_at,
    a.health_score,
    CASE
        WHEN a.health_score >= 90 THEN 'excellent'
        WHEN a.health_score >= 75 THEN 'good'
        WHEN a.health_score >= 60 THEN 'fair'
        WHEN a.health_score >= 40 THEN 'poor'
        ELSE 'critical'
    END AS status,
    s.connection_pct,
    s.cache_hit_pct,
    s.max_dead_row_pct,
    s.xid_age_pct,
    s.checkpoint_req_pct,
    s.backend_written_buffers_pct,
    s.blocked_backends,
    s.replica_count,
    s.max_replay_lag_seconds,
    s.max_replay_lag_bytes
FROM agg a
CROSS JOIN signals s;
