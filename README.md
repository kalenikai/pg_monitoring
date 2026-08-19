# pg_monitoring

Live PostgreSQL session metrics from **`pg_stat_activity`**.

`pg_stat_activity` is a point-in-time view of every backend process. Use it for
connection capacity, current query state, wait events, lock waits, idle-in-transaction
sessions, and vacuum-horizon holders. It is not a historical statement log; sample
it on a timer if you need trends.

## Quick start

```bash
psql -d your_database -f sql/pg_stat_activity_metrics.sql
```

That creates a `monitoring` schema with views, snapshot tables, and
`monitoring.capture_activity_snapshot()`.

Ad-hoc checks (no install required):

```bash
psql -d your_database -f sql/queries/overview.sql
psql -d your_database -f sql/queries/long_running_queries.sql
```

Verify a connection can read the view:

```bash
DATABASE_URL=postgres://monitoring@localhost:5432/your_database \
  ./scripts/check_pg_stat_activity.sh
```

Full guide: [`docs/pg_stat_activity.md`](docs/pg_stat_activity.md).

## What's included

| Path | Purpose |
|------|---------|
| [`docs/pg_stat_activity.md`](docs/pg_stat_activity.md) | How to read states, waits, and ages |
| [`sql/pg_stat_activity_metrics.sql`](sql/pg_stat_activity_metrics.sql) | `monitoring.*` views, gauges, and snapshots |
| [`sql/queries/`](sql/queries/) | Standalone diagnostic queries |
| [`scripts/check_pg_stat_activity.sh`](scripts/check_pg_stat_activity.sh) | Connection and sample-metric check |
| [`cmd/script-api/`](cmd/script-api/) | Linux REST API that runs allowlisted bash scripts |
| [`docs/script-api.md`](docs/script-api.md) | script-api build, API, and security notes |

## script-api (REST → bash)

Small Go service for Linux: authenticated HTTP requests run `.sh` files, fetch
`*.go` sources, and copy `*.gz` archives from configured directories (no arbitrary
shell/paths). Quick start:

```bash
go build -o bin/script-api ./cmd/script-api
export API_TOKEN="$(openssl rand -hex 24)" \
  SCRIPT_DIR="$PWD/scripts/examples" GO_DIR="$PWD/cmd/script-api" GZ_DIR="$PWD/gz"
./bin/script-api
# curl -H "Authorization: Bearer $API_TOKEN" -d '{"args":["x"]}' \
#   http://127.0.0.1:8080/scripts/echo.sh/run
# curl -H "Authorization: Bearer $API_TOKEN" http://127.0.0.1:8080/go/main.go
# curl -H "Authorization: Bearer $API_TOKEN" -o sample.txt.gz \
#   http://127.0.0.1:8080/gz/sample.txt.gz
```

Full guide: [`docs/script-api.md`](docs/script-api.md).

## Metric cheat sheet

| Goal | Look at |
|------|---------|
| Connection pressure | `client_backends` vs `max_connections` |
| Pool leak / too many idle | `idle` by `application_name` |
| Stuck app transactions | `idle in transaction` age |
| Slow SQL right now | `state = 'active'` ordered by `query_age` |
| Blocking | `monitoring.blocking_activity` / `wait_event_type = 'Lock'` |
| Why a query is not moving | `wait_event_type` + `wait_event` |
| Vacuum not cleaning | oldest `backend_xmin` / open `xact_start` |

Recommended scrape interval for gauges: 5–15 seconds.
