-- JIT compilation metrics.
SELECT
    left(query, 120) AS query,
    calls,
    jit_functions,
    round(jit_generation_time::numeric, 2) AS jit_generation_ms,
    jit_inlining_count,
    round(jit_inlining_time::numeric, 2) AS jit_inlining_ms,
    jit_optimization_count,
    round(jit_optimization_time::numeric, 2) AS jit_optimization_ms,
    jit_emission_count,
    round(jit_emission_time::numeric, 2) AS jit_emission_ms,
    round(total_exec_time::numeric, 1) AS total_exec_ms
FROM pg_stat_statements
WHERE jit_functions > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY jit_generation_time DESC
LIMIT 20;
