-- Minimal schema for sampling pg_stat_statements over time.
CREATE TABLE IF NOT EXISTS pss_snapshot (
  captured_at      timestamptz NOT NULL DEFAULT clock_timestamp(),
  queryid          bigint NOT NULL,
  dbid             oid NOT NULL,
  userid           oid NOT NULL,
  query            text,
  calls            bigint NOT NULL,
  total_exec_time  double precision NOT NULL,
  rows             bigint NOT NULL,
  shared_blks_hit  bigint NOT NULL,
  shared_blks_read bigint NOT NULL,
  wal_bytes        bigint,
  PRIMARY KEY (captured_at, queryid, dbid, userid)
);

CREATE INDEX IF NOT EXISTS pss_snapshot_queryid_idx
  ON pss_snapshot (queryid, captured_at DESC);

-- Capture one sample
INSERT INTO pss_snapshot (
  queryid, dbid, userid, query, calls, total_exec_time, rows,
  shared_blks_hit, shared_blks_read, wal_bytes
)
SELECT
  queryid,
  dbid,
  userid,
  query,
  calls,
  total_exec_time,
  rows,
  shared_blks_hit,
  shared_blks_read,
  wal_bytes
FROM pg_stat_statements;
