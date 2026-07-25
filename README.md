# PostgreSQL Execution Plan Visualizer

A dependency-free browser tool for visualizing PostgreSQL execution plans.

Paste JSON output from PostgreSQL's `EXPLAIN` command and the page renders:

- an interactive plan tree
- execution time, planning time, and node count
- slowest nodes
- largest actual row counts
- per-node cost, row estimates, timing, buffers, and raw details

## Run locally

Open `index.html` in a browser.

No build step, package install, or server is required.

## Get a PostgreSQL plan

Use JSON format so the visualizer can parse the plan:

```sql
EXPLAIN (ANALYZE, BUFFERS, FORMAT JSON)
SELECT *
FROM orders
WHERE customer_id = 42;
```

Then paste the full JSON output into the input box and click **Visualize plan**.

You can also click **Load sample** to see the expected format.

> `EXPLAIN ANALYZE` actually executes the query. Use plain `EXPLAIN (FORMAT JSON)`
> when you only want PostgreSQL's estimate.

## Supported input

The visualizer accepts the common PostgreSQL JSON structure:

```json
[
  {
    "Plan": {
      "Node Type": "Index Scan"
    },
    "Planning Time": 0.12,
    "Execution Time": 1.34
  }
]
```

It also accepts a single object with a top-level `Plan` property.
