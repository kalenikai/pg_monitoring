#!/usr/bin/env bash
# Verify pg_stat_activity is readable and print sample metrics.
# Usage: DATABASE_URL=postgres://... ./scripts/check_pg_stat_activity.sh
#    or: ./scripts/check_pg_stat_activity.sh "host=... dbname=... user=..."

set -euo pipefail

CONN="${1:-${DATABASE_URL:-}}"
if [[ -z "${CONN}" ]]; then
  echo "Usage: DATABASE_URL=... $0" >&2
  echo "   or: $0 \"host=... dbname=... user=...\"" >&2
  exit 1
fi

psql "${CONN}" -v ON_ERROR_STOP=1 <<'SQL'
\echo '== server =='
SELECT version();

\echo '== activity tracking =='
SELECT name, setting
FROM pg_settings
WHERE name IN (
    'track_activities',
    'track_activity_query_size',
    'max_connections',
    'superuser_reserved_connections'
)
ORDER BY name;

\echo '== overview =='
SELECT
    count(*) AS backends_total,
    count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    current_setting('max_connections')::int AS max_connections
FROM pg_stat_activity;

\echo '== by state =='
SELECT COALESCE(state, 'background') AS state, count(*) AS session_count
FROM pg_stat_activity
GROUP BY COALESCE(state, 'background')
ORDER BY session_count DESC;

\echo '== wait events (top 10) =='
SELECT
    COALESCE(wait_event_type, 'CPU or not waiting') AS wait_event_type,
    COALESCE(wait_event, 'CPU or not waiting') AS wait_event,
    count(*) AS session_count
FROM pg_stat_activity
GROUP BY 1, 2
ORDER BY session_count DESC
LIMIT 10;
SQL
