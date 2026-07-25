const samplePlan = [
  {
    "Plan": {
      "Node Type": "Nested Loop",
      "Parallel Aware": false,
      "Async Capable": false,
      "Startup Cost": 0.57,
      "Total Cost": 38.76,
      "Plan Rows": 3,
      "Plan Width": 72,
      "Actual Startup Time": 0.074,
      "Actual Total Time": 1.814,
      "Actual Rows": 5,
      "Actual Loops": 1,
      "Shared Hit Blocks": 28,
      "Shared Read Blocks": 6,
      "Plans": [
        {
          "Node Type": "Index Scan",
          "Parent Relationship": "Outer",
          "Index Name": "idx_orders_customer_id",
          "Relation Name": "orders",
          "Alias": "o",
          "Startup Cost": 0.29,
          "Total Cost": 17.34,
          "Plan Rows": 5,
          "Plan Width": 40,
          "Actual Startup Time": 0.037,
          "Actual Total Time": 0.531,
          "Actual Rows": 5,
          "Actual Loops": 1,
          "Index Cond": "(customer_id = 42)",
          "Shared Hit Blocks": 12,
          "Shared Read Blocks": 2
        },
        {
          "Node Type": "Index Scan",
          "Parent Relationship": "Inner",
          "Index Name": "customers_pkey",
          "Relation Name": "customers",
          "Alias": "c",
          "Startup Cost": 0.28,
          "Total Cost": 4.27,
          "Plan Rows": 1,
          "Plan Width": 32,
          "Actual Startup Time": 0.053,
          "Actual Total Time": 0.221,
          "Actual Rows": 1,
          "Actual Loops": 5,
          "Index Cond": "(id = o.customer_id)",
          "Shared Hit Blocks": 16,
          "Shared Read Blocks": 4
        }
      ]
    },
    "Planning Time": 0.341,
    "Execution Time": 1.923
  }
];

const input = document.querySelector("#plan-input");
const visualizeButton = document.querySelector("#visualize");
const loadSampleButton = document.querySelector("#load-sample");
const clearButton = document.querySelector("#clear-input");
const statusEl = document.querySelector("#status");
const summaryEl = document.querySelector("#summary");
const treeEl = document.querySelector("#plan-tree");
const detailsEl = document.querySelector("#details");

let selectedNodeId = null;

visualizeButton.addEventListener("click", () => {
  renderFromInput();
});

loadSampleButton.addEventListener("click", () => {
  input.value = JSON.stringify(samplePlan, null, 2);
  renderFromInput();
});

clearButton.addEventListener("click", () => {
  input.value = "";
  selectedNodeId = null;
  setStatus("");
  setEmptyState();
});

input.addEventListener("keydown", (event) => {
  if ((event.ctrlKey || event.metaKey) && event.key === "Enter") {
    renderFromInput();
  }
});

function renderFromInput() {
  setStatus("");

  let parsed;
  try {
    parsed = JSON.parse(input.value.trim());
  } catch (error) {
    setStatus(`Invalid JSON: ${error.message}`, "error");
    return;
  }

  const explain = normalizeExplainOutput(parsed);
  if (!explain || !explain.plan) {
    setStatus("Could not find a top-level Plan object in the JSON.", "error");
    return;
  }

  selectedNodeId = "node-0";
  const flattened = flattenPlan(explain.plan);
  const totals = getTotals(flattened, explain);

  renderSummary(flattened, totals, explain);
  renderTree(explain.plan, totals);
  renderDetails(flattened[0].node);
  setStatus(`Rendered ${flattened.length} plan node${flattened.length === 1 ? "" : "s"}.`, "success");
}

function normalizeExplainOutput(parsed) {
  const root = Array.isArray(parsed) ? parsed[0] : parsed;
  if (!root) {
    return null;
  }

  if (root.Plan) {
    return {
      plan: root.Plan,
      planningTime: root["Planning Time"],
      executionTime: root["Execution Time"],
      triggers: root.Triggers || []
    };
  }

  if (root.plan) {
    return {
      plan: root.plan,
      planningTime: root.planningTime,
      executionTime: root.executionTime,
      triggers: root.triggers || []
    };
  }

  if (root["QUERY PLAN"] && Array.isArray(root["QUERY PLAN"])) {
    return normalizeExplainOutput(root["QUERY PLAN"]);
  }

  return null;
}

function flattenPlan(node, depth = 0, path = "0") {
  const current = [{ node, depth, id: `node-${path}` }];
  const children = Array.isArray(node.Plans) ? node.Plans : [];

  children.forEach((child, index) => {
    current.push(...flattenPlan(child, depth + 1, `${path}-${index}`));
  });

  return current;
}

