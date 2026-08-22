-- PostgreSQL instance health score (0–100).
--
-- Usage:
--   psql -d your_database -f sql/health_score.sql
--
-- Formulas: docs/health_score_formulas.md
-- Compatible with PostgreSQL 13+. No extensions required.
-- Grant pg_monitor so a monitoring role can see other backends and stats.

BEGIN;

CREATE SCHEMA IF NOT EXISTS monitoring;

-- ---------------------------------------------------------------------------
-- Raw signals that feed the score
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.health_score_signals AS
WITH conn AS (
    SELECT
        current_setting('max_connections')::int AS max_connections,
        current_setting('superuser_reserved_connections')::int AS superuser_reserved,
        count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
        count(*) FILTER (WHERE state = 'active') AS active_sessions,
        count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
        count(*) FILTER (WHERE wait_event_type = 'Lock') AS waiting_on_lock,
        COALESCE(
            EXTRACT(EPOCH FROM max(now() - state_change) FILTER (
                WHERE state = 'idle in transaction'
            )),
            0
        ) AS longest_idle_in_xact_seconds,
        COALESCE(
            EXTRACT(EPOCH FROM max(now() - query_start) FILTER (
                WHERE state = 'active' AND query_start IS NOT NULL
            )),
            0
        ) AS longest_active_query_seconds,
        COALESCE(
            EXTRACT(EPOCH FROM max(now() - xact_start) FILTER (
                WHERE xact_start IS NOT NULL
            )),
            0
        ) AS oldest_transaction_seconds
    FROM pg_stat_activity
),
db AS (
    SELECT
        COALESCE(sum(blks_hit), 0) AS blks_hit,
        COALESCE(sum(blks_read), 0) AS blks_read,
        COALESCE(sum(xact_commit), 0) AS xact_commit,
        COALESCE(sum(xact_rollback), 0) AS xact_rollback,
        COALESCE(sum(temp_files), 0) AS temp_files,
        COALESCE(sum(temp_bytes), 0) AS temp_bytes,
        COALESCE(sum(deadlocks), 0) AS deadlocks,
        COALESCE(sum(conflicts), 0) AS conflicts
    FROM pg_stat_database
    WHERE datname IS NOT NULL
),
tables AS (
    SELECT
        count(*) AS user_tables,
        count(*) FILTER (
            WHERE n_live_tup + n_dead_tup > 1000
              AND n_dead_tup::numeric / NULLIF(n_live_tup + n_dead_tup, 0) > 0.10
        ) AS tables_dead_gt_10pct,
        count(*) FILTER (
            WHERE n_live_tup + n_dead_tup > 1000
              AND n_dead_tup::numeric / NULLIF(n_live_tup + n_dead_tup, 0) > 0.20
        ) AS tables_dead_gt_20pct,
        COALESCE(
            max(
                CASE
                    WHEN n_live_tup + n_dead_tup = 0 THEN 0
                    ELSE 100.0 * n_dead_tup::numeric / (n_live_tup + n_dead_tup)
                END
            ),
            0
        ) AS max_dead_row_pct,
        count(*) FILTER (
            WHERE n_dead_tup > 10000
              AND COALESCE(last_autovacuum, last_vacuum) IS NULL
        ) AS tables_never_vacuumed_with_dead,
        count(*) FILTER (
            WHERE n_dead_tup > 10000
              AND COALESCE(last_autovacuum, last_vacuum)
                  < now() - interval '7 days'
        ) AS tables_stale_vacuum_with_dead
    FROM pg_stat_user_tables
),
repl AS (
    SELECT
        count(*) AS replica_count,
        COALESCE(
            max(EXTRACT(EPOCH FROM COALESCE(replay_lag, write_lag, flush_lag))),
            0
        ) AS max_replay_lag_seconds,
        COALESCE(
            max(pg_wal_lsn_diff(pg_current_wal_lsn(), replay_lsn)),
            0
        ) AS max_replay_lag_bytes
    FROM pg_stat_replication
),
horizon AS (
    SELECT
        current_setting('autovacuum_freeze_max_age')::bigint AS freeze_max_age,
        COALESCE(
            max(age(datfrozenxid)),
            0
        ) AS max_datfrozenxid_age,
        COALESCE(
            max(mxid_age(datminmxid)),
            0
        ) AS max_datminmxid_age
    FROM pg_database
    WHERE datallowconn
),
bgwriter AS (
    SELECT
        checkpoints_timed,
        checkpoints_req,
        CASE
            WHEN checkpoints_timed + checkpoints_req = 0 THEN 0
            ELSE 100.0 * checkpoints_req::numeric
                / (checkpoints_timed + checkpoints_req)
        END AS checkpoint_req_pct,
        COALESCE(checkpoint_write_time, 0) AS checkpoint_write_time_ms,
        COALESCE(buffers_backend, 0) AS buffers_backend,
        COALESCE(buffers_checkpoint, 0) AS buffers_checkpoint,
        COALESCE(buffers_clean, 0) AS buffers_clean,
        stats_reset AS bgwriter_stats_reset
    FROM pg_stat_bgwriter
),
locks AS (
    SELECT
        count(*) FILTER (WHERE NOT granted) AS ungranted_locks,
        count(DISTINCT pid) FILTER (WHERE NOT granted) AS blocked_sessions,
        (
            SELECT count(*)
            FROM pg_stat_activity a
            WHERE cardinality(pg_blocking_pids(a.pid)) > 0
        ) AS blocked_backends
    FROM pg_locks
),
wrap AS (
    SELECT
        c.max_connections,
        c.superuser_reserved,
        c.max_connections - c.superuser_reserved AS non_superuser_limit,
        c.client_backends,
        round(
            100.0 * c.client_backends
                / NULLIF(c.max_connections - c.superuser_reserved, 0),
            2
        ) AS connection_pct,
        c.active_sessions,
        c.idle_in_transaction,
        c.waiting_on_lock,
        c.longest_idle_in_xact_seconds,
        c.longest_active_query_seconds,
        c.oldest_transaction_seconds,
        CASE
            WHEN d.blks_hit + d.blks_read = 0 THEN NULL
            ELSE round(
                100.0 * d.blks_hit::numeric / (d.blks_hit + d.blks_read),
                2
            )
        END AS cache_hit_pct,
        CASE
            WHEN d.xact_commit + d.xact_rollback = 0 THEN NULL
            ELSE round(
                100.0 * d.xact_commit::numeric
                    / (d.xact_commit + d.xact_rollback),
                2
            )
        END AS commit_pct,
        d.temp_files,
        d.temp_bytes,
        d.deadlocks,
        d.conflicts,
        t.user_tables,
        t.tables_dead_gt_10pct,
        t.tables_dead_gt_20pct,
        round(t.max_dead_row_pct, 2) AS max_dead_row_pct,
        t.tables_never_vacuumed_with_dead,
        t.tables_stale_vacuum_with_dead,
        r.replica_count,
        round(r.max_replay_lag_seconds::numeric, 2) AS max_replay_lag_seconds,
        r.max_replay_lag_bytes,
        h.freeze_max_age,
        h.max_datfrozenxid_age,
        h.max_datminmxid_age,
        round(
            100.0 * h.max_datfrozenxid_age::numeric
                / NULLIF(h.freeze_max_age, 0),
            2
        ) AS xid_age_pct_of_freeze_max,
        b.checkpoints_timed,
        b.checkpoints_req,
        round(b.checkpoint_req_pct, 2) AS checkpoint_req_pct,
        b.checkpoint_write_time_ms,
        b.buffers_backend,
        b.buffers_checkpoint,
        b.buffers_clean,
        CASE
            WHEN b.buffers_checkpoint + b.buffers_clean + b.buffers_backend = 0
                THEN NULL
            ELSE round(
                100.0 * b.buffers_backend::numeric
                    / (b.buffers_checkpoint + b.buffers_clean + b.buffers_backend),
                2
            )
        END AS backend_written_buffers_pct,
        l.ungranted_locks,
        l.blocked_sessions,
        l.blocked_backends
    FROM conn c, db d, tables t, repl r, horizon h, bgwriter b, locks l
)
SELECT
    now() AS captured_at,
    *
