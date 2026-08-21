-- Exporter gauges for the health score.
-- Usage: psql -d your_database -f sql/queries/health/gauges.sql

SELECT metric, labels, value
FROM monitoring.health_score_gauges
ORDER BY metric, labels::text;
