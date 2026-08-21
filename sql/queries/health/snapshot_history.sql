-- Recent health-score snapshots.
-- Usage: psql -d your_database -f sql/queries/health/snapshot_history.sql

SELECT
    captured_at,
    health_score,
    status,
    degraded_categories,
    critical_categories,
    connection_pct,
    cache_hit_pct,
    max_dead_row_pct,
    xid_age_pct_of_freeze_max,
    checkpoint_req_pct,
    blocked_backends,
    replica_count,
    max_replay_lag_seconds
FROM monitoring.health_score_history
LIMIT 50;
