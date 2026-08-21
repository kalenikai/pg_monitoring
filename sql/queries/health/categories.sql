-- Per-category health scores. Prefer monitoring.health_score_categories after install.
-- Usage: psql -d your_database -f sql/queries/health/categories.sql

SELECT *
FROM monitoring.health_score_categories;
