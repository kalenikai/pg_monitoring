#!/usr/bin/env bash
set -euo pipefail

PSQL_BIN="${PSQL_BIN:-psql}"
PGDATABASE="${PGDATABASE:-postgres}"
PGUSER="${PGUSER:-postgres}"
LOG_FILE="${PG_MONITORING_LOG_FILE:-/var/log/pg_monitoring.log}"

timestamp() {
  date --iso-8601=seconds
}

{
  echo "[$(timestamp)] Starting PostgreSQL monitoring check"
  "${PSQL_BIN}" -X -v ON_ERROR_STOP=1 -d "${PGDATABASE}" -U "${PGUSER}" <<'SQL'
SELECT
  now() AS collected_at,
  datname,
  numbackends,
  xact_commit,
  xact_rollback,
  blks_read,
  blks_hit,
  deadlocks
FROM pg_stat_database
WHERE datname = current_database();
SQL
  echo "[$(timestamp)] Finished PostgreSQL monitoring check"
} >>"${LOG_FILE}" 2>&1
