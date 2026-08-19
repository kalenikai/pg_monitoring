-- Cumulative statement metrics from pg_stat_statements (all tracked columns).
--
-- Usage:
--   psql -d your_database -f sql/pg_stat_statements_metrics.sql
--
-- Prerequisites:
--   1. shared_preload_libraries includes pg_stat_statements (restart required)
--   2. CREATE EXTENSION pg_stat_statements;  (this script also ensures it)
--
-- Compatible with PostgreSQL 15+. Counters are cumulative since last reset;
-- sample periodically and compute deltas for rates.
-- Grant pg_read_all_stats / pg_monitor so a monitoring role can read other
-- users' statements. Query text is truncated in views.

BEGIN;

CREATE SCHEMA IF NOT EXISTS monitoring;
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

-- ---------------------------------------------------------------------------
-- Base: every pg_stat_statements metric, joined to database and role names
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.query_statements AS
SELECT
    now() AS captured_at,
    d.datname AS database_name,
    r.rolname AS user_name,
    s.userid,
    s.dbid,
    s.toplevel,
    s.queryid,
    s.plans,
    round(s.total_plan_time::numeric, 3) AS total_plan_ms,
    round(s.min_plan_time::numeric, 3) AS min_plan_ms,
    round(s.max_plan_time::numeric, 3) AS max_plan_ms,
    round(s.mean_plan_time::numeric, 3) AS mean_plan_ms,
    round(s.stddev_plan_time::numeric, 3) AS stddev_plan_ms,
    s.calls,
    round(s.total_exec_time::numeric, 3) AS total_exec_ms,
    round(s.min_exec_time::numeric, 3) AS min_exec_ms,
    round(s.max_exec_time::numeric, 3) AS max_exec_ms,
    round(s.mean_exec_time::numeric, 3) AS mean_exec_ms,
    round(s.stddev_exec_time::numeric, 3) AS stddev_exec_ms,
    CASE
        WHEN s.mean_exec_time = 0 THEN NULL
        ELSE round((s.stddev_exec_time / s.mean_exec_time)::numeric, 3)
    END AS exec_coeff_of_variation,
    round(
        (100.0 * s.total_exec_time
            / NULLIF(sum(s.total_exec_time) OVER (), 0))::numeric,
        2
    ) AS pct_total_exec_time,
    s.rows,
    CASE
        WHEN s.calls = 0 THEN NULL
        ELSE round((s.rows::numeric / s.calls), 2)
    END AS rows_per_call,
    s.shared_blks_hit,
    s.shared_blks_read,
    s.shared_blks_dirtied,
    s.shared_blks_written,
    CASE
        WHEN s.shared_blks_hit + s.shared_blks_read = 0 THEN NULL
        ELSE round(
            100.0 * s.shared_blks_hit::numeric
                / (s.shared_blks_hit + s.shared_blks_read),
            2
        )
    END AS shared_cache_hit_pct,
    s.local_blks_hit,
    s.local_blks_read,
    s.local_blks_dirtied,
    s.local_blks_written,
    s.temp_blks_read,
    s.temp_blks_written,
    round(s.blk_read_time::numeric, 3) AS blk_read_ms,
    round(s.blk_write_time::numeric, 3) AS blk_write_ms,
    round(s.temp_blk_read_time::numeric, 3) AS temp_blk_read_ms,
    round(s.temp_blk_write_time::numeric, 3) AS temp_blk_write_ms,
    s.wal_records,
    s.wal_fpi,
    s.wal_bytes,
    CASE
        WHEN s.calls = 0 THEN NULL
        ELSE round((s.wal_bytes::numeric / s.calls), 0)
    END AS wal_bytes_per_call,
    s.jit_functions,
    round(s.jit_generation_time::numeric, 3) AS jit_generation_ms,
    s.jit_inlining_count,
    round(s.jit_inlining_time::numeric, 3) AS jit_inlining_ms,
    s.jit_optimization_count,
    round(s.jit_optimization_time::numeric, 3) AS jit_optimization_ms,
    s.jit_emission_count,
    round(s.jit_emission_time::numeric, 3) AS jit_emission_ms,
    left(s.query, 2000) AS query
FROM pg_stat_statements s
JOIN pg_database d ON d.oid = s.dbid
JOIN pg_roles r ON r.oid = s.userid;

COMMENT ON VIEW monitoring.query_statements IS
    'All pg_stat_statements metrics per normalized query shape, with database and role names.';

