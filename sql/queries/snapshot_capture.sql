-- Capture one sample after sql/pg_stat_activity_metrics.sql has been applied.
-- Repeat on a timer (for example every 15 seconds) to build a history.
SELECT monitoring.capture_activity_snapshot() AS captured_at;
