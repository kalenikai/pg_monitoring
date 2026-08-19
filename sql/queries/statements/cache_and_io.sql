-- Buffer cache efficiency and temp I/O pressure.
SELECT
    left(query, 100) AS query,
    calls,
    round(total_exec_time::numeric, 1) AS total_ms,
    shared_blks_hit,
    shared_blks_read,
    shared_blks_dirtied,
    shared_blks_written,
    round(
        (100.0 * shared_blks_hit / nullif(shared_blks_hit + shared_blks_read, 0))::numeric,
        2
    ) AS shared_hit_pct,
    local_blks_hit,
    local_blks_read,
    local_blks_dirtied,
    local_blks_written,
    temp_blks_read,
    temp_blks_written,
    round(blk_read_time::numeric, 2) AS blk_read_ms,
    round(blk_write_time::numeric, 2) AS blk_write_ms,
    round(temp_blk_read_time::numeric, 2) AS temp_blk_read_ms,
    round(temp_blk_write_time::numeric, 2) AS temp_blk_write_ms
FROM pg_stat_statements
WHERE (shared_blks_read + temp_blks_read + temp_blks_written
        + local_blks_read + local_blks_written) > 0
  AND query NOT ILIKE '%pg_stat_statements%'
ORDER BY shared_blks_read DESC, temp_blks_written DESC
LIMIT 20;
