# How to use pg_stat_statements for performance metrics

`pg_stat_statements` is the standard PostgreSQL extension for aggregated SQL performance metrics. It tracks normalized query shapes (literals replaced with `$1`, `$2`, …) and accumulates counters since the last reset or since the statement first appeared in the in-memory hash.

It does **not** store per-execution history or time-bucketed series. Monitoring tools (and the snapshot pattern below) sample the view and compute deltas.

## 1. Enable the extension

### Config (requires restart)

```ini
# postgresql.conf
shared_preload_libraries = 'pg_stat_statements'

# Optional tuning
pg_stat_statements.max = 10000          # tracked unique query shapes (default 5000)
pg_stat_statements.track = all          # none | top | all
pg_stat_statements.track_utility = on   # DDL / utility commands
pg_stat_statements.track_planning = off # planning time; can add overhead under high concurrency
```

On managed Postgres (RDS, Cloud SQL, Azure, Neon, Supabase, etc.), set the equivalent parameter in the console / parameter group, then restart or wait for a maintenance window.

### Create the extension

```sql
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;
```

Verify:

```sql
SELECT * FROM pg_extension WHERE extname = 'pg_stat_statements';

SELECT name, setting
FROM pg_settings
WHERE name LIKE 'pg_stat_statements%'
   OR name = 'shared_preload_libraries';
```

If `CREATE EXTENSION` works but the view is empty / errors about the library, `shared_preload_libraries` is not set correctly.

## 2. Core metrics

| Column | Meaning |
|--------|---------|
| `queryid` | Stable hash for the normalized statement |
| `query` | Normalized SQL text |
| `calls` | Executions since tracking started for this entry |
| `total_exec_time` | Cumulative execution time (ms) |
| `mean_exec_time` | Average execution time (ms) |
| `min_exec_time` / `max_exec_time` | Range (ms) |
| `stddev_exec_time` | Latency variance (ms) |
| `rows` | Total rows returned/affected |
| `shared_blks_hit` | Blocks found in shared buffers |
| `shared_blks_read` | Blocks read from OS / disk |
| `temp_blks_read` / `temp_blks_written` | Temp file I/O (sorts, hashes spilling) |
| `wal_records` / `wal_bytes` | WAL generated (PG 14+) |
| `total_plan_time` / `mean_plan_time` | Planning time if `track_planning` is on (PG 14+) |

Times are milliseconds. Percent of total DB time is usually computed as:

```text
100 * total_exec_time / SUM(total_exec_time) OVER ()
```

## 3. How to interpret results

Use **three different rankings** — they answer different questions:

1. **`ORDER BY total_exec_time DESC`** — where CPU / wait time goes in aggregate (includes cheap but frequent queries).
2. **`ORDER BY mean_exec_time DESC` + `calls` filter** — user-facing slow queries.
3. **`ORDER BY calls DESC`** — hot paths and possible N+1 / chatty ORMs.

Also check:

- **Low cache hit ratio** (`shared_blks_hit / (hit + read)`) → sequential scans, undersized `shared_buffers`, or cold working set.
- **High `temp_blks_*`** → work_mem too small or large sorts/hashes.
- **High `stddev_exec_time` relative to mean** → lock waits, plan flips, or data skew.
- **High `wal_bytes`** → heavy writers / write amplification.

## 4. Snapshot deltas (rates over time)

Because counters are cumulative, take periodic snapshots and subtract:

```sql
-- Example: store a snapshot
CREATE TABLE IF NOT EXISTS pss_snapshot (
  captured_at timestamptz NOT NULL DEFAULT now(),
  queryid bigint NOT NULL,
  dbid oid NOT NULL,
  userid oid NOT NULL,
  query text,
  calls bigint,
  total_exec_time double precision,
  rows bigint,
  shared_blks_hit bigint,
  shared_blks_read bigint,
  PRIMARY KEY (captured_at, queryid, dbid, userid)
);

INSERT INTO pss_snapshot (
  queryid, dbid, userid, query, calls, total_exec_time, rows,
  shared_blks_hit, shared_blks_read
)
SELECT queryid, dbid, userid, query, calls, total_exec_time, rows,
       shared_blks_hit, shared_blks_read
FROM pg_stat_statements;
```

Then compare two captures to get `calls/s` and `ms/s` of DB time. Ready-made delta helpers live in [`sql/queries/`](../sql/queries/).

## 5. Resetting statistics

```sql
-- Reset everything (careful in production — breaks continuous delta series)
SELECT pg_stat_statements_reset();

-- Reset one statement (userid, dbid, queryid) — see docs for your PG version
-- SELECT pg_stat_statements_reset(userid, dbid, queryid);
```

Prefer external snapshots over frequent full resets when you need historical trends.

## 6. Operational tips

- Raise `pg_stat_statements.max` if you see eviction (many short-lived query shapes in ORMs / dynamic SQL).
- Grant `pg_read_all_stats` (PG 14+) or appropriate roles so app/monitoring users can read the view without superuser.
- Filter out noise: `WHERE query NOT LIKE '%pg_stat_statements%'` and optionally exclude `DEALLOCATE` / health checks.
- Join `pg_database` / `pg_roles` on `dbid` / `userid` when diagnosing multi-tenant instances.
- Pair with `EXPLAIN (ANALYZE, BUFFERS)` on the top offenders — statements give *what*, plans give *why*.

## 7. Query library

| File | Use when |
|------|----------|
| [`top_by_total_time.sql`](../sql/queries/top_by_total_time.sql) | Find biggest aggregate load |
| [`top_by_mean_time.sql`](../sql/queries/top_by_mean_time.sql) | Find slowest average queries |
| [`top_by_calls.sql`](../sql/queries/top_by_calls.sql) | Find hottest / chatty queries |
| [`cache_and_io.sql`](../sql/queries/cache_and_io.sql) | Buffer hits vs reads, temp I/O |
| [`latency_variance.sql`](../sql/queries/latency_variance.sql) | Unstable latency |
| [`wal_heavy.sql`](../sql/queries/wal_heavy.sql) | WAL-heavy writers (PG 14+) |
| [`by_database.sql`](../sql/queries/by_database.sql) | Per-database rollup |
| [`snapshot_schema.sql`](../sql/queries/snapshot_schema.sql) | Tables for periodic sampling |
| [`snapshot_delta.sql`](../sql/queries/snapshot_delta.sql) | Rates between two snapshots |

Official reference: [PostgreSQL pg_stat_statements docs](https://www.postgresql.org/docs/current/pgstatstatements.html).
