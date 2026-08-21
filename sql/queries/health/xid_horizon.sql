-- XID / MXID horizon risk by database.
-- Usage: psql -d your_database -f sql/queries/health/xid_horizon.sql

SELECT
    datname AS database_name,
    age(datfrozenxid) AS datfrozenxid_age,
    mxid_age(datminmxid) AS datminmxid_age,
    current_setting('autovacuum_freeze_max_age')::bigint AS freeze_max_age,
    round(
        100.0 * age(datfrozenxid)::numeric
            / NULLIF(current_setting('autovacuum_freeze_max_age')::bigint, 0),
        2
    ) AS xid_age_pct_of_freeze_max
FROM pg_database
WHERE datallowconn
ORDER BY datfrozenxid_age DESC;