-- ---------------------------------------------------------------------------
-- Instance rollup (sum of all tracked statements)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.statements_overview AS
SELECT
    now() AS captured_at,
    count(*) AS statement_shapes,
    count(*) FILTER (WHERE toplevel) AS toplevel_shapes,
    count(*) FILTER (WHERE NOT toplevel) AS nested_shapes,
    coalesce(sum(plans), 0) AS plans,
    round(coalesce(sum(total_plan_time), 0)::numeric, 2) AS total_plan_ms,
    coalesce(sum(calls), 0) AS calls,
    round(coalesce(sum(total_exec_time), 0)::numeric, 2) AS total_exec_ms,
    round(coalesce(avg(mean_exec_time), 0)::numeric, 3) AS avg_mean_exec_ms,
    round(coalesce(max(max_exec_time), 0)::numeric, 3) AS max_exec_ms,
    coalesce(sum(rows), 0) AS rows,
    coalesce(sum(shared_blks_hit), 0) AS shared_blks_hit,
    coalesce(sum(shared_blks_read), 0) AS shared_blks_read,
    coalesce(sum(shared_blks_dirtied), 0) AS shared_blks_dirtied,
    coalesce(sum(shared_blks_written), 0) AS shared_blks_written,
    CASE
        WHEN coalesce(sum(shared_blks_hit), 0) + coalesce(sum(shared_blks_read), 0) = 0
            THEN NULL
        ELSE round(
            100.0 * sum(shared_blks_hit)::numeric
                / (sum(shared_blks_hit) + sum(shared_blks_read)),
            2
        )
    END AS shared_cache_hit_pct,
    coalesce(sum(local_blks_hit), 0) AS local_blks_hit,
    coalesce(sum(local_blks_read), 0) AS local_blks_read,
    coalesce(sum(local_blks_dirtied), 0) AS local_blks_dirtied,
    coalesce(sum(local_blks_written), 0) AS local_blks_written,
    coalesce(sum(temp_blks_read), 0) AS temp_blks_read,
    coalesce(sum(temp_blks_written), 0) AS temp_blks_written,
    round(coalesce(sum(blk_read_time), 0)::numeric, 2) AS blk_read_ms,
    round(coalesce(sum(blk_write_time), 0)::numeric, 2) AS blk_write_ms,
    round(coalesce(sum(temp_blk_read_time), 0)::numeric, 2) AS temp_blk_read_ms,
    round(coalesce(sum(temp_blk_write_time), 0)::numeric, 2) AS temp_blk_write_ms,
    coalesce(sum(wal_records), 0) AS wal_records,
    coalesce(sum(wal_fpi), 0) AS wal_fpi,
    coalesce(sum(wal_bytes), 0) AS wal_bytes,
    pg_size_pretty(coalesce(sum(wal_bytes), 0)::bigint) AS wal_bytes_pretty,
    coalesce(sum(jit_functions), 0) AS jit_functions,
    round(coalesce(sum(jit_generation_time), 0)::numeric, 2) AS jit_generation_ms,
    coalesce(sum(jit_inlining_count), 0) AS jit_inlining_count,
    round(coalesce(sum(jit_inlining_time), 0)::numeric, 2) AS jit_inlining_ms,
    coalesce(sum(jit_optimization_count), 0) AS jit_optimization_count,
    round(coalesce(sum(jit_optimization_time), 0)::numeric, 2) AS jit_optimization_ms,
    coalesce(sum(jit_emission_count), 0) AS jit_emission_count,
    round(coalesce(sum(jit_emission_time), 0)::numeric, 2) AS jit_emission_ms
FROM pg_stat_statements;

COMMENT ON VIEW monitoring.statements_overview IS
    'Instance-wide totals across every metric exposed by pg_stat_statements.';

