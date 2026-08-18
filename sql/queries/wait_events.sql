-- What backends are waiting on right now.
-- Idle + ClientRead is normal (server waiting for the next client command).
SELECT
    COALESCE(wait_event_type, 'CPU or not waiting') AS wait_event_type,
    COALESCE(wait_event, 'CPU or not waiting') AS wait_event,
    COALESCE(state, 'background') AS state,
    backend_type,
    count(*) AS session_count,
    max(now() - query_start) FILTER (WHERE query_start IS NOT NULL) AS longest_query_age
FROM pg_stat_activity
GROUP BY
    COALESCE(wait_event_type, 'CPU or not waiting'),
    COALESCE(wait_event, 'CPU or not waiting'),
    COALESCE(state, 'background'),
    backend_type
ORDER BY session_count DESC;
