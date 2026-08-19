# pg_monitoring

PostgreSQL monitoring helpers for **`pg_stat_activity`** (live sessions) and
**`pg_stat_statements`** (cumulative query metrics).

## Quick start — live sessions

```bash
psql -d your_database -f sql/pg_stat_activity_metrics.sql
```

Ad-hoc checks (no install required):

```bash
psql -d your_database -f sql/queries/overview.sql
psql -d your_database -f sql/queries/long_running_queries.sql
```

```bash
DATABASE_URL=postgres://monitoring@localhost:5432/your_database \
  ./scripts/check_pg_stat_activity.sh
```

Guide: [`docs/pg_stat_activity.md`](docs/pg_stat_activity.md).

## Quick start — statement metrics (all columns)

1. Enable the extension (restart after config change):

```ini
shared_preload_libraries = 'pg_stat_statements'
```

```bash
psql -d your_database -f sql/setup_pg_stat_statements.sql
psql -d your_database -f sql/pg_stat_statements_metrics.sql
```

2. Ad-hoc checks:

```bash
psql -d your_database -f sql/queries/statements/all_metrics.sql
psql -d your_database -f sql/queries/statements/top_by_total_time.sql
```

```bash
DATABASE_URL=postgres://monitoring@localhost:5432/your_database \
  ./scripts/check_pg_stat_statements.sh
```

Guide: [`docs/pg_stat_statements.md`](docs/pg_stat_statements.md).

## What's included

| Path | Purpose |
|------|---------|
| [`docs/pg_stat_activity.md`](docs/pg_stat_activity.md) | Live session metrics guide |
| [`docs/pg_stat_statements.md`](docs/pg_stat_statements.md) | Statement metrics guide (all columns) |
| [`sql/pg_stat_activity_metrics.sql`](sql/pg_stat_activity_metrics.sql) | Activity views, gauges, snapshots |
| [`sql/pg_stat_statements_metrics.sql`](sql/pg_stat_statements_metrics.sql) | Statement views covering every metric |
| [`sql/setup_pg_stat_statements.sql`](sql/setup_pg_stat_statements.sql) | Extension + settings checklist |
| [`sql/queries/`](sql/queries/) | Activity ad-hoc queries |
| [`sql/queries/statements/`](sql/queries/statements/) | Statement ad-hoc queries |
| [`scripts/check_pg_stat_activity.sh`](scripts/check_pg_stat_activity.sh) | Activity connectivity check |
| [`scripts/check_pg_stat_statements.sh`](scripts/check_pg_stat_statements.sh) | Statements extension check |

## Metric cheat sheet

### pg_stat_activity

| Goal | Look at |
|------|---------|
| Connection pressure | `client_backends` vs `max_connections` |
| Pool leak / too many idle | `idle` by `application_name` |
| Stuck app transactions | `idle in transaction` age |
| Slow SQL right now | `state = 'active'` ordered by `query_age` |
| Blocking | `monitoring.blocking_activity` / `wait_event_type = 'Lock'` |
| Vacuum not cleaning | oldest `backend_xmin` / open `xact_start` |

### pg_stat_statements

| Goal | Sort / focus on |
|------|-----------------|
| Biggest overall load | `total_exec_time` |
| Slowest individual queries | `mean_exec_time` (filter `calls`) |
| Hot / N+1 patterns | `calls` |
| Cache pressure | `shared_blks_read` vs `shared_blks_hit` |
| Temp spills | `temp_blks_written` |
| Unstable latency | `stddev_exec_time` vs `mean_exec_time` |
| Write amplification | `wal_bytes` |
| Planning cost | `total_plan_time` (if `track_planning`) |
| JIT cost | `jit_generation_time` |

Activity scrapes: 5–15 seconds. Statement scrapes: 30–60 seconds (counters are
cumulative — compute rates from deltas).
