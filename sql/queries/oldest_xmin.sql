-- Backends holding xmin/xid that can delay VACUUM and freeze.
SELECT
    pid,
    datname AS database_name,
    usename AS user_name,
    application_name,
    backend_type,
    state,
    backend_xid,
    backend_xmin,
    age(backend_xmin) AS xmin_age,
    now() - xact_start AS transaction_age,
    now() - backend_start AS backend_age,
    left(query, 2000) AS query
FROM pg_stat_activity
WHERE backend_xmin IS NOT NULL
   OR backend_xid IS NOT NULL
ORDER BY age(backend_xmin) DESC NULLS LAST, transaction_age DESC NULLS LAST;
