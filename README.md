# pg_monitoring

Practical PostgreSQL monitoring helpers, starting with **`pg_stat_statements`** performance metrics.

## Quick start

1. Enable the extension (requires superuser / cloud DB privileges):

```bash
# Add to postgresql.conf (or equivalent managed setting), then restart:
# shared_preload_libraries = 'pg_stat_statements'

psql -f sql/setup_pg_stat_statements.sql
```

2. Run the metric queries under [`sql/queries/`](sql/queries/).

3. Read the full guide: [`docs/pg_stat_statements.md`](docs/pg_stat_statements.md).

## What's included

| Path | Purpose |
|------|---------|
| [`docs/pg_stat_statements.md`](docs/pg_stat_statements.md) | How to enable, read, and interpret metrics |
| [`sql/setup_pg_stat_statements.sql`](sql/setup_pg_stat_statements.sql) | Extension + recommended settings checklist |
| [`sql/queries/`](sql/queries/) | Ready-to-run performance queries |
| [`scripts/check_pg_stat_statements.sh`](scripts/check_pg_stat_statements.sh) | Verify the extension is loaded and usable |

## Metric cheat sheet

| Goal | Sort / focus on |
|------|-----------------|
| Biggest overall load | `total_exec_time` |
| Slowest individual queries | `mean_exec_time` (filter `calls`) |
| Hot / N+1 patterns | `calls` |
| Cache pressure | `shared_blks_read` vs `shared_blks_hit` |
| Unstable latency | `stddev_exec_time` vs `mean_exec_time` |
| Write amplification | `wal_bytes` (PG 14+) |

Stats are **cumulative since last reset**. For rates over time, sample periodically and compute deltas (see the guide).
