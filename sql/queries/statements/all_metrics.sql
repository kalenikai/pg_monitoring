-- All metrics for every tracked statement (requires install script).
-- Or query pg_stat_statements directly without the monitoring schema.
SELECT
    d.datname AS database_name,
    r.rolname AS user_name,
    s.queryid,
    s.toplevel,
    s.plans,
    round(s.total_plan_time::numeric, 2) AS total_plan_ms,
    round(s.mean_plan_time::numeric, 2) AS mean_plan_ms,
    s.calls,
    round(s.total_exec_time::numeric, 2) AS total_exec_ms,
    round(s.mean_exec_time::numeric, 2) AS mean_exec_ms,
    round(s.min_exec_time::numeric, 2) AS min_exec_ms,
    round(s.max_exec_time::numeric, 2) AS max_exec_ms,
    round(s.stddev_exec_time::numeric, 2) AS stddev_exec_ms,
    s.rows,
    s.shared_blks_hit,
    s.shared_blks_read,
    s.shared_blks_dirtied,
    s.shared_blks_written,
    round(
        (100.0 * s.shared_blks_hit
            / nullif(s.shared_blks_hit + s.shared_blks_read, 0))::numeric,
        2
    ) AS shared_hit_pct,
    s.local_blks_hit,
    s.local_blks_read,
    s.local_blks_dirtied,
    s.local_blks_written,
    s.temp_blks_read,
    s.temp_blks_written,
    round(s.blk_read_time::numeric, 2) AS blk_read_ms,
    round(s.blk_write_time::numeric, 2) AS blk_write_ms,
    round(s.temp_blk_read_time::numeric, 2) AS temp_blk_read_ms,
    round(s.temp_blk_write_time::numeric, 2) AS temp_blk_write_ms,
    s.wal_records,
    s.wal_fpi,
    s.wal_bytes,
    s.jit_functions,
    round(s.jit_generation_time::numeric, 2) AS jit_generation_ms,
    s.jit_inlining_count,
    round(s.jit_inlining_time::numeric, 2) AS jit_inlining_ms,
    s.jit_optimization_count,
    round(s.jit_optimization_time::numeric, 2) AS jit_optimization_ms,
    s.jit_emission_count,
    round(s.jit_emission_time::numeric, 2) AS jit_emission_ms,
    left(s.query, 200) AS query
FROM pg_stat_statements s
JOIN pg_database d ON d.oid = s.dbid
JOIN pg_roles r ON r.oid = s.userid
WHERE s.query NOT ILIKE '%pg_stat_statements%'
ORDER BY s.total_exec_time DESC
LIMIT 50;
