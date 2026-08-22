# PostgreSQL health score

A composite **0–100** instance health score built from built-in `pg_stat_*`
catalogs. It compresses connection pressure, cache/commit health, dead-tuple
bloat, replication lag, vacuum / freeze horizon risk, checkpoint behavior, and
lock waits into one number plus category breakdown and recommendations.

Requires PostgreSQL 13+. No extensions.

## Quick start

```bash
psql -d your_database -f sql/health_score.sql
psql -d your_database -c 'SELECT health_score, status FROM monitoring.health_score'
```

Ad-hoc (no install) overview:

```bash
psql -d your_database -f sql/queries/health/overview.sql
```

Verify end-to-end:

```bash
DATABASE_URL=postgres://monitoring@localhost:5432/your_database \
  ./scripts/check_health_score.sh
```

## How the score works

Each category starts at 100 and receives continuous penalties from signals.
The overall score is the weighted average of category scores.

\[
\text{health\_score}
=
\operatorname{round}\!\left(
\frac{\sum_c \text{score}_c \cdot \text{weight}_c}{\sum_c \text{weight}_c},\; 2
\right)
\]

| Category | Weight | Main signals |
|----------|--------|--------------|
| `connections` | 0.15 | Client backends vs non-superuser limit, idle-in-transaction age, long active queries |
| `performance` | 0.15 | Cache hit %, commit %, temp files, deadlocks |
| `storage` | 0.15 | Tables with dead-row % >10 / >20, max dead-row % |
| `replication` | 0.10 | Max replay lag (time + bytes). **No penalty if no replicas** |
| `maintenance` | 0.10 | Never/stale vacuum on high-dead tables, oldest open transaction |
| `horizon` | 0.15 | `age(datfrozenxid)` vs `autovacuum_freeze_max_age` |
| `wal_checkpoint` | 0.10 | Forced checkpoint share, backend-written buffer share |
| `locks` | 0.10 | Blocked backends, `wait_event_type = Lock`, ungranted locks |

Status bands:

| Score | Status |
|------:|--------|
| ≥ 90 | excellent |
| ≥ 75 | good |
| ≥ 60 | fair |
| ≥ 40 | poor |
| < 40 | critical |

Full piecewise penalty formulas, signal definitions, and a worked example:
[`docs/health_score_formulas.md`](health_score_formulas.md).

Interpret the overall score as a triage aid, not a substitute for alerting on
hard failures (disk full, replication broken, wraparound imminent). When the
score drops, read `monitoring.health_score_categories` and
`monitoring.health_score_recommendations` first.

## Privileges

```sql
GRANT pg_monitor TO monitoring_user;
GRANT USAGE ON SCHEMA monitoring TO monitoring_user;
GRANT SELECT ON ALL TABLES IN SCHEMA monitoring TO monitoring_user;
GRANT EXECUTE ON FUNCTION monitoring.capture_health_score_snapshot() TO monitoring_user;
GRANT EXECUTE ON FUNCTION monitoring.prune_health_score_snapshots(interval) TO monitoring_user;
```

## Objects created

| Object | Purpose |
|--------|---------|
| `monitoring.health_score_signals` | Raw gauges feeding the model |
| `monitoring.health_score_categories` | Per-category score / weight / status / detail |
| `monitoring.health_score` | Overall score + key signals |
| `monitoring.health_score_recommendations` | Prioritized findings |
| `monitoring.health_score_gauges` | Exporter rows (`metric`, `labels`, `value`) |
| `monitoring.capture_health_score_snapshot()` | Persist score for trends |
| `monitoring.prune_health_score_snapshots(interval)` | Retention helper (default 30 days) |
| `monitoring.health_score_history` | Stored snapshots, newest first |

## Example queries

```sql
-- Scorecard
SELECT health_score, status, category_scores
FROM monitoring.health_score;

-- What is hurting the score?
SELECT category, score, status, detail
FROM monitoring.health_score_categories
ORDER BY score;

-- What should I do?
SELECT severity, rule_id, finding, recommendation
FROM monitoring.health_score_recommendations;

-- Trend
SELECT monitoring.capture_health_score_snapshot();
SELECT captured_at, health_score, status
FROM monitoring.health_score_history
LIMIT 20;
```

## Operational notes

- Cache hit and commit ratios are lifetime counters since `stats_reset`. After a
  stats reset they can look artificially perfect or noisy until traffic resumes.
- Replication is scored only when `pg_stat_replication` has rows. Standalone
  primaries stay at 100 in that category and may get an informational
  `no_replicas` recommendation.
- Dead-tuple ratios come from `pg_stat_user_tables` estimates, not
  `pgstattuple`. They are good for triage, not exact bloat accounting.
- Recommended scrape / snapshot interval: 30–60 seconds for gauges; longer is
  fine for history if you only need daily trends.
- Pair with the `pg_stat_activity` and `pg_stat_statements` packs in this repo
  when you need session or statement drill-down after a score drop.
