# PostgreSQL health score formulas

Canonical formulas for the composite **0–100** instance health score.
Source of truth: `sql/health_score.sql` (`monitoring.health_score_categories`).

## Overall score

Each category starts at **100** and subtracts continuous (or stepped) penalties.
Scores are clamped with \(\max(0,\;\cdot)\).

\[
\text{health\_score}
=
\operatorname{round}\!\left(
\frac{\sum_c \text{score}_c \cdot \text{weight}_c}{\sum_c \text{weight}_c},\; 2
\right)
\]

| Category | Weight \(w\) |
|----------|-------------:|
| `connections` | 0.15 |
| `performance` | 0.15 |
| `storage` | 0.15 |
| `replication` | 0.10 |
| `maintenance` | 0.10 |
| `horizon` | 0.15 |
| `wal_checkpoint` | 0.10 |
| `locks` | 0.10 |

Status bands (overall and per-category):

| Score | Status |
|------:|--------|
| ≥ 90 | excellent |
| ≥ 75 | good |
| ≥ 60 | fair |
| ≥ 40 | poor |
| < 40 | critical |

---

## Signal definitions

| Signal | Formula / source |
|--------|------------------|
| `connection_pct` | \(100 \cdot \text{client\_backends} / (\text{max\_connections} - \text{superuser\_reserved})\) |
| `cache_hit_pct` | \(100 \cdot \sum\text{blks\_hit} / (\sum\text{blks\_hit} + \sum\text{blks\_read})\) |
| `commit_pct` | \(100 \cdot \sum\text{xact\_commit} / (\sum\text{xact\_commit} + \sum\text{xact\_rollback})\) |
| `max_dead_row_pct` | \(\max_t 100 \cdot n\_dead / (n\_live + n\_dead)\) over `pg_stat_user_tables` |
| `tables_dead_gt_10pct` | count of user tables with \(n\_live+n\_dead > 1000\) and dead-row share \(> 10\%\) |
| `tables_dead_gt_20pct` | same with dead-row share \(> 20\%\) |
| `tables_never_vacuumed_with_dead` | tables with \(n\_dead > 10000\) and never vacuumed |
| `tables_stale_vacuum_with_dead` | tables with \(n\_dead > 10000\) and last vacuum \(> 7\) days ago |
| `max_replay_lag_seconds` | \(\max\) of `COALESCE(replay_lag, write_lag, flush_lag)` (seconds) |
| `max_replay_lag_bytes` | \(\max\, \texttt{pg\_wal\_lsn\_diff}(\texttt{pg\_current\_wal\_lsn}(), \texttt{replay\_lsn})\) |
| `xid_age_pct` | \(100 \cdot \max(\texttt{age}(\texttt{datfrozenxid})) / \texttt{autovacuum\_freeze\_max\_age}\) |
| `checkpoint_req_pct` | \(100 \cdot \texttt{checkpoints\_req} / (\texttt{checkpoints\_timed} + \texttt{checkpoints\_req})\) |
| `backend_written_buffers_pct` | \(100 \cdot \texttt{buffers\_backend} / (\texttt{buffers\_checkpoint} + \texttt{buffers\_clean} + \texttt{buffers\_backend})\) |
| `blocked_backends` | sessions with \(\texttt{cardinality}(\texttt{pg\_blocking\_pids}(\texttt{pid})) > 0\) |
| `waiting_on_lock` | `pg_stat_activity` rows with `wait_event_type = 'Lock'` |
| `ungranted_locks` | `pg_locks` rows with `NOT granted` |

---

## 1. Connections (\(w = 0.15\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{conn}} - P_{\text{idle}} - P_{\text{active}}\bigr)
\]

### Connection utilization \(P_{\text{conn}}\)

| Condition | Penalty |
|-----------|---------|
| `connection_pct` ≤ 60 | 0 |
| 60 < pct ≤ 80 | \(\text{pct} - 60\) |
| 80 < pct ≤ 90 | \(20 + (\text{pct} - 80) \cdot 2.5\) |
| pct > 90 | \(45 + \min(40,\; (\text{pct} - 90) \cdot 4)\) |