-- ---------------------------------------------------------------------------
-- Grouped rollups
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.statements_by_database AS
SELECT
    d.datname AS database_name,
    count(*) AS statement_shapes,
    coalesce(sum(s.calls), 0) AS calls,
    round(coalesce(sum(s.total_exec_time), 0)::numeric, 2) AS total_exec_ms,
    round(coalesce(avg(s.mean_exec_time), 0)::numeric, 3) AS avg_mean_exec_ms,
    coalesce(sum(s.rows), 0) AS rows,
    coalesce(sum(s.shared_blks_hit), 0) AS shared_blks_hit,
    coalesce(sum(s.shared_blks_read), 0) AS shared_blks_read,
    CASE
        WHEN coalesce(sum(s.shared_blks_hit), 0) + coalesce(sum(s.shared_blks_read), 0) = 0
            THEN NULL
        ELSE round(
            100.0 * sum(s.shared_blks_hit)::numeric
                / (sum(s.shared_blks_hit) + sum(s.shared_blks_read)),
            2
        )
    END AS shared_cache_hit_pct,
    coalesce(sum(s.temp_blks_read), 0) AS temp_blks_read,
    coalesce(sum(s.temp_blks_written), 0) AS temp_blks_written,
    coalesce(sum(s.wal_bytes), 0) AS wal_bytes,
    round(coalesce(sum(s.total_plan_time), 0)::numeric, 2) AS total_plan_ms
FROM pg_stat_statements s
JOIN pg_database d ON d.oid = s.dbid
GROUP BY d.datname;

COMMENT ON VIEW monitoring.statements_by_database IS
    'Per-database rollup of calls, exec/plan time, cache, temp I/O, and WAL.';

CREATE OR REPLACE VIEW monitoring.statements_by_user AS
SELECT
    r.rolname AS user_name,
    count(*) AS statement_shapes,
    coalesce(sum(s.calls), 0) AS calls,
    round(coalesce(sum(s.total_exec_time), 0)::numeric, 2) AS total_exec_ms,
    round(coalesce(avg(s.mean_exec_time), 0)::numeric, 3) AS avg_mean_exec_ms,
    coalesce(sum(s.rows), 0) AS rows,
    coalesce(sum(s.shared_blks_hit), 0) AS shared_blks_hit,
    coalesce(sum(s.shared_blks_read), 0) AS shared_blks_read,
    CASE
        WHEN coalesce(sum(s.shared_blks_hit), 0) + coalesce(sum(s.shared_blks_read), 0) = 0
            THEN NULL
        ELSE round(
            100.0 * sum(s.shared_blks_hit)::numeric
                / (sum(s.shared_blks_hit) + sum(s.shared_blks_read)),
            2
        )
    END AS shared_cache_hit_pct,
    coalesce(sum(s.temp_blks_written), 0) AS temp_blks_written,
    coalesce(sum(s.wal_bytes), 0) AS wal_bytes
FROM pg_stat_statements s
JOIN pg_roles r ON r.oid = s.userid
GROUP BY r.rolname;

COMMENT ON VIEW monitoring.statements_by_user IS
    'Per-role rollup of calls, exec time, cache, temp writes, and WAL.';

-- ---------------------------------------------------------------------------
-- Ranked diagnostic views
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.statements_top_by_total_time AS
SELECT *
FROM monitoring.query_statements
WHERE query NOT ILIKE '%pg_stat_statements%'
ORDER BY total_exec_ms DESC;

COMMENT ON VIEW monitoring.statements_top_by_total_time IS
    'Query shapes ranked by cumulative execution time (biggest aggregate load).';

CREATE OR REPLACE VIEW monitoring.statements_top_by_mean_time AS
SELECT *
FROM monitoring.query_statements
WHERE calls >= 10
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY mean_exec_ms DESC;

COMMENT ON VIEW monitoring.statements_top_by_mean_time IS
    'Query shapes ranked by mean execution time (filters one-off noise with calls >= 10).';

CREATE OR REPLACE VIEW monitoring.statements_top_by_calls AS
SELECT *
FROM monitoring.query_statements
WHERE query NOT ILIKE '%pg_stat_statements%'
ORDER BY calls DESC;

COMMENT ON VIEW monitoring.statements_top_by_calls IS
    'Query shapes ranked by call count (hot paths / N+1 patterns).';

CREATE OR REPLACE VIEW monitoring.statements_cache_and_io AS
SELECT *
FROM monitoring.query_statements
WHERE (shared_blks_read + temp_blks_read + temp_blks_written
        + local_blks_read + local_blks_written) > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY shared_blks_read DESC, temp_blks_written DESC;

COMMENT ON VIEW monitoring.statements_cache_and_io IS
    'Statements with buffer reads or temp/local I/O pressure.';

CREATE OR REPLACE VIEW monitoring.statements_latency_variance AS
SELECT *
FROM monitoring.query_statements
WHERE calls >= 50
  AND mean_exec_ms > 1
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY exec_coeff_of_variation DESC NULLS LAST;

