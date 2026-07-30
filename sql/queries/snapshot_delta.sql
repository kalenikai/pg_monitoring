-- Compare the two most recent snapshot times and show top movers by exec time rate.
WITH bounds AS (
  SELECT DISTINCT captured_at
  FROM pss_snapshot
  ORDER BY captured_at DESC
  LIMIT 2
),
times AS (
  SELECT min(captured_at) AS t0, max(captured_at) AS t1
  FROM bounds
),
joined AS (
  SELECT
    coalesce(a.query, b.query) AS query,
    a.calls AS calls_t0,
    b.calls AS calls_t1,
    a.total_exec_time AS time_t0,
    b.total_exec_time AS time_t1,
    extract(epoch FROM (t.t1 - t.t0)) AS seconds
  FROM times t
  JOIN pss_snapshot b ON b.captured_at = t.t1
  LEFT JOIN pss_snapshot a
    ON a.captured_at = t.t0
   AND a.queryid = b.queryid
   AND a.dbid = b.dbid
   AND a.userid = b.userid
)
SELECT
  left(query, 120) AS query,
  greatest(calls_t1 - coalesce(calls_t0, 0), 0) AS delta_calls,
  round(greatest(time_t1 - coalesce(time_t0, 0), 0)::numeric, 1) AS delta_ms,
  round(
    (greatest(calls_t1 - coalesce(calls_t0, 0), 0) / nullif(seconds, 0))::numeric,
    2
  ) AS calls_per_sec,
  round(
    (greatest(time_t1 - coalesce(time_t0, 0), 0) / nullif(seconds, 0))::numeric,
    2
  ) AS ms_per_sec
FROM joined
WHERE greatest(time_t1 - coalesce(time_t0, 0), 0) > 0
ORDER BY delta_ms DESC
LIMIT 20;
