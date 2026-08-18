# Metrics from pg_stat_activity

`pg_stat_activity` exposes one row per PostgreSQL backend: client sessions,
autovacuum, WAL senders, parallel workers, and other background processes. It
answers *what is happening right now*. It does not accumulate historical query
totals — use `pg_stat_statements` for that.

Requires PostgreSQL 13+. No extensions.

## 1. Privileges and settings

A monitoring role should be able to see other backends' query text and wait
events:

```sql
GRANT pg_monitor TO monitoring_user;
GRANT USAGE ON SCHEMA monitoring TO monitoring_user;
GRANT SELECT ON ALL TABLES IN SCHEMA monitoring TO monitoring_user;
GRANT EXECUTE ON FUNCTION monitoring.capture_activity_snapshot() TO monitoring_user;
GRANT EXECUTE ON FUNCTION monitoring.prune_activity_snapshots(interval) TO monitoring_user;
```

Relevant GUCs (defaults are usually fine):

| Setting | Role |
|---------|------|
| `track_activities` | Must be on or `pg_stat_activity` is empty of useful state |
| `track_activity_query_size` | Query text length (default 1024 bytes) |
| `max_connections` | Hard cap compared against client backends |
| `superuser_reserved_connections` | Slots ordinary roles cannot use |

Non-superusers without `pg_read_all_stats` / `pg_monitor` see `<insufficient privilege>` for other sessions' `query` values.

## 2. Columns that become metrics

| Column | Use |
|--------|-----|
| `backend_type` | Separate `client backend` from autovacuum, WAL, parallel workers |
| `state` | `active`, `idle`, `idle in transaction`, `idle in transaction (aborted)` |
| `wait_event_type` / `wait_event` | Why an active backend is not on CPU |
| `backend_start` | Connection age (pool leaks, very old sessions) |
| `xact_start` | Open transaction age (locks + xmin horizon) |
| `query_start` | Current or last statement age |
| `state_change` | How long the session has been in the current state |
| `backend_xmin` / `backend_xid` | Vacuum / freeze horizon |
| `pid` + `pg_blocking_pids(pid)` | Lock wait chains |
| `application_name`, `usename`, `datname`, `client_addr` | Attribution |

`query_id` exists in PostgreSQL 14+ and is omitted from the views so they stay
compatible with 13. Enable `compute_query_id` if you want to join live sessions
to `pg_stat_statements` yourself.

## 3. How to interpret the numbers

**Connection capacity.** Count `backend_type = 'client backend'` against
`max_connections`. Background processes also appear in `pg_stat_activity` but
are not application pool connections. Alert when client backends approach the
non-superuser limit (`max_connections - superuser_reserved_connections`).

**`idle`.** Normal for a connection pool. A sudden rise with a specific
`application_name` often means the pool `max` is too high or clients are not
closing.

**`idle in transaction`.** The application opened `BEGIN` (or an implicit
transaction) and stopped running SQL. These sessions still hold locks and pin
`xmin`, so autovacuum cannot remove dead tuples. Alert on age, not just count.

**`active` with `wait_event_type` NULL.** On CPU (or not waiting in a classified
event).

**`active` with `wait_event_type = 'Lock'`.** Blocked on a heavyweight lock. Use
`monitoring.blocking_activity`.

**`idle` + `Client` / `ClientRead`.** The server is waiting for the next client
command. Do not treat this as a storage problem.

**`IO` waits.** Storage or page-cache reads/writes. Pair with `track_io_timing`
and `pg_stat_statements` for historical confirmation.

**Oldest `xact_start` / `backend_xmin`.** Long-running transactions, prepared
xacts (not in this view), or forgotten idle-in-transaction sessions delay
VACUUM. Check `monitoring.vacuum_horizon`.

## 4. Installed views

After `sql/pg_stat_activity_metrics.sql`:

| View | Purpose |
|------|---------|
| `monitoring.activity_overview` | One-row instance gauges |
| `monitoring.activity_by_state` | Counts and ages by `state` |
| `monitoring.activity_by_database` | Per-database mix |
| `monitoring.activity_by_user` | Client backends by role |
| `monitoring.activity_by_application` | Client backends by `application_name` |
| `monitoring.activity_by_backend_type` | Process-type mix |
| `monitoring.activity_wait_events` | Current wait-event histogram |
| `monitoring.activity_sessions` | Per-backend detail (truncated SQL) |
| `monitoring.long_running_queries` | Non-idle sessions by query age |
| `monitoring.idle_in_transaction` | Idle-in-transaction sessions |
| `monitoring.blocking_activity` | Blocked → blocker pairs |
| `monitoring.vacuum_horizon` | Backends holding xmin/xid |
| `monitoring.activity_gauges` | Numeric metric + JSON labels for exporters |

Snapshot helpers:

```sql
SELECT monitoring.capture_activity_snapshot();
SELECT * FROM monitoring.activity_snapshot ORDER BY captured_at DESC LIMIT 20;
SELECT monitoring.prune_activity_snapshots(interval '7 days');
```

`pg_stat_activity` itself is not cumulative. Capture overview / state / wait
snapshots on a timer (15s is a reasonable default) if you need graphs.

## 5. Example checks

Connection headroom:

```sql
SELECT
    client_backends,
    max_connections,
    non_superuser_connection_limit,
    client_connection_pct,
    idle_in_transaction,
    longest_idle_in_transaction
FROM monitoring.activity_overview;
```

Exporter scrape:

```sql
SELECT metric, labels, value
FROM monitoring.activity_gauges
ORDER BY metric, labels;
```

## 6. Query library

These files run without installing the `monitoring` schema, except the snapshot
helpers.

| File | Use when |
|------|----------|
| [`overview.sql`](../sql/queries/overview.sql) | Capacity and state totals |
| [`connections_by_state.sql`](../sql/queries/connections_by_state.sql) | State mix |
| [`connections_by_database.sql`](../sql/queries/connections_by_database.sql) | Which database holds connections |
| [`connections_by_user.sql`](../sql/queries/connections_by_user.sql) | Which role holds connections |
| [`connections_by_application.sql`](../sql/queries/connections_by_application.sql) | Which app / pool |
| [`wait_events.sql`](../sql/queries/wait_events.sql) | Current waits |
| [`long_running_queries.sql`](../sql/queries/long_running_queries.sql) | Active SQL older than 5s |
| [`idle_in_transaction.sql`](../sql/queries/idle_in_transaction.sql) | Abandoned transactions |
| [`blocking_sessions.sql`](../sql/queries/blocking_sessions.sql) | Lock chains |
| [`oldest_xmin.sql`](../sql/queries/oldest_xmin.sql) | Vacuum horizon |
| [`session_list.sql`](../sql/queries/session_list.sql) | Full live list |
| [`gauges.sql`](../sql/queries/gauges.sql) | Numeric gauges without the schema |
| [`snapshot_capture.sql`](../sql/queries/snapshot_capture.sql) | Insert one sample |
| [`snapshot_history.sql`](../sql/queries/snapshot_history.sql) | Recent overview samples |

Official reference: [PostgreSQL pg_stat_activity](https://www.postgresql.org/docs/current/monitoring-stats.html#MONITORING-PG-STAT-ACTIVITY-VIEW).
