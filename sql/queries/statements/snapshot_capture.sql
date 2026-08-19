-- Capture one sample after sql/pg_stat_statements_metrics.sql has been applied.
SELECT monitoring.capture_statements_snapshot() AS captured_at;
