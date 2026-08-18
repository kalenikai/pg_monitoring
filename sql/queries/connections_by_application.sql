-- Client backends grouped by application_name.
-- Set application_name in the connection string to make this attributable.
SELECT
    COALESCE(NULLIF(application_name, ''), '[unnamed]') AS application_name,
    count(*) AS session_count,
    count(*) FILTER (WHERE state = 'active') AS active,
    count(*) FILTER (WHERE state = 'idle') AS idle,
    count(*) FILTER (WHERE state = 'idle in transaction') AS idle_in_transaction,
    max(now() - query_start) FILTER (
        WHERE state = 'active' AND query_start IS NOT NULL
    ) AS longest_active_query,
    max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS oldest_transaction
FROM pg_stat_activity
WHERE backend_type = 'client backend'
GROUP BY COALESCE(NULLIF(application_name, ''), '[unnamed]')
ORDER BY session_count DESC;
