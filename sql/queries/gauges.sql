-- Numeric gauges for exporters. Labels are JSON objects.
-- Scrape this periodically; pg_stat_activity is a point-in-time view.
WITH overview AS (
    SELECT
        current_setting('max_connections')::int AS max_connections,
        current_setting('superuser_reserved_connections')::int AS superuser_reserved,
        count(*) FILTER (WHERE backend_type = 'client backend') AS client_backends,
        count(*) FILTER (WHERE state = 'active' AND wait_event_type IS NOT NULL) AS active_waiting,
        count(*) FILTER (WHERE wait_event_type = 'Lock') AS waiting_on_lock,
        max(now() - query_start) FILTER (
            WHERE state = 'active' AND query_start IS NOT NULL
        ) AS longest_active_query,
        max(now() - xact_start) FILTER (WHERE xact_start IS NOT NULL) AS oldest_transaction,
        max(now() - state_change) FILTER (
            WHERE state = 'idle in transaction'
        ) AS longest_idle_in_transaction,
        round(
            100.0 * count(*) FILTER (WHERE backend_type = 'client backend')
                / NULLIF(current_setting('max_connections')::int, 0),
            2
        ) AS client_connection_pct
    FROM pg_stat_activity
)
SELECT metric, labels, value
FROM (
    SELECT 'pg_stat_activity_max_connections'::text AS metric,
           '{}'::jsonb AS labels,
           max_connections::numeric AS value
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_superuser_reserved_connections', '{}'::jsonb, superuser_reserved
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_client_backends_total', '{}'::jsonb, client_backends
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_connection_pct', '{}'::jsonb, COALESCE(client_connection_pct, 0)
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_active_waiting', '{}'::jsonb, active_waiting
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_waiting_on_lock', '{}'::jsonb, waiting_on_lock
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_max_query_seconds', '{}'::jsonb,
           COALESCE(EXTRACT(EPOCH FROM longest_active_query), 0)
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_max_tx_seconds', '{}'::jsonb,
           COALESCE(EXTRACT(EPOCH FROM oldest_transaction), 0)
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_max_idle_in_transaction_seconds', '{}'::jsonb,
           COALESCE(EXTRACT(EPOCH FROM longest_idle_in_transaction), 0)
    FROM overview
    UNION ALL
    SELECT 'pg_stat_activity_sessions',
           jsonb_build_object('state', COALESCE(state, 'background')),
           count(*)::numeric
    FROM pg_stat_activity
    GROUP BY COALESCE(state, 'background')
    UNION ALL
    SELECT 'pg_stat_activity_backends',
           jsonb_build_object('backend_type', backend_type),
           count(*)::numeric
    FROM pg_stat_activity
    GROUP BY backend_type
    UNION ALL
    SELECT 'pg_stat_activity_waiting',
           jsonb_build_object(
               'wait_event_type', COALESCE(wait_event_type, 'CPU or not waiting'),
               'wait_event', COALESCE(wait_event, 'CPU or not waiting')
           ),
           count(*)::numeric
    FROM pg_stat_activity
    GROUP BY
        COALESCE(wait_event_type, 'CPU or not waiting'),
        COALESCE(wait_event, 'CPU or not waiting')
) g
ORDER BY metric, labels;