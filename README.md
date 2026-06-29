# pg_monitoring

## Parse memory snapshot JSON

Use `parse_memory_snapshot.sql` to expand `audit.snapshot_hw.value` rows like:

```json
{"memory":[{"range":"0x0000000000000000-0x00000000f7ffffff","size":"3.9G","state":"online","removable":true,"block":"0-30"},{"range":"0x0000000100000000-0x0000000107ffffff","size":"128M","state":"online","removable":true,"block":"32"}]}
```

into:

| memory_range | size | state | removable | block |
| --- | --- | --- | --- | --- |
| `0x0000000000000000-0x00000000f7ffffff` | `3.9G` | `online` | `true` | `0-30` |
| `0x0000000100000000-0x0000000107ffffff` | `128M` | `online` | `true` | `32` |
