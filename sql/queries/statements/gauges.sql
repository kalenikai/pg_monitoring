-- Exporter-friendly gauges (requires install script).
SELECT metric, labels, value
FROM monitoring.statements_gauges
ORDER BY metric, labels::text;
