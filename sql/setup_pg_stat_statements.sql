-- Setup checklist for pg_stat_statements performance metrics.
-- Run as a role that can create extensions. Config changes need a restart.

-- 1) Confirm shared_preload_libraries includes pg_stat_statements
SELECT name, setting
FROM pg_settings
WHERE name = 'shared_preload_libraries';

-- 2) Create the extension (idempotent)
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

-- 3) Inspect related settings
SELECT name, setting, unit, short_desc
FROM pg_settings
WHERE name LIKE 'pg_stat_statements%'
   OR name IN ('track_io_timing', 'track_functions')
ORDER BY name;

-- 4) Smoke test: view should be queryable
SELECT count(*) AS tracked_statements
FROM pg_stat_statements;

-- Optional (PG 14+): allow monitoring role to read stats without superuser
-- GRANT pg_read_all_stats TO monitoring_user;
-- GRANT pg_monitor TO monitoring_user;