COMMENT ON VIEW monitoring.statements_latency_variance IS
    'Unstable latency: high stddev relative to mean (calls >= 50, mean > 1ms).';

CREATE OR REPLACE VIEW monitoring.statements_wal_heavy AS
SELECT *
FROM monitoring.query_statements
WHERE wal_bytes > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY wal_bytes DESC;

COMMENT ON VIEW monitoring.statements_wal_heavy IS
    'WAL-heavy writers ranked by wal_bytes.';

CREATE OR REPLACE VIEW monitoring.statements_temp_heavy AS
SELECT *
FROM monitoring.query_statements
WHERE (temp_blks_read + temp_blks_written) > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY temp_blks_written DESC, temp_blks_read DESC;

COMMENT ON VIEW monitoring.statements_temp_heavy IS
    'Statements spilling to temporary files (sort/hash work_mem pressure).';

CREATE OR REPLACE VIEW monitoring.statements_jit AS
SELECT *
FROM monitoring.query_statements
WHERE jit_functions > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY jit_generation_ms DESC;

COMMENT ON VIEW monitoring.statements_jit IS
    'Statements that used JIT compilation, ranked by generation time.';

CREATE OR REPLACE VIEW monitoring.statements_planning AS
SELECT *
FROM monitoring.query_statements
WHERE plans > 0
  AND total_plan_ms > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY total_plan_ms DESC;

COMMENT ON VIEW monitoring.statements_planning IS
    'Planning-time metrics (populated when pg_stat_statements.track_planning is on).';

-- ---------------------------------------------------------------------------
-- Exporter-friendly gauges (numeric + JSON labels)
-- ---------------------------------------------------------------------------

CREATE OR REPLACE VIEW monitoring.statements_gauges AS
WITH overview AS (
    SELECT * FROM monitoring.statements_overview
),
scalars AS (
    SELECT * FROM (
        SELECT 'pg_stat_statements_shapes'::text AS metric,
               '{}'::jsonb AS labels,
               statement_shapes::numeric AS value
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_toplevel_shapes', '{}'::jsonb, toplevel_shapes
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_nested_shapes', '{}'::jsonb, nested_shapes
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_calls', '{}'::jsonb, calls
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_plans', '{}'::jsonb, plans
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_total_exec_ms', '{}'::jsonb, total_exec_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_total_plan_ms', '{}'::jsonb, total_plan_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_avg_mean_exec_ms', '{}'::jsonb, avg_mean_exec_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_max_exec_ms', '{}'::jsonb, max_exec_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_rows', '{}'::jsonb, rows
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_shared_blks_hit', '{}'::jsonb, shared_blks_hit
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_shared_blks_read', '{}'::jsonb, shared_blks_read
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_shared_blks_dirtied', '{}'::jsonb, shared_blks_dirtied
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_shared_blks_written', '{}'::jsonb, shared_blks_written
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_shared_cache_hit_pct', '{}'::jsonb,
               COALESCE(shared_cache_hit_pct, 0)
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_local_blks_hit', '{}'::jsonb, local_blks_hit
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_local_blks_read', '{}'::jsonb, local_blks_read
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_local_blks_dirtied', '{}'::jsonb, local_blks_dirtied
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_local_blks_written', '{}'::jsonb, local_blks_written
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_temp_blks_read', '{}'::jsonb, temp_blks_read
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_temp_blks_written', '{}'::jsonb, temp_blks_written
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_blk_read_ms', '{}'::jsonb, blk_read_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_blk_write_ms', '{}'::jsonb, blk_write_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_temp_blk_read_ms', '{}'::jsonb, temp_blk_read_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_temp_blk_write_ms', '{}'::jsonb, temp_blk_write_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_wal_records', '{}'::jsonb, wal_records
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_wal_fpi', '{}'::jsonb, wal_fpi
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_wal_bytes', '{}'::jsonb, wal_bytes
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_functions', '{}'::jsonb, jit_functions
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_generation_ms', '{}'::jsonb, jit_generation_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_inlining_count', '{}'::jsonb, jit_inlining_count
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_inlining_ms', '{}'::jsonb, jit_inlining_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_optimization_count', '{}'::jsonb, jit_optimization_count
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_optimization_ms', '{}'::jsonb, jit_optimization_ms
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_emission_count', '{}'::jsonb, jit_emission_count
        FROM overview
        UNION ALL
        SELECT 'pg_stat_statements_jit_emission_ms', '{}'::jsonb, jit_emission_ms
        FROM overview
    ) s
),
by_database AS (
    SELECT
        'pg_stat_statements_calls_by_database'::text AS metric,
        jsonb_build_object('database', database_name) AS labels,
        calls::numeric AS value
    FROM monitoring.statements_by_database
    UNION ALL
    SELECT
        'pg_stat_statements_total_exec_ms_by_database',
        jsonb_build_object('database', database_name),
        total_exec_ms
    FROM monitoring.statements_by_database
    UNION ALL
    SELECT
        'pg_stat_statements_shared_cache_hit_pct_by_database',
        jsonb_build_object('database', database_name),
        COALESCE(shared_cache_hit_pct, 0)
    FROM monitoring.statements_by_database
    UNION ALL
    SELECT
        'pg_stat_statements_wal_bytes_by_database',
        jsonb_build_object('database', database_name),
        wal_bytes
    FROM monitoring.statements_by_database
),
by_user AS (
    SELECT
        'pg_stat_statements_calls_by_user'::text AS metric,
        jsonb_build_object('user', user_name) AS labels,
        calls::numeric AS value
    FROM monitoring.statements_by_user
    UNION ALL
    SELECT
        'pg_stat_statements_total_exec_ms_by_user',
        jsonb_build_object('user', user_name),
        total_exec_ms
    FROM monitoring.statements_by_user
)
SELECT metric, labels, value FROM scalars
UNION ALL
SELECT metric, labels, value FROM by_database
UNION ALL
SELECT metric, labels, value FROM by_user;

