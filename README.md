# pg_monitoring

PostgreSQL performance monitoring starter kit.

This repository provides SQL views that expose commonly used PostgreSQL
performance metrics from built-in statistics catalogs. The views are designed
to be easy to query from `psql`, scheduled jobs, dashboard tools, or exporters.

## Requirements

- PostgreSQL 13 or newer
- A role with permission to read PostgreSQL statistics views
  - The built-in `pg_monitor` role is recommended for read-only monitoring
- Optional: `pg_stat_statements` for statement-level query performance metrics

## Install

Run the base metrics script in each database you want to monitor:

```bash
psql -d your_database -f sql/performance_metrics.sql
```

The script creates a `monitoring` schema with read-only views over PostgreSQL
system statistics. It does not create users or change server configuration.

For a dedicated monitoring user, create the user and grant access explicitly:

```sql
CREATE USER monitoring_user WITH PASSWORD 'change-me';
GRANT pg_monitor TO monitoring_user;
GRANT USAGE ON SCHEMA monitoring TO monitoring_user;
GRANT SELECT ON ALL TABLES IN SCHEMA monitoring TO monitoring_user;
```

## Metrics included

| View | Purpose |
| --- | --- |
| `monitoring.database_performance` | Database-level transaction, cache hit, tuple, temp file, deadlock, and block IO counters |
| `monitoring.connection_activity` | Connection counts grouped by database, user, application, state, and wait event |
| `monitoring.long_running_activity` | Active or waiting sessions ordered by query age |
| `monitoring.table_health` | Table row churn, estimated dead tuples, scan counts, vacuum/analyze history, and size |
| `monitoring.index_usage` | Index scan counts, size, uniqueness, primary-key status, and unused-index candidates |
| `monitoring.wait_events` | Current wait event distribution across sessions |
| `monitoring.lock_waits` | Blocked sessions matched to sessions that may be blocking them |
| `monitoring.replication_status` | Streaming replication state and lag |

## Optional query performance metrics

Statement-level metrics require the `pg_stat_statements` extension. Enable it in
PostgreSQL before running the optional script:

```sql
SHOW shared_preload_libraries;
ALTER SYSTEM SET shared_preload_libraries = 'existing_libraries,pg_stat_statements';
```

Replace `existing_libraries` with any libraries already configured, or use only
`pg_stat_statements` when the setting is empty. Restart PostgreSQL after
changing this setting, then run:

```bash
psql -d your_database -f sql/pg_stat_statements_metrics.sql
```

This creates:

| View | Purpose |
| --- | --- |
| `monitoring.query_performance` | Statement execution time, calls, rows, shared block cache ratio, temp blocks, and block IO timing |

## Example checks

Find low cache hit ratios:

```sql
SELECT database_name, cache_hit_pct
FROM monitoring.database_performance
ORDER BY cache_hit_pct NULLS LAST;
```

Find long-running work:

```sql
SELECT pid, database_name, user_name, state, query_age, transaction_age, query
FROM monitoring.long_running_activity
LIMIT 20;
```

Find possible table bloat or vacuum pressure:

```sql
SELECT schema_name, table_name, estimated_dead_rows, dead_row_pct, total_size
FROM monitoring.table_health
WHERE dead_row_pct > 20
ORDER BY total_size_bytes DESC;
```

Review large indexes that have not been scanned since the last statistics reset:

```sql
SELECT schema_name, table_name, index_name, index_size, idx_scan
FROM monitoring.index_usage
WHERE is_unused_candidate
ORDER BY index_size_bytes DESC;
```

Inspect blocking sessions:

```sql
SELECT blocked_pid, blocking_pid, locktype, blocked_query_age, blocked_query
FROM monitoring.lock_waits;
```

## Operational notes

- PostgreSQL statistics reset when the server restarts or when
  `pg_stat_reset()` is called. Use each view's counters as rates by collecting
  them periodically and comparing samples.
- `blk_read_time` and `blk_write_time` are populated when `track_io_timing` is
  enabled.
- Treat unused indexes as candidates for investigation, not automatic drops.
  A low or zero scan count can be normal for rarely used constraints,
  maintenance workflows, or recently reset statistics.
  `monitoring.index_usage.is_unused_candidate` excludes unique and primary-key
  indexes to reduce false positives.
- `monitoring.replication_status` returns rows on primary servers with active
  streaming replication clients.