FROM wrap;

COMMENT ON VIEW monitoring.health_score_signals IS
    'Raw instance signals used to compute the PostgreSQL health score.';

-- ---------------------------------------------------------------------------
-- Per-category scores (0–100) with continuous penalties
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.health_score_categories AS
WITH s AS (
    SELECT * FROM monitoring.health_score_signals
),
scored AS (
    SELECT
        'connections'::text AS category,
        0.15::numeric AS weight,
        GREATEST(
            0,
            100
            - CASE
                WHEN COALESCE(s.connection_pct, 0) <= 60 THEN 0
                WHEN s.connection_pct <= 80 THEN (s.connection_pct - 60) * 1.0
                WHEN s.connection_pct <= 90 THEN 20 + (s.connection_pct - 80) * 2.5
                ELSE 45 + LEAST(40, (s.connection_pct - 90) * 4.0)
              END
            - CASE
                WHEN s.idle_in_transaction = 0 THEN 0
                WHEN s.longest_idle_in_xact_seconds < 30 THEN LEAST(10, s.idle_in_transaction * 2)
                WHEN s.longest_idle_in_xact_seconds < 300 THEN 10 + LEAST(20, s.idle_in_transaction * 3)
                ELSE 25 + LEAST(25, s.idle_in_transaction * 4)
              END
            - CASE
                WHEN s.longest_active_query_seconds < 60 THEN 0
                WHEN s.longest_active_query_seconds < 300 THEN 5
                WHEN s.longest_active_query_seconds < 1800 THEN 12
                ELSE 20
              END
        ) AS score,
        format(
            'connections=%s/%s (%s%%), idle_in_xact=%s (max %ss), longest_active=%ss',
            s.client_backends,
            s.non_superuser_limit,
            COALESCE(s.connection_pct, 0),
            s.idle_in_transaction,
            round(s.longest_idle_in_xact_seconds)::text,
            round(s.longest_active_query_seconds)::text
        ) AS detail
    FROM s
    UNION ALL
    SELECT
        'performance',
        0.15,
        GREATEST(
            0,
            100
            - CASE
                WHEN s.cache_hit_pct IS NULL THEN 0
                WHEN s.cache_hit_pct >= 99 THEN 0
                WHEN s.cache_hit_pct >= 95 THEN (99 - s.cache_hit_pct) * 4
                WHEN s.cache_hit_pct >= 90 THEN 16 + (95 - s.cache_hit_pct) * 6
                ELSE 46 + LEAST(40, (90 - s.cache_hit_pct) * 2)
              END
            - CASE
                WHEN s.commit_pct IS NULL THEN 0
                WHEN s.commit_pct >= 99 THEN 0
                WHEN s.commit_pct >= 95 THEN (99 - s.commit_pct) * 2
                ELSE 8 + LEAST(20, (95 - s.commit_pct) * 1.5)
              END
            - CASE
                WHEN s.temp_files = 0 THEN 0
                WHEN s.temp_files < 100 THEN 5
                WHEN s.temp_files < 1000 THEN 12
                ELSE 20
              END
            - LEAST(15, s.deadlocks * 3)
        ),
        format(
            'cache_hit=%s%%, commit=%s%%, temp_files=%s, deadlocks=%s',
            COALESCE(s.cache_hit_pct::text, 'n/a'),
            COALESCE(s.commit_pct::text, 'n/a'),
            s.temp_files,
            s.deadlocks
        )
    FROM s
    UNION ALL
    SELECT
        'storage',
        0.15,
        GREATEST(
            0,
            100
            - LEAST(30, s.tables_dead_gt_10pct * 4)
            - LEAST(40, s.tables_dead_gt_20pct * 8)
            - CASE
                WHEN s.max_dead_row_pct < 10 THEN 0
                WHEN s.max_dead_row_pct < 20 THEN (s.max_dead_row_pct - 10)
                WHEN s.max_dead_row_pct < 40 THEN 10 + (s.max_dead_row_pct - 20)
                ELSE 30 + LEAST(20, (s.max_dead_row_pct - 40) * 0.5)
              END
        ),
        format(
            'tables_dead>10%%=%s, >20%%=%s, max_dead_row_pct=%s%% (of %s user tables)',
            s.tables_dead_gt_10pct,
            s.tables_dead_gt_20pct,
            s.max_dead_row_pct,
            s.user_tables
        )
    FROM s
    UNION ALL
    SELECT
        'replication',
        0.10,
        CASE
            WHEN s.replica_count = 0 THEN 100
            ELSE GREATEST(
                0,
                100
                - CASE
                    WHEN s.max_replay_lag_seconds < 1 THEN 0
                    WHEN s.max_replay_lag_seconds < 5 THEN s.max_replay_lag_seconds * 4
                    WHEN s.max_replay_lag_seconds < 30 THEN 20 + (s.max_replay_lag_seconds - 5) * 2
                    WHEN s.max_replay_lag_seconds < 300 THEN 70 + LEAST(20, (s.max_replay_lag_seconds - 30) * 0.1)
                    ELSE 95
                  END
                - CASE
                    WHEN s.max_replay_lag_bytes < 1048576 THEN 0
                    WHEN s.max_replay_lag_bytes < 10485760 THEN 5
                    WHEN s.max_replay_lag_bytes < 104857600 THEN 15
                    ELSE 25
                  END
            )
        END,
        CASE
            WHEN s.replica_count = 0 THEN 'no streaming replicas (category not penalized)'
            ELSE format(
                'replicas=%s, max_replay_lag=%ss / %s bytes',
                s.replica_count,
                s.max_replay_lag_seconds,
                s.max_replay_lag_bytes
            )
        END
    FROM s
    UNION ALL
    SELECT
        'maintenance',
        0.10,
        GREATEST(
            0,
            100
            - LEAST(40, s.tables_never_vacuumed_with_dead * 10)
            - LEAST(40, s.tables_stale_vacuum_with_dead * 8)
            - CASE
                WHEN s.oldest_transaction_seconds < 300 THEN 0
                WHEN s.oldest_transaction_seconds < 3600 THEN 10
                WHEN s.oldest_transaction_seconds < 21600 THEN 25
                ELSE 40
              END
        ),
        format(
            'never_vacuumed_with_dead=%s, stale_vacuum_with_dead=%s, oldest_xact=%ss',
            s.tables_never_vacuumed_with_dead,
            s.tables_stale_vacuum_with_dead,
            round(s.oldest_transaction_seconds)::text
        )
    FROM s
    UNION ALL
    SELECT
        'horizon',
        0.15,
        GREATEST(
            0,
            100
            - CASE
                WHEN COALESCE(s.xid_age_pct_of_freeze_max, 0) < 50 THEN 0
                WHEN s.xid_age_pct_of_freeze_max < 75 THEN (s.xid_age_pct_of_freeze_max - 50) * 0.8
                WHEN s.xid_age_pct_of_freeze_max < 90 THEN 20 + (s.xid_age_pct_of_freeze_max - 75) * 2.5
                WHEN s.xid_age_pct_of_freeze_max < 100 THEN 57.5 + (s.xid_age_pct_of_freeze_max - 90) * 3.5
                ELSE 95
              END
        ),
        format(
            'max_datfrozenxid_age=%s (%s%% of freeze_max_age=%s), max_mxid_age=%s',
            s.max_datfrozenxid_age,
            COALESCE(s.xid_age_pct_of_freeze_max, 0),
            s.freeze_max_age,
            s.max_datminmxid_age
        )
    FROM s
    UNION ALL
    SELECT
        'wal_checkpoint',
        0.10,
        GREATEST(
            0,
            100
            - CASE
                WHEN s.checkpoint_req_pct < 5 THEN 0
                WHEN s.checkpoint_req_pct < 10 THEN (s.checkpoint_req_pct - 5) * 2
                WHEN s.checkpoint_req_pct < 25 THEN 10 + (s.checkpoint_req_pct - 10) * 2
                ELSE 40 + LEAST(30, (s.checkpoint_req_pct - 25) * 1.5)
              END
            - CASE
                WHEN COALESCE(s.backend_written_buffers_pct, 0) < 5 THEN 0
                WHEN s.backend_written_buffers_pct < 10 THEN (s.backend_written_buffers_pct - 5) * 2
                WHEN s.backend_written_buffers_pct < 25 THEN 10 + (s.backend_written_buffers_pct - 10)
                ELSE 25 + LEAST(25, (s.backend_written_buffers_pct - 25) * 0.5)
              END
        ),
        format(
            'checkpoint_req=%s%% (%s req / %s timed), backend_written_buffers=%s%%',
            s.checkpoint_req_pct,
            s.checkpoints_req,
            s.checkpoints_timed,
            COALESCE(s.backend_written_buffers_pct::text, 'n/a')
        )
    FROM s
    UNION ALL
    SELECT
        'locks',
        0.10,
        GREATEST(
            0,
            100
            - LEAST(50, s.blocked_backends * 15)
            - LEAST(30, s.waiting_on_lock * 10)
            - LEAST(20, s.ungranted_locks * 2)
        ),
        format(
            'blocked_backends=%s, waiting_on_lock=%s, ungranted_locks=%s',
            s.blocked_backends,
            s.waiting_on_lock,
            s.ungranted_locks
        )
    FROM s
)
SELECT
    category,
    weight,
    round(score, 2) AS score,
    CASE
        WHEN score >= 90 THEN 'excellent'
        WHEN score >= 75 THEN 'good'
        WHEN score >= 60 THEN 'fair'
        WHEN score >= 40 THEN 'poor'
        ELSE 'critical'
    END AS status,
    detail
