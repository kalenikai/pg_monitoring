-- Session counts by state. Background processes usually have state NULL.
SELECT
    COALESCE(state, 'background') AS state,
    count(*) AS session_count,
    max(now() - query_start) FILTER (WHERE query_start IS NOT NULL) AS longest_query_age,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS longest_transaction_age,
    max(now() - state_change) FILTER (WHERE state_change IS NOT NULL) AS longest_state_age
FROM pg_stat_activity
GROUP BY COALESCE(state, 'background')
ORDER BY session_count DESC;