### Idle-in-transaction \(P_{\text{idle}}\)

Let \(n =\) `idle_in_transaction`, \(t =\) `longest_idle_in_xact_seconds`.

| Condition | Penalty |
|-----------|---------|
| \(n = 0\) | 0 |
| \(t < 30\) | \(\min(10,\; n \cdot 2)\) |
| \(30 \le t < 300\) | \(10 + \min(20,\; n \cdot 3)\) |
| \(t \ge 300\) | \(25 + \min(25,\; n \cdot 4)\) |

### Long active query \(P_{\text{active}}\)

| `longest_active_query_seconds` | Penalty |
|-------------------------------:|--------:|
| < 60 | 0 |
| < 300 | 5 |
| < 1800 | 12 |
| ≥ 1800 | 20 |

---

## 2. Performance (\(w = 0.15\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{cache}} - P_{\text{commit}} - P_{\text{temp}} - P_{\text{deadlock}}\bigr)
\]

### Cache hit \(P_{\text{cache}}\)

`NULL` (no I/O yet) → 0.

| `cache_hit_pct` | Penalty |
|----------------:|---------|
| ≥ 99 | 0 |
| ≥ 95 | \((99 - \text{pct}) \cdot 4\) |
| ≥ 90 | \(16 + (95 - \text{pct}) \cdot 6\) |
| < 90 | \(46 + \min(40,\; (90 - \text{pct}) \cdot 2)\) |

### Commit ratio \(P_{\text{commit}}\)

`NULL` → 0.

| `commit_pct` | Penalty |
|-------------:|---------|
| ≥ 99 | 0 |
| ≥ 95 | \((99 - \text{pct}) \cdot 2\) |
| < 95 | \(8 + \min(20,\; (95 - \text{pct}) \cdot 1.5)\) |

### Temp files \(P_{\text{temp}}\)

| `temp_files` | Penalty |
|-------------:|--------:|
| 0 | 0 |
| < 100 | 5 |
| < 1000 | 12 |
| ≥ 1000 | 20 |

### Deadlocks \(P_{\text{deadlock}}\)

\[
P_{\text{deadlock}} = \min(15,\; \text{deadlocks} \cdot 3)
\]

---

## 3. Storage (\(w = 0.15\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{10} - P_{20} - P_{\max}\bigr)
\]

\[
P_{10} = \min(30,\; \text{tables\_dead\_gt\_10pct} \cdot 4)
\]

\[
P_{20} = \min(40,\; \text{tables\_dead\_gt\_20pct} \cdot 8)
\]

| `max_dead_row_pct` | \(P_{\max}\) |
|-------------------:|--------------|
| < 10 | 0 |
| < 20 | \(\text{pct} - 10\) |
| < 40 | \(10 + (\text{pct} - 20)\) |
| ≥ 40 | \(30 + \min(20,\; (\text{pct} - 40) \cdot 0.5)\) |

---

## 4. Replication (\(w = 0.10\))

If `replica_count = 0` → **score = 100** (not penalized).

Otherwise:

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{lag\_s}} - P_{\text{lag\_b}}\bigr)
\]

### Time lag \(P_{\text{lag\_s}}\) (`max_replay_lag_seconds`)

| Lag (s) | Penalty |
|--------:|---------|
| < 1 | 0 |
| < 5 | \(\text{lag} \cdot 4\) |
| < 30 | \(20 + (\text{lag} - 5) \cdot 2\) |
| < 300 | \(70 + \min(20,\; (\text{lag} - 30) \cdot 0.1)\) |
| ≥ 300 | 95 |

### Byte lag \(P_{\text{lag\_b}}\) (`max_replay_lag_bytes`)

| Bytes | Penalty |
|------:|--------:|
| < 1 MiB | 0 |
| < 10 MiB | 5 |
| < 100 MiB | 15 |
| ≥ 100 MiB | 25 |

---

## 5. Maintenance (\(w = 0.10\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{never}} - P_{\text{stale}} - P_{\text{xact}}\bigr)
\]

\[
P_{\text{never}} = \min(40,\; \text{tables\_never\_vacuumed\_with\_dead} \cdot 10)
\]