COMMENT ON VIEW monitoring.statements_gauges IS
    'Numeric gauges with JSON labels for exporters; scrape and rate the counters.';

-- ---------------------------------------------------------------------------
-- Snapshots (all metrics) for delta / rate calculation
-- ---------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS monitoring.statements_snapshot (
    captured_at timestamptz NOT NULL,
    userid oid NOT NULL,
    dbid oid NOT NULL,
    toplevel boolean NOT NULL,
    queryid bigint NOT NULL,
    database_name name,
    user_name name,
    query text,
    plans bigint NOT NULL,
    total_plan_time double precision NOT NULL,
    min_plan_time double precision NOT NULL,
    max_plan_time double precision NOT NULL,
    mean_plan_time double precision NOT NULL,
    stddev_plan_time double precision NOT NULL,
    calls bigint NOT NULL,
    total_exec_time double precision NOT NULL,
    min_exec_time double precision NOT NULL,
    max_exec_time double precision NOT NULL,
    mean_exec_time double precision NOT NULL,
    stddev_exec_time double precision NOT NULL,
    rows bigint NOT NULL,
    shared_blks_hit bigint NOT NULL,
    shared_blks_read bigint NOT NULL,
    shared_blks_dirtied bigint NOT NULL,
    shared_blks_written bigint NOT NULL,
    local_blks_hit bigint NOT NULL,
    local_blks_read bigint NOT NULL,
    local_blks_dirtied bigint NOT NULL,
    local_blks_written bigint NOT NULL,
    temp_blks_read bigint NOT NULL,
    temp_blks_written bigint NOT NULL,
    blk_read_time double precision NOT NULL,
    blk_write_time double precision NOT NULL,
    temp_blk_read_time double precision NOT NULL,
    temp_blk_write_time double precision NOT NULL,
    wal_records bigint NOT NULL,
    wal_fpi bigint NOT NULL,
    wal_bytes numeric NOT NULL,
    jit_functions bigint NOT NULL,
    jit_generation_time double precision NOT NULL,
    jit_inlining_count bigint NOT NULL,
    jit_inlining_time double precision NOT NULL,
    jit_optimization_count bigint NOT NULL,
    jit_optimization_time double precision NOT NULL,
    jit_emission_count bigint NOT NULL,
    jit_emission_time double precision NOT NULL,
    PRIMARY KEY (captured_at, userid, dbid, toplevel, queryid)
);

