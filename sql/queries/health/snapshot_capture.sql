-- Capture a health-score snapshot for trends.
-- Usage: psql -d your_database -f sql/queries/health/snapshot_capture.sql

SELECT monitoring.capture_health_score_snapshot() AS captured_at;
