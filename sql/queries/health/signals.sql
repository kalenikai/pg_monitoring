-- Raw signals that feed the health score.
-- Usage: psql -d your_database -f sql/queries/health/signals.sql

SELECT *
FROM monitoring.health_score_signals;
