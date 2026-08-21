-- Tables contributing most to storage / maintenance score pressure.
-- Usage: psql -d your_database -f sql/queries/health/bloated_tables.sql

SELECT
    schemaname AS schema_name,
    relname AS table_name,
    n_live_tup AS estimated_live_rows,
    n_dead_tup AS estimated_dead_rows,
    CASE
        WHEN n_live_tup + n_dead_tup = 0 THEN 0
        ELSE round(100 * n_dead_tup::numeric / (n_live_tup + n_dead_tup), 2)
    END AS dead_row_pct,
    last_vacuum,
    last_autovacuum,
    vacuum_count,
    autovacuum_count,
    pg_size_pretty(pg_total_relation_size(relid)) AS total_size
FROM pg_stat_user_tables
WHERE n_live_tup + n_dead_tup > 0
ORDER BY dead_row_pct DESC, n_dead_tup DESC
LIMIT 25;