function getTotals(flattened, explain) {
  const maxActualTime = Math.max(
    ...flattened.map(({ node }) => numberOrZero(node["Actual Total Time"]) * numberOrOne(node["Actual Loops"]))
  );
  const maxCost = Math.max(...flattened.map(({ node }) => numberOrZero(node["Total Cost"])));
  const totalBuffers = flattened.reduce((sum, { node }) => {
    return sum + bufferHits(node) + bufferReads(node) + bufferWrites(node);
  }, 0);

  return {
    maxActualTime,
    maxCost,
    totalBuffers,
    executionTime: explain.executionTime
  };
}

function renderSummary(flattened, totals, explain) {
  summaryEl.className = "summary-grid";
  summaryEl.replaceChildren();

  const slowest = [...flattened]
    .sort((a, b) => nodeElapsed(b.node) - nodeElapsed(a.node))
    .slice(0, 3);
  const highestRows = [...flattened]
    .sort((a, b) => numberOrZero(b.node["Actual Rows"]) - numberOrZero(a.node["Actual Rows"]))
    .slice(0, 3);

  const cards = [
    metricCard("Nodes", flattened.length),
    metricCard("Execution time", formatMs(explain.executionTime ?? nodeElapsed(flattened[0].node))),
    metricCard("Planning time", formatMs(explain.planningTime)),
    metricCard("Buffers", formatNumber(totals.totalBuffers))
  ];

  cards.forEach((card) => summaryEl.appendChild(card));

  summaryEl.appendChild(summaryList("Slowest nodes", slowest, (entry) => {
    return `${nodeLabel(entry.node)} - ${formatMs(nodeElapsed(entry.node))}`;
  }));

  summaryEl.appendChild(summaryList("Largest actual rows", highestRows, (entry) => {
    return `${nodeLabel(entry.node)} - ${formatNumber(entry.node["Actual Rows"])} rows`;
  }));
}

function renderTree(rootNode, totals) {
  treeEl.className = "plan-tree";
  treeEl.replaceChildren(renderNode(rootNode, "node-0", totals));
}

function renderNode(node, id, totals) {
  const wrapper = document.createElement("article");
  wrapper.className = "plan-node";
  wrapper.dataset.nodeId = id;
  wrapper.style.setProperty("--depth", String(id.split("-").length - 2));

  const timeShare = totals.maxActualTime > 0 ? nodeElapsed(node) / totals.maxActualTime : 0;
  const costShare = totals.maxCost > 0 ? numberOrZero(node["Total Cost"]) / totals.maxCost : 0;
  const intensity = Math.max(timeShare, costShare);

  wrapper.style.setProperty("--intensity", String(Math.max(0.08, intensity)));

  if (id === selectedNodeId) {
    wrapper.classList.add("selected");
  }

  const button = document.createElement("button");
  button.type = "button";
  button.className = "node-card";
  button.addEventListener("click", () => {
    selectedNodeId = id;
    document.querySelectorAll(".plan-node.selected").forEach((el) => el.classList.remove("selected"));
    wrapper.classList.add("selected");
    renderDetails(node);
  });

  const header = document.createElement("div");
  header.className = "node-header";

  const title = document.createElement("h3");
  title.textContent = nodeLabel(node);

  const badge = document.createElement("span");
  badge.className = `node-badge ${badgeClass(node)}`;
  badge.textContent = node["Node Type"] || "Unknown";

  header.append(title, badge);

  const meta = document.createElement("dl");
  meta.className = "node-metrics";
  addMetric(meta, "Actual time", formatMs(nodeElapsed(node)));
  addMetric(meta, "Rows", rowEstimate(node));
  addMetric(meta, "Cost", costRange(node));
  addMetric(meta, "Buffers", bufferSummary(node));

  const progress = document.createElement("div");
  progress.className = "node-progress";
  progress.style.setProperty("--width", `${Math.max(5, Math.round(intensity * 100))}%`);

  button.append(header, meta, progress);
  wrapper.appendChild(button);

  const children = Array.isArray(node.Plans) ? node.Plans : [];
  if (children.length > 0) {
    const childList = document.createElement("div");
    childList.className = "node-children";
    children.forEach((child, index) => {
      childList.appendChild(renderNode(child, `${id}-${index}`, totals));
    });
    wrapper.appendChild(childList);
  }

  return wrapper;
}

function renderDetails(node) {
  detailsEl.className = "details";
  detailsEl.replaceChildren();

  const title = document.createElement("h3");
  title.textContent = nodeLabel(node);

  const table = document.createElement("table");
  table.className = "details-table";

  Object.entries(node)
    .filter(([key]) => key !== "Plans")
    .sort(([a], [b]) => a.localeCompare(b))
    .forEach(([key, value]) => {
      const row = document.createElement("tr");
      const label = document.createElement("th");
      const cell = document.createElement("td");
      label.scope = "row";
      label.textContent = key;
      cell.textContent = formatValue(value);
      row.append(label, cell);
      table.appendChild(row);
    });

  detailsEl.append(title, table);
}

