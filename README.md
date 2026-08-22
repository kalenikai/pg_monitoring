# pg_monitoring

PostgreSQL **health score** scripts: a composite 0–100 instance score plus
category breakdown, recommendations, exporter gauges, and snapshot helpers.

Built from stock `pg_stat_*` views. PostgreSQL 13+. No extensions.

## Quick start

```bash
psql -d your_database -f sql/health_score.sql
psql -d your_database -c 'SELECT health_score, status FROM monitoring.health_score'
```

One-shot overview without installing views:

```bash
psql -d your_database -f sql/queries/health/overview.sql
```

End-to-end check:

```bash
DATABASE_URL=postgres://monitoring@localhost:5432/your_database \
  ./scripts/check_health_score.sh
```

Full guide: [`docs/health_score.md`](docs/health_score.md).

## What's included

| Path | Purpose |
|------|---------|
| [`docs/health_score.md`](docs/health_score.md) | Scoring model, privileges, ops notes |
| [`docs/health_score_formulas.md`](docs/health_score_formulas.md) | Exact penalty formulas and signal math |
| [`sql/health_score.sql`](sql/health_score.sql) | `monitoring.*` views, gauges, snapshots |
| [`sql/queries/health/`](sql/queries/health/) | Standalone / post-install diagnostic queries |
| [`scripts/check_health_score.sh`](scripts/check_health_score.sh) | Install + sample scorecard |

## Metric cheat sheet

| Goal | Look at |
|------|---------|
| Overall triage | `monitoring.health_score` |
| Why the score dropped | `monitoring.health_score_categories` ordered by `score` |
| What to do next | `monitoring.health_score_recommendations` |
| Exporter scrape | `monitoring.health_score_gauges` |
| Trends | `capture_health_score_snapshot()` → `health_score_history` |
| XID wraparound risk | `sql/queries/health/xid_horizon.sql` |
| Dead-tuple pressure | `sql/queries/health/bloated_tables.sql` |

Categories (weights): connections 0.15, performance 0.15, storage 0.15,
replication 0.10, maintenance 0.10, horizon 0.15, wal_checkpoint 0.10,
locks 0.10.

Status bands: excellent ≥90, good ≥75, fair ≥60, poor ≥40, critical <40.
