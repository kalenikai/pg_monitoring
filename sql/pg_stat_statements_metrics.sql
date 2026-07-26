-- Optional PostgreSQL query performance metrics backed by pg_stat_statements.
--
-- Prerequisites:
--   1. Add pg_stat_statements to shared_preload_libraries.
--   2. Restart PostgreSQL.
--   3. Run: CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
--   4. Run this file in each database you want to monitor.

BEGIN;

CREATE SCHEMA IF NOT EXISTS monitoring;
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

CREATE OR REPLACE VIEW monitoring.query_performance AS
SELECT
    d.datname AS database_name,
    r.rolname AS user_name,
    s.queryid,
    s.calls,
    round(s.total_exec_time::numeric, 2) AS total_exec_ms,
    round(s.mean_exec_time::numeric, 2) AS mean_exec_ms,
    round(s.max_exec_time::numeric, 2) AS max_exec_ms,
    round(s.stddev_exec_time::numeric, 2) AS stddev_exec_ms,
    s.rows,
    s.shared_blks_hit,
    s.shared_blks_read,
    CASE
        WHEN s.shared_blks_hit + s.shared_blks_read = 0 THEN NULL
        ELSE round(100 * s.shared_blks_hit::numeric / (s.shared_blks_hit + s.shared_blks_read), 2)
    END AS shared_cache_hit_pct,
    s.temp_blks_read,
    s.temp_blks_written,
    s.blk_read_time AS block_read_ms,
    s.blk_write_time AS block_write_ms,
    left(s.query, 2000) AS query
FROM pg_stat_statements s
JOIN pg_database d ON d.oid = s.dbid
JOIN pg_roles r ON r.oid = s.userid
ORDER BY s.total_exec_time DESC;

COMMENT ON VIEW monitoring.query_performance IS
    'Statement-level latency, block IO, cache hit ratio, and temporary block counters from pg_stat_statements.';

COMMIT;