FROM scored
ORDER BY
    CASE category
        WHEN 'connections' THEN 1
        WHEN 'performance' THEN 2
        WHEN 'storage' THEN 3
        WHEN 'replication' THEN 4
        WHEN 'maintenance' THEN 5
        WHEN 'horizon' THEN 6
        WHEN 'wal_checkpoint' THEN 7
        WHEN 'locks' THEN 8
    END;

COMMENT ON VIEW monitoring.health_score_categories IS
    'Per-category health scores (0–100), weights, status labels, and signal detail.';

-- ---------------------------------------------------------------------------
-- Overall score
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.health_score AS
WITH cats AS (
    SELECT * FROM monitoring.health_score_categories
),
agg AS (
    SELECT
        round(sum(score * weight) / NULLIF(sum(weight), 0), 2) AS health_score,
        jsonb_object_agg(category, score) AS category_scores,
        jsonb_object_agg(category, status) AS category_status,
        count(*) FILTER (WHERE status IN ('poor', 'critical')) AS degraded_categories,
        count(*) FILTER (WHERE status = 'critical') AS critical_categories
    FROM cats
),
signals AS (
    SELECT * FROM monitoring.health_score_signals
)
SELECT
    s.captured_at,
    a.health_score,
    CASE
        WHEN a.health_score >= 90 THEN 'excellent'
        WHEN a.health_score >= 75 THEN 'good'
        WHEN a.health_score >= 60 THEN 'fair'
        WHEN a.health_score >= 40 THEN 'poor'
        ELSE 'critical'
    END AS status,
    a.degraded_categories,
    a.critical_categories,
    a.category_scores,
    a.category_status,
    s.connection_pct,
    s.cache_hit_pct,
    s.max_dead_row_pct,
    s.xid_age_pct_of_freeze_max,
    s.checkpoint_req_pct,
    s.blocked_backends,
    s.replica_count,
    s.max_replay_lag_seconds
