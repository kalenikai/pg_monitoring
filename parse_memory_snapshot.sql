-- Expand audit.snapshot_hw memory JSON into a relational table.
select
    memory_entry."range" as memory_range,
    memory_entry.size,
    memory_entry.state,
    memory_entry.removable,
    memory_entry.block
from audit.snapshot_hw as snapshot
cross join lateral jsonb_to_recordset((snapshot.value::jsonb -> 'memory')) as memory_entry(
    "range" text,
    size text,
    state text,
    removable boolean,
    block text
)
where snapshot.type = 'memory'
  and snapshot.run_id = 306;
