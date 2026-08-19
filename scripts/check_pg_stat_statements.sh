#!/usr/bin/env bash
# Verify pg_stat_statements is available and print sample metrics.
# Usage: DATABASE_URL=postgres://... ./scripts/check_pg_stat_statements.sh
#    or: ./scripts/check_pg_stat_statements.sh "host=... dbname=... user=..."

set -euo pipefail

CONN="${1:-${DATABASE_URL:-}}"
if [[ -z "${CONN}" ]]; then
  echo "Usage: DATABASE_URL=... $0" >&2
  echo "   or: $0 \"host=... dbname=... user=...\"" >&2
  exit 1
fi

psql "${CONN}" -v ON_ERROR_STOP=1 <<'SQL'
\echo '== shared_preload_libraries =='
SELECT setting AS shared_preload_libraries
FROM pg_settings
WHERE name = 'shared_preload_libraries';

\echo '== extension =='
SELECT extname, extversion
FROM pg_extension
WHERE extname = 'pg_stat_statements';

\echo '== settings =='
SELECT name, setting
FROM pg_settings
WHERE name LIKE 'pg_stat_statements%'
ORDER BY name;

\echo '== tracked shapes =='
SELECT count(*) AS tracked_statements
FROM pg_stat_statements;

\echo '== sample top queries by total_exec_time =='
SELECT
    left(query, 80) AS query,
    calls,
    round(total_exec_time::numeric, 1) AS total_ms,
    round(mean_exec_time::numeric, 2) AS mean_ms,
    shared_blks_hit,
    shared_blks_read,
    wal_bytes
FROM pg_stat_statements
ORDER BY total_exec_time DESC
LIMIT 5;
SQL