FROM agg a
CROSS JOIN signals s;

COMMENT ON VIEW monitoring.health_score IS
    'Composite 0–100 PostgreSQL health score with category breakdown and key signals.';

-- ---------------------------------------------------------------------------
-- Actionable recommendations
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.health_score_recommendations AS
WITH s AS (
    SELECT * FROM monitoring.health_score_signals
),
recs AS (
    SELECT * FROM (
        VALUES
            (
                10,
                'CRITICAL'::text,
                'horizon'::text,
                'xid_wraparound'::text,
                'Transaction ID age is dangerously close to freeze_max_age.',
                'Investigate long-running transactions / prepared xacts, then VACUUM FREEZE on oldest databases.',
                (SELECT xid_age_pct_of_freeze_max >= 90 FROM s)
            ),
            (
                20,
                'HIGH',
                'horizon',
                'xid_age_elevated',
                'Transaction ID age exceeds 75% of autovacuum_freeze_max_age.',
                'Ensure autovacuum is not blocked; review oldest xmin holders in pg_stat_activity.',
                (SELECT xid_age_pct_of_freeze_max >= 75 AND xid_age_pct_of_freeze_max < 90 FROM s)
            ),
            (
                30,
                'HIGH',
                'connections',
                'connection_saturation',
                'Client backends are near the non-superuser connection limit.',
                'Lower pool max size, add PgBouncer, or raise max_connections only after memory review.',
                (SELECT COALESCE(connection_pct, 0) >= 85 FROM s)
            ),
            (
                40,
                'HIGH',
                'locks',
                'lock_contention',
                'Sessions are blocked waiting on locks.',
                'Identify blockers with pg_blocking_pids / monitoring.blocking queries; kill or finish holders.',
                (SELECT blocked_backends > 0 FROM s)
            ),
            (
                50,
                'HIGH',
                'connections',
                'idle_in_transaction',
                'Idle-in-transaction sessions are holding resources.',
                'Fix application transaction boundaries; set idle_in_transaction_session_timeout.',
                (SELECT idle_in_transaction > 0 AND longest_idle_in_xact_seconds >= 30 FROM s)
            ),
            (
                60,
                'HIGH',
                'replication',
                'replica_lag',
                'Streaming replica lag is elevated.',
                'Check replica I/O, network, and apply load; confirm slots are advancing.',
                (SELECT replica_count > 0 AND max_replay_lag_seconds >= 30 FROM s)
            ),
            (
                70,
                'MEDIUM',
                'storage',
                'dead_tuple_bloat',
                'One or more tables have high dead-tuple ratios.',
                'Run VACUUM (ANALYZE) on hot tables; tighten autovacuum_vacuum_scale_factor.',
                (SELECT tables_dead_gt_20pct > 0 OR max_dead_row_pct >= 20 FROM s)
            ),
            (
                80,
                'MEDIUM',
                'performance',
                'cache_hit_low',
                'Buffer cache hit ratio is below a healthy OLTP target.',
                'Increase shared_buffers / effective_cache_size, or reduce working-set size.',
                (SELECT cache_hit_pct IS NOT NULL AND cache_hit_pct < 95 FROM s)
            ),
            (
                90,
                'MEDIUM',
                'wal_checkpoint',
                'forced_checkpoints',
                'A high share of checkpoints are requested (forced) rather than timed.',
                'Raise max_wal_size or checkpoint_timeout; watch checkpoint_completion_target.',
                (SELECT checkpoint_req_pct >= 10 FROM s)
            ),
            (
                100,
                'MEDIUM',
                'maintenance',
                'stale_vacuum',
                'Tables with many dead tuples have stale or missing vacuum history.',
                'Confirm autovacuum workers are running and not blocked by long transactions.',
                (SELECT tables_stale_vacuum_with_dead > 0 OR tables_never_vacuumed_with_dead > 0 FROM s)
            ),
            (
                110,
                'LOW',
                'performance',
                'temp_files',
                'Queries are spilling to temporary files.',
                'Tune work_mem carefully or reduce sort/hash memory demand in heavy queries.',
                (SELECT temp_files >= 100 FROM s)
            ),
            (
                120,
                'LOW',
                'connections',
                'connection_pressure',
                'Connection utilization is elevated.',
                'Review pool sizing and idle connection churn before hitting the hard limit.',
                (SELECT COALESCE(connection_pct, 0) >= 70 AND COALESCE(connection_pct, 0) < 85 FROM s)
            ),
            (
                130,
                'LOW',
                'replication',
                'replica_lag_mild',
                'Replica lag is noticeable but not yet severe.',
                'Watch lag trend; investigate if it keeps growing.',
                (SELECT replica_count > 0 AND max_replay_lag_seconds >= 5 AND max_replay_lag_seconds < 30 FROM s)
            ),
            (
                140,
                'INFO',
                'replication',
                'no_replicas',
                'No streaming replicas are connected.',
                'Expected for standalone instances. Add replicas if HA / read scale-out is required.',
                (SELECT replica_count = 0 FROM s)
            )
    ) AS v(priority, severity, category, rule_id, finding, recommendation, active)
)
SELECT
    priority,
    severity,
    category,
    rule_id,
    finding,
    recommendation
