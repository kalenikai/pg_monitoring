#!/usr/bin/env bash
# Verify the PostgreSQL health score pack and print a sample scorecard.
# Usage: DATABASE_URL=postgres://... ./scripts/check_health_score.sh
#    or: ./scripts/check_health_score.sh "host=... dbname=... user=..."

set -euo pipefail

CONN="${1:-${DATABASE_URL:-}}"
if [[ -z "${CONN}" ]]; then
  echo "Usage: DATABASE_URL=... $0" >&2
  echo "   or: $0 \"host=... dbname=... user=...\"" >&2
  exit 1
fi

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"

psql "${CONN}" -v ON_ERROR_STOP=1 -f "${ROOT}/sql/health_score.sql" >/dev/null

psql "${CONN}" -v ON_ERROR_STOP=1 <<'SQL'
\echo '== server =='
SELECT version();

\echo '== health score =='
SELECT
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
    replica_count
FROM monitoring.health_score;

\echo '== categories =='
SELECT category, weight, score, status
FROM monitoring.health_score_categories
ORDER BY score ASC, category;

\echo '== recommendations =='
SELECT severity, category, rule_id, finding
FROM monitoring.health_score_recommendations
ORDER BY priority
LIMIT 10;

\echo '== snapshot =='
SELECT monitoring.capture_health_score_snapshot() AS captured_at;
SELECT count(*) AS snapshot_rows FROM monitoring.health_score_snapshot;
SQL