function metricCard(label, value) {
  const card = document.createElement("div");
  card.className = "metric-card";

  const labelEl = document.createElement("span");
  labelEl.textContent = label;

  const valueEl = document.createElement("strong");
  valueEl.textContent = value === undefined || value === null || value === "" ? "n/a" : String(value);

  card.append(labelEl, valueEl);
  return card;
}

function summaryList(title, entries, formatter) {
  const section = document.createElement("div");
  section.className = "summary-list";

  const heading = document.createElement("h3");
  heading.textContent = title;

  const list = document.createElement("ol");
  entries.forEach((entry) => {
    const item = document.createElement("li");
    item.textContent = formatter(entry);
    list.appendChild(item);
  });

  section.append(heading, list);
  return section;
}

function addMetric(container, label, value) {
  const group = document.createElement("div");
  const dt = document.createElement("dt");
  const dd = document.createElement("dd");
  dt.textContent = label;
  dd.textContent = value;
  group.append(dt, dd);
  container.appendChild(group);
}

function nodeLabel(node) {
  const parts = [node["Node Type"] || "Unknown node"];

  if (node["Relation Name"]) {
    parts.push(node["Relation Name"]);
  }

  if (node["Index Name"]) {
    parts.push(`using ${node["Index Name"]}`);
  }

  if (node["Join Type"]) {
    parts.push(`(${node["Join Type"]})`);
  }

  return parts.join(" ");
}

function nodeElapsed(node) {
  return numberOrZero(node["Actual Total Time"]) * numberOrOne(node["Actual Loops"]);
}

function rowEstimate(node) {
  const actualRows = node["Actual Rows"];
  const planRows = node["Plan Rows"];

  if (actualRows === undefined && planRows === undefined) {
    return "n/a";
  }

  return `${formatNumber(actualRows)} / est ${formatNumber(planRows)}`;
}

function costRange(node) {
  if (node["Startup Cost"] === undefined && node["Total Cost"] === undefined) {
    return "n/a";
  }

  return `${formatNumber(node["Startup Cost"])}..${formatNumber(node["Total Cost"])}`;
}

function bufferSummary(node) {
  const hits = bufferHits(node);
  const reads = bufferReads(node);
  const writes = bufferWrites(node);

  if (hits + reads + writes === 0) {
    return "n/a";
  }

  return `hit ${formatNumber(hits)}, read ${formatNumber(reads)}${writes ? `, write ${formatNumber(writes)}` : ""}`;
}

function bufferHits(node) {
  return numberOrZero(node["Shared Hit Blocks"]) + numberOrZero(node["Local Hit Blocks"]);
}

function bufferReads(node) {
  return (
    numberOrZero(node["Shared Read Blocks"]) +
    numberOrZero(node["Local Read Blocks"]) +
    numberOrZero(node["Temp Read Blocks"])
  );
}

function bufferWrites(node) {
  return (
    numberOrZero(node["Shared Dirtied Blocks"]) +
    numberOrZero(node["Shared Written Blocks"]) +
    numberOrZero(node["Local Dirtied Blocks"]) +
    numberOrZero(node["Local Written Blocks"]) +
    numberOrZero(node["Temp Written Blocks"])
  );
}

function badgeClass(node) {
  const type = String(node["Node Type"] || "").toLowerCase();
  if (type.includes("scan")) return "scan";
  if (type.includes("join") || type.includes("loop")) return "join";
  if (type.includes("sort") || type.includes("aggregate")) return "work";
  return "other";
}

function formatMs(value) {
  if (value === undefined || value === null || Number.isNaN(Number(value))) {
    return "n/a";
  }

  return `${Number(value).toLocaleString(undefined, { maximumFractionDigits: 3 })} ms`;
}

function formatNumber(value) {
  if (value === undefined || value === null || Number.isNaN(Number(value))) {
    return "n/a";
  }

  return Number(value).toLocaleString(undefined, { maximumFractionDigits: 3 });
}

function formatValue(value) {
  if (Array.isArray(value) || (value && typeof value === "object")) {
    return JSON.stringify(value, null, 2);
  }

  return String(value);
}

function numberOrZero(value) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

function numberOrOne(value) {
  const parsed = Number(value);
  return Number.isFinite(parsed) ? parsed : 1;
}

function setStatus(message, type = "") {
  statusEl.textContent = message;
  statusEl.className = type;
}

function setEmptyState() {
  summaryEl.className = "summary-grid empty";
  summaryEl.innerHTML = "<p>Paste a plan and click <strong>Visualize plan</strong>.</p>";
  treeEl.className = "plan-tree empty";
  treeEl.innerHTML = "<p>No plan rendered yet.</p>";
  detailsEl.className = "details empty";
  detailsEl.innerHTML = "<p>Select a node to inspect all available fields.</p>";
}