FROM recs
WHERE active
ORDER BY priority;

COMMENT ON VIEW monitoring.health_score_recommendations IS
    'Prioritized findings and remediation hints derived from health-score signals.';

-- ---------------------------------------------------------------------------
-- Exporter-friendly gauges
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.health_score_gauges AS
WITH overview AS (
    SELECT * FROM monitoring.health_score
),
categories AS (
    SELECT
        'pg_health_category_score'::text AS metric,
        jsonb_build_object('category', category, 'status', status) AS labels,
        score AS value
    FROM monitoring.health_score_categories
),
signals AS (
    SELECT * FROM monitoring.health_score_signals
),
scalars AS (
    SELECT * FROM (
        SELECT
            'pg_health_score'::text AS metric,
            jsonb_build_object('status', status) AS labels,
            health_score AS value
        FROM overview
        UNION ALL
        SELECT
            'pg_health_degraded_categories',
            '{}'::jsonb,
            degraded_categories
        FROM overview
        UNION ALL
        SELECT
            'pg_health_critical_categories',
            '{}'::jsonb,
            critical_categories
        FROM overview
        UNION ALL
        SELECT
            'pg_health_connection_pct',
            '{}'::jsonb,
            COALESCE(connection_pct, 0)
        FROM signals
        UNION ALL
        SELECT
            'pg_health_cache_hit_pct',
            '{}'::jsonb,
            COALESCE(cache_hit_pct, 100)
        FROM signals
        UNION ALL
        SELECT
            'pg_health_max_dead_row_pct',
            '{}'::jsonb,
            max_dead_row_pct
        FROM signals
        UNION ALL
        SELECT
            'pg_health_xid_age_pct',
            '{}'::jsonb,
            COALESCE(xid_age_pct_of_freeze_max, 0)
        FROM signals
        UNION ALL
        SELECT
            'pg_health_checkpoint_req_pct',
            '{}'::jsonb,
            checkpoint_req_pct
        FROM signals
        UNION ALL
        SELECT
            'pg_health_blocked_backends',
            '{}'::jsonb,
            blocked_backends
        FROM signals
        UNION ALL
        SELECT
            'pg_health_replica_count',
            '{}'::jsonb,
            replica_count
        FROM signals
        UNION ALL
        SELECT
            'pg_health_max_replay_lag_seconds',
            '{}'::jsonb,
            max_replay_lag_seconds
        FROM signals
        UNION ALL
        SELECT
            'pg_health_recommendation_count',
            '{}'::jsonb,
            (SELECT count(*)::numeric FROM monitoring.health_score_recommendations)
    ) g
)
SELECT metric, labels, value FROM scalars
UNION ALL
SELECT metric, labels, value FROM categories;

