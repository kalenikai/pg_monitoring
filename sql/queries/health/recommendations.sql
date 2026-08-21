-- Actionable health-score recommendations.
-- Usage: psql -d your_database -f sql/queries/health/recommendations.sql

SELECT
    priority,
    severity,
    category,
    rule_id,
    finding,
    recommendation
FROM monitoring.health_score_recommendations
ORDER BY priority;