CREATE TABLE IF NOT EXISTS monitoring.statements_overview_snapshot (
    captured_at timestamptz NOT NULL PRIMARY KEY,
    statement_shapes bigint NOT NULL,
    calls bigint NOT NULL,
    plans bigint NOT NULL,
    total_exec_ms numeric NOT NULL,
    total_plan_ms numeric NOT NULL,
    rows bigint NOT NULL,
    shared_blks_hit bigint NOT NULL,
    shared_blks_read bigint NOT NULL,
    shared_cache_hit_pct numeric,
    temp_blks_read bigint NOT NULL,
    temp_blks_written bigint NOT NULL,
    blk_read_ms numeric NOT NULL,
    blk_write_ms numeric NOT NULL,
    wal_bytes numeric NOT NULL,
    jit_functions bigint NOT NULL
);

CREATE INDEX IF NOT EXISTS statements_snapshot_queryid_idx
    ON monitoring.statements_snapshot (queryid, captured_at DESC);

CREATE INDEX IF NOT EXISTS statements_snapshot_captured_idx
    ON monitoring.statements_snapshot (captured_at DESC);

CREATE OR REPLACE FUNCTION monitoring.capture_statements_snapshot()
RETURNS timestamptz
LANGUAGE plpgsql
AS $$
DECLARE
    ts timestamptz := clock_timestamp();
BEGIN
    INSERT INTO monitoring.statements_snapshot (
        captured_at,
        userid,
        dbid,
        toplevel,
        queryid,
        database_name,
        user_name,
        query,
        plans,
        total_plan_time,
        min_plan_time,
        max_plan_time,
        mean_plan_time,
        stddev_plan_time,
        calls,
        total_exec_time,
        min_exec_time,
        max_exec_time,
        mean_exec_time,
        stddev_exec_time,
        rows,
        shared_blks_hit,
        shared_blks_read,
        shared_blks_dirtied,
        shared_blks_written,
        local_blks_hit,
        local_blks_read,
        local_blks_dirtied,
        local_blks_written,
        temp_blks_read,
        temp_blks_written,
        blk_read_time,
        blk_write_time,
        temp_blk_read_time,
        temp_blk_write_time,
        wal_records,
        wal_fpi,
        wal_bytes,
        jit_functions,
        jit_generation_time,
        jit_inlining_count,
        jit_inlining_time,
        jit_optimization_count,
        jit_optimization_time,
        jit_emission_count,
        jit_emission_time
    )
    SELECT
        ts,
        s.userid,
        s.dbid,
        s.toplevel,
        s.queryid,
        d.datname,
        r.rolname,
        left(s.query, 2000),
        s.plans,
        s.total_plan_time,
        s.min_plan_time,
        s.max_plan_time,
        s.mean_plan_time,
        s.stddev_plan_time,
        s.calls,
        s.total_exec_time,
        s.min_exec_time,
        s.max_exec_time,
        s.mean_exec_time,
        s.stddev_exec_time,
        s.rows,
        s.shared_blks_hit,
        s.shared_blks_read,
        s.shared_blks_dirtied,
        s.shared_blks_written,
        s.local_blks_hit,
        s.local_blks_read,
        s.local_blks_dirtied,
        s.local_blks_written,
        s.temp_blks_read,
        s.temp_blks_written,
        s.blk_read_time,
        s.blk_write_time,
        s.temp_blk_read_time,
        s.temp_blk_write_time,
        s.wal_records,
        s.wal_fpi,
        s.wal_bytes,
        s.jit_functions,
        s.jit_generation_time,
        s.jit_inlining_count,
        s.jit_inlining_time,
        s.jit_optimization_count,
        s.jit_optimization_time,
        s.jit_emission_count,
        s.jit_emission_time
    FROM pg_stat_statements s
    JOIN pg_database d ON d.oid = s.dbid
    JOIN pg_roles r ON r.oid = s.userid;

    INSERT INTO monitoring.statements_overview_snapshot (
        captured_at,
        statement_shapes,
        calls,
        plans,
        total_exec_ms,
        total_plan_ms,
        rows,
        shared_blks_hit,
        shared_blks_read,
        shared_cache_hit_pct,
        temp_blks_read,
        temp_blks_written,
        blk_read_ms,
        blk_write_ms,
        wal_bytes,
        jit_functions
    )
    SELECT
        ts,
        statement_shapes,
        calls,
        plans,
        total_exec_ms,
        total_plan_ms,
        rows,
        shared_blks_hit,
        shared_blks_read,
        shared_cache_hit_pct,
        temp_blks_read,
        temp_blks_written,
        blk_read_ms,
        blk_write_ms,
        wal_bytes,
        jit_functions
    FROM monitoring.statements_overview;

    RETURN ts;
END;
$$;