COMMENT ON VIEW monitoring.health_score_gauges IS
    'Numeric health-score gauges with JSON labels for exporters and scrapes.';

-- ---------------------------------------------------------------------------
-- Snapshots for trends
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS monitoring.health_score_snapshot (
    captured_at timestamptz PRIMARY KEY,
    health_score numeric NOT NULL,
    status text NOT NULL,
    degraded_categories int NOT NULL,
    critical_categories int NOT NULL,
    category_scores jsonb NOT NULL,
    connection_pct numeric,
    cache_hit_pct numeric,
    max_dead_row_pct numeric,
    xid_age_pct_of_freeze_max numeric,
    checkpoint_req_pct numeric,
    blocked_backends int,
    replica_count int,
    max_replay_lag_seconds numeric
);

CREATE TABLE IF NOT EXISTS monitoring.health_score_category_snapshot (
    captured_at timestamptz NOT NULL,
    category text NOT NULL,
    weight numeric NOT NULL,
    score numeric NOT NULL,
    status text NOT NULL,
    detail text NOT NULL,
    PRIMARY KEY (captured_at, category)
);

CREATE INDEX IF NOT EXISTS health_score_category_snapshot_captured_idx
    ON monitoring.health_score_category_snapshot (captured_at DESC);

CREATE OR REPLACE FUNCTION monitoring.capture_health_score_snapshot()
RETURNS timestamptz
LANGUAGE plpgsql
AS $$
DECLARE
    ts timestamptz := clock_timestamp();
