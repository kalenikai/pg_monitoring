# Metrics from pg_stat_statements

`pg_stat_statements` tracks normalized SQL shapes and accumulates counters since
the last reset (or since each shape entered the in-memory hash). It answers
*where time and I/O went over time*. For live sessions, use `pg_stat_activity`.

Requires PostgreSQL 15+ for the full metrics pack (planning, WAL, temp block
timing, and JIT columns). Enable the extension before installing views.

## 1. Enable and privileges

```ini
# postgresql.conf — restart required
shared_preload_libraries = 'pg_stat_statements'
pg_stat_statements.max = 10000
pg_stat_statements.track = all
pg_stat_statements.track_utility = on
# Optional: planning time (extra overhead under high concurrency)
# pg_stat_statements.track_planning = on
# Optional: populate blk_*_time columns
# track_io_timing = on
```

```sql
CREATE EXTENSION IF NOT EXISTS pg_stat_statements;

GRANT pg_read_all_stats TO monitoring_user;  -- or pg_monitor
GRANT USAGE ON SCHEMA monitoring TO monitoring_user;
GRANT SELECT ON ALL TABLES IN SCHEMA monitoring TO monitoring_user;
GRANT EXECUTE ON FUNCTION monitoring.capture_statements_snapshot() TO monitoring_user;
GRANT EXECUTE ON FUNCTION monitoring.prune_statements_snapshots(interval) TO monitoring_user;
```

Verify:

```bash
psql -f sql/setup_pg_stat_statements.sql
DATABASE_URL=postgres://... ./scripts/check_pg_stat_statements.sh
```

## 2. Columns → metrics (complete list)

| Column / derived | Meaning |
|------------------|---------|
| `queryid` | Hash of the normalized statement |
| `toplevel` | Top-level vs nested (e.g. inside a function) |
| `plans` / `*_plan_time` | Planning counts and ms (if `track_planning`) |
| `calls` | Executions |
| `total_exec_time` / `mean` / `min` / `max` / `stddev` | Execution latency (ms) |
| `rows` | Rows returned or affected |
| `shared_blks_hit/read/dirtied/written` | Shared buffer activity |
| `shared_cache_hit_pct` | `hit / (hit + read)` |
| `local_blks_*` | Temp-table / local buffer activity |
| `temp_blks_read/written` | Spill files (sorts, hashes) |
| `blk_read_time` / `blk_write_time` | Block I/O wait (needs `track_io_timing`) |
| `temp_blk_read_time` / `temp_blk_write_time` | Temp file I/O timing |
| `wal_records` / `wal_fpi` / `wal_bytes` | WAL generated |
| `jit_*` | JIT compilation counts and times |

Times are milliseconds. Percent of total DB time:

```text
100 * total_exec_time / SUM(total_exec_time) OVER ()
```

## 3. How to interpret

Use three rankings — they answer different questions:

1. **`ORDER BY total_exec_time DESC`** — where time goes in aggregate.
2. **`ORDER BY mean_exec_time DESC` + `calls` filter** — user-facing slow queries.
3. **`ORDER BY calls DESC`** — hot paths and N+1 / chatty ORMs.

Also check:

- Low shared cache hit ratio → cold cache, sequential scans, undersized buffers.
- High `temp_blks_*` → `work_mem` pressure or large sorts/hashes.
- High `stddev_exec_time` vs mean → lock waits, plan flips, data skew.
- High `wal_bytes` → write amplification.
- High plan time with many `plans` → consider prepared statements / plan cache.

## 4. Install views, gauges, and snapshots

```bash
psql -d your_database -f sql/pg_stat_statements_metrics.sql
```

| Object | Purpose |
|--------|---------|
| `monitoring.query_statements` | Every metric per query shape |
| `monitoring.statements_overview` | Instance totals |
| `monitoring.statements_by_database` / `_by_user` | Attribution rollups |
| `monitoring.statements_top_by_*` | Ranked diagnostics |
| `monitoring.statements_cache_and_io` | Buffer / temp / local I/O |
| `monitoring.statements_latency_variance` | Unstable latency |
| `monitoring.statements_wal_heavy` | WAL writers |
| `monitoring.statements_temp_heavy` | Temp spills |
| `monitoring.statements_jit` / `_planning` | JIT and planning |
| `monitoring.statements_gauges` | Exporter-friendly numbers |
| `monitoring.capture_statements_snapshot()` | Persist all metrics |
| `monitoring.statements_snapshot_delta` | Rates between last two samples |

```sql
SELECT monitoring.capture_statements_snapshot();
-- wait / generate load
SELECT monitoring.capture_statements_snapshot();
SELECT * FROM monitoring.statements_snapshot_delta
ORDER BY delta_exec_ms DESC
LIMIT 20;
```

Recommended scrape / snapshot interval: 30–60 seconds for gauges; keep
snapshots for a week with `monitoring.prune_statements_snapshots()`.

## 5. Standalone query library

No install required beyond the extension (except overview / gauges / snapshot
queries that read `monitoring.*`).

| File | Use when |
|------|----------|
| [`all_metrics.sql`](../sql/queries/statements/all_metrics.sql) | Every column for top statements |
| [`top_by_total_time.sql`](../sql/queries/statements/top_by_total_time.sql) | Biggest aggregate load |
| [`top_by_mean_time.sql`](../sql/queries/statements/top_by_mean_time.sql) | Slowest averages |
| [`top_by_calls.sql`](../sql/queries/statements/top_by_calls.sql) | Hottest shapes |
| [`cache_and_io.sql`](../sql/queries/statements/cache_and_io.sql) | Cache + temp/local I/O |
| [`latency_variance.sql`](../sql/queries/statements/latency_variance.sql) | Unstable latency |
| [`wal_heavy.sql`](../sql/queries/statements/wal_heavy.sql) | WAL writers |
| [`by_database.sql`](../sql/queries/statements/by_database.sql) | Per-database rollup |
| [`planning.sql`](../sql/queries/statements/planning.sql) | Planning time |
| [`jit.sql`](../sql/queries/statements/jit.sql) | JIT activity |
| [`snapshot_capture.sql`](../sql/queries/statements/snapshot_capture.sql) | Take a sample |
| [`snapshot_delta.sql`](../sql/queries/statements/snapshot_delta.sql) | Rate between samples |
| [`gauges.sql`](../sql/queries/statements/gauges.sql) | Scrape gauges |
| [`overview.sql`](../sql/queries/statements/overview.sql) | Instance totals |

## 6. Resetting

```sql
SELECT pg_stat_statements_reset();
-- Or one entry: pg_stat_statements_reset(userid, dbid, queryid)
```

Prefer snapshots over frequent full resets when you need continuous rates.

Official reference: [PostgreSQL pg_stat_statements](https://www.postgresql.org/docs/current/pgstatstatements.html).