\[
P_{\text{stale}} = \min(40,\; \text{tables\_stale\_vacuum\_with\_dead} \cdot 8)
\]

| `oldest_transaction_seconds` | \(P_{\text{xact}}\) |
|-----------------------------:|--------------------:|
| < 300 (5 min) | 0 |
| < 3600 (1 h) | 10 |
| < 21600 (6 h) | 25 |
| ≥ 21600 | 40 |

---

## 6. Horizon / XID freeze (\(w = 0.15\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{xid}}\bigr)
\]

| `xid_age_pct` (% of `autovacuum_freeze_max_age`) | Penalty |
|-------------------------------------------------:|---------|
| < 50 | 0 |
| < 75 | \((\text{pct} - 50) \cdot 0.8\) |
| < 90 | \(20 + (\text{pct} - 75) \cdot 2.5\) |
| < 100 | \(57.5 + (\text{pct} - 90) \cdot 3.5\) |
| ≥ 100 | 95 |

---

## 7. WAL / checkpoint (\(w = 0.10\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{ckpt}} - P_{\text{backend}}\bigr)
\]

### Forced checkpoints \(P_{\text{ckpt}}\)

| `checkpoint_req_pct` | Penalty |
|---------------------:|---------|
| < 5 | 0 |
| < 10 | \((\text{pct} - 5) \cdot 2\) |
| < 25 | \(10 + (\text{pct} - 10) \cdot 2\) |
| ≥ 25 | \(40 + \min(30,\; (\text{pct} - 25) \cdot 1.5)\) |

### Backend-written buffers \(P_{\text{backend}}\)

`NULL` treated as 0.

| `backend_written_buffers_pct` | Penalty |
|------------------------------:|---------|
| < 5 | 0 |
| < 10 | \((\text{pct} - 5) \cdot 2\) |
| < 25 | \(10 + (\text{pct} - 10)\) |
| ≥ 25 | \(25 + \min(25,\; (\text{pct} - 25) \cdot 0.5)\) |

---

## 8. Locks (\(w = 0.10\))

\[
\text{score} = \max\bigl(0,\; 100 - P_{\text{blocked}} - P_{\text{wait}} - P_{\text{ungranted}}\bigr)
\]

\[
P_{\text{blocked}} = \min(50,\; \text{blocked\_backends} \cdot 15)
\]

\[
P_{\text{wait}} = \min(30,\; \text{waiting\_on\_lock} \cdot 10)
\]

\[
P_{\text{ungranted}} = \min(20,\; \text{ungranted\_locks} \cdot 2)
\]

---

## Worked example

Idle primary, no replicas, healthy cache:

- All category scores ≈ 100  
- \(\text{health\_score} = 100\) → **excellent**

Same instance with `connection_pct = 85`, 2 idle-in-xact (longest 120s),
`cache_hit_pct = 97`, one blocked backend:

| Category | Penalties | Score |
|----------|-----------|------:|
| connections | \(P_{\text{conn}}=32.5\), \(P_{\text{idle}}=16\), \(P_{\text{active}}=0\) | 51.5 |
| performance | \(P_{\text{cache}}=8\), others 0 | 92 |
| locks | \(P_{\text{blocked}}=15\) | 85 |
| others | 0 | 100 |

\[
\begin{align*}
\text{health\_score}
&= 0.15\cdot 51.5 + 0.15\cdot 92 + 0.15\cdot 100 + 0.10\cdot 100 \\
&\quad + 0.10\cdot 100 + 0.15\cdot 100 + 0.10\cdot 100 + 0.10\cdot 85 \\
&= 90.03 \;\rightarrow\; \textbf{excellent}
\end{align*}
\]

(The weak `connections` category still shows up in
`monitoring.health_score_categories` even when the overall band stays high.)

---

## Implementation map

| Piece | Location |
|-------|----------|
| Signal extraction | `monitoring.health_score_signals` in `sql/health_score.sql` |
| Category formulas | `monitoring.health_score_categories` |
| Weighted aggregate | `monitoring.health_score` |
| Standalone (same math) | `sql/queries/health/overview.sql` |
| Narrative ops guide | [`health_score.md`](health_score.md) |
