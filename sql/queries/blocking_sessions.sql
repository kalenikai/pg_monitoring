-- Lock wait chains using pg_blocking_pids().
SELECT
    blocked.pid AS blocked_pid,
    blocked.datname AS blocked_database,
    blocked.usename AS blocked_user,
    blocked.application_name AS blocked_application,
    blocked.wait_event_type,
    blocked.wait_event,
    now() - blocked.query_start AS blocked_query_age,
    now() - blocked.xact_start AS blocked_transaction_age,
    left(blocked.query, 2000) AS blocked_query,
    blocker.pid AS blocking_pid,
    blocker.usename AS blocking_user,
    blocker.state AS blocking_state,
    now() - blocker.xact_start AS blocking_transaction_age,
    left(blocker.query, 2000) AS blocking_query
FROM pg_stat_activity blocked
JOIN LATERAL unnest(pg_blocking_pids(blocked.pid)) AS blocker_pid(pid)
    ON true
JOIN pg_stat_activity blocker
    ON blocker.pid = blocker_pid.pid
ORDER BY blocked_query_age DESC NULLS LAST;