BEGIN
    INSERT INTO monitoring.health_score_snapshot (
        captured_at,
        health_score,
        status,
        degraded_categories,
        critical_categories,
        category_scores,
        connection_pct,
        cache_hit_pct,
        max_dead_row_pct,
        xid_age_pct_of_freeze_max,
        checkpoint_req_pct,
        blocked_backends,
        replica_count,
        max_replay_lag_seconds
    )
    SELECT
        ts,
        health_score,
        status,
        degraded_categories,
        critical_categories,
        category_scores,
        connection_pct,
        cache_hit_pct,
        max_dead_row_pct,
        xid_age_pct_of_freeze_max,
        checkpoint_req_pct,
        blocked_backends,
        replica_count,
        max_replay_lag_seconds
    FROM monitoring.health_score;

    INSERT INTO monitoring.health_score_category_snapshot (
        captured_at,
        category,
        weight,
        score,
        status,
        detail
    )
    SELECT
        ts,
        category,
        weight,
        score,
        status,
        detail
    FROM monitoring.health_score_categories;

    RETURN ts;
END;
$$;

COMMENT ON FUNCTION monitoring.capture_health_score_snapshot() IS
    'Persist the current health score and per-category breakdown for trend analysis.';

CREATE OR REPLACE FUNCTION monitoring.prune_health_score_snapshots(
    older_than interval DEFAULT interval '30 days'
)
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    deleted bigint;
BEGIN
    DELETE FROM monitoring.health_score_category_snapshot
    WHERE captured_at < now() - older_than;

    DELETE FROM monitoring.health_score_snapshot
    WHERE captured_at < now() - older_than;

    GET DIAGNOSTICS deleted = ROW_COUNT;
    RETURN deleted;
END;
$$;

COMMENT ON FUNCTION monitoring.prune_health_score_snapshots(interval) IS
    'Delete health-score snapshot rows older than the given interval (default 30 days).';

CREATE OR REPLACE VIEW monitoring.health_score_history AS
SELECT
    captured_at,
    health_score,
    status,
    degraded_categories,
    critical_categories,
    category_scores,
    connection_pct,
    cache_hit_pct,
    max_dead_row_pct,
    xid_age_pct_of_freeze_max,
    checkpoint_req_pct,
    blocked_backends,
    replica_count,
    max_replay_lag_seconds
FROM monitoring.health_score_snapshot
ORDER BY captured_at DESC;

COMMENT ON VIEW monitoring.health_score_history IS
    'Stored health-score snapshots, newest first.';

COMMIT;