COMMENT ON FUNCTION monitoring.capture_statements_snapshot() IS
    'Store one sample of every pg_stat_statements row plus instance overview totals.';

CREATE OR REPLACE FUNCTION monitoring.prune_statements_snapshots(older_than interval DEFAULT interval '7 days')
RETURNS bigint
LANGUAGE plpgsql
AS $$
DECLARE
    deleted bigint := 0;
    n bigint;
BEGIN
    DELETE FROM monitoring.statements_snapshot
    WHERE captured_at < clock_timestamp() - older_than;
    GET DIAGNOSTICS n = ROW_COUNT;
    deleted := deleted + n;

    DELETE FROM monitoring.statements_overview_snapshot
    WHERE captured_at < clock_timestamp() - older_than;
    GET DIAGNOSTICS n = ROW_COUNT;
    deleted := deleted + n;

    RETURN deleted;
END;
$$;

COMMENT ON FUNCTION monitoring.prune_statements_snapshots(interval) IS
    'Delete statement snapshot rows older than the given interval (default 7 days).';

CREATE OR REPLACE VIEW monitoring.statements_snapshot_delta AS
WITH bounds AS (
    SELECT DISTINCT captured_at
    FROM monitoring.statements_snapshot
    ORDER BY captured_at DESC
    LIMIT 2
),
times AS (
    SELECT min(captured_at) AS t0, max(captured_at) AS t1
    FROM bounds
),
joined AS (
    SELECT
        coalesce(b.database_name, a.database_name) AS database_name,
        coalesce(b.user_name, a.user_name) AS user_name,
        coalesce(b.queryid, a.queryid) AS queryid,
        coalesce(b.query, a.query) AS query,
        a.calls AS calls_t0,
        b.calls AS calls_t1,
        a.total_exec_time AS time_t0,
        b.total_exec_time AS time_t1,
        a.rows AS rows_t0,
        b.rows AS rows_t1,
        a.shared_blks_hit AS hit_t0,
        b.shared_blks_hit AS hit_t1,
        a.shared_blks_read AS read_t0,
        b.shared_blks_read AS read_t1,
        a.temp_blks_written AS temp_w_t0,
        b.temp_blks_written AS temp_w_t1,
        a.wal_bytes AS wal_t0,
        b.wal_bytes AS wal_t1,
        extract(epoch FROM (t.t1 - t.t0)) AS seconds,
        t.t0 AS from_captured_at,
        t.t1 AS to_captured_at
    FROM times t
    JOIN monitoring.statements_snapshot b ON b.captured_at = t.t1
    LEFT JOIN monitoring.statements_snapshot a
        ON a.captured_at = t.t0
       AND a.queryid = b.queryid
       AND a.dbid = b.dbid
       AND a.userid = b.userid
       AND a.toplevel = b.toplevel
)
SELECT
    from_captured_at,
    to_captured_at,
    database_name,
    user_name,
    queryid,
    left(query, 2000) AS query,
    greatest(calls_t1 - coalesce(calls_t0, 0), 0) AS delta_calls,
    round(greatest(time_t1 - coalesce(time_t0, 0), 0)::numeric, 3) AS delta_exec_ms,
    greatest(rows_t1 - coalesce(rows_t0, 0), 0) AS delta_rows,
    greatest(hit_t1 - coalesce(hit_t0, 0), 0) AS delta_shared_blks_hit,
    greatest(read_t1 - coalesce(read_t0, 0), 0) AS delta_shared_blks_read,
    greatest(temp_w_t1 - coalesce(temp_w_t0, 0), 0) AS delta_temp_blks_written,
    greatest(wal_t1 - coalesce(wal_t0, 0), 0) AS delta_wal_bytes,
    round(
        (greatest(calls_t1 - coalesce(calls_t0, 0), 0) / nullif(seconds, 0))::numeric,
        3
    ) AS calls_per_sec,
    round(
        (greatest(time_t1 - coalesce(time_t0, 0), 0) / nullif(seconds, 0))::numeric,
        3
    ) AS exec_ms_per_sec
FROM joined
WHERE greatest(time_t1 - coalesce(time_t0, 0), 0) > 0
   OR greatest(calls_t1 - coalesce(calls_t0, 0), 0) > 0;

COMMENT ON VIEW monitoring.statements_snapshot_delta IS
    'Deltas between the two most recent statement snapshots (rates need / seconds).';

COMMIT;
