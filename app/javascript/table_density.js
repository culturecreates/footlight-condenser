// Presentation only. Do not alter query order, pagination, row grouping,
// disclosure state or the server-side pairing density contract.
const SELECTOR = [
  "table[data-health-sortable]", ".harmonized-table-shell table",
  "table.website-index-table", "table.monitoring-table", "table.messages-table"
].join(", ");
const preferences = new Map();

export function densityKey(path, table, index) {
  return "footlight:table-density:" + path + ":" + (table.dataset.tableDensityKey || table.dataset.healthSortKey || index);
}

export function configureTableDensity(root = globalThis.document, storage, path = globalThis.location?.pathname || "") {
  if (!root?.querySelectorAll || !root?.createElement) return;
  if (storage === undefined) {
    try { storage = globalThis.sessionStorage; } catch { storage = null; }
  }
  const tables = [...root.querySelectorAll(SELECTOR)];
  tables.forEach((table, index) => {
    if (table.closest(".pairing-review-page, #health-operation-journal") || table.dataset.tableDensityBound === "true") return;
    const header = table.tHead?.rows[0]?.cells;
    if (!header?.length) return;
    const key = densityKey(path, table, index);
    let mode = preferences.get(key);
    if (!mode) {
      try { mode = storage?.getItem(key); } catch { /* storage unavailable */ }
    }
    mode = mode === "tight" ? "tight" : "normal";

    const button = root.createElement("button");
    button.type = "button";
    button.className = "table-density-switch";
    button.id = "table-density-switch-" + index;
    const gear = root.createElement("span");
    gear.textContent = "⚙";
    gear.setAttribute("aria-hidden", "true");
    const label = root.createElement("span");
    button.append(gear, label);
    const apply = () => {
      table.dataset.tableDensityMode = mode;
      const target = mode === "tight" ? "Relaxed" : "Tight";
      label.textContent = target;
      button.title = "Switch to " + target.toLowerCase() + " rows";
      button.setAttribute("aria-label", button.title);
      button.setAttribute("aria-pressed", String(mode === "tight"));
    };
    button.addEventListener("click", () => {
      mode = mode === "tight" ? "normal" : "tight";
      preferences.set(key, mode);
      try { storage?.setItem(key, mode); } catch { /* storage unavailable */ }
      apply();
    });
    header[header.length - 1].appendChild(button);
    table.dataset.tableDensityBound = "true";
    apply();
  });
}

if (typeof document !== "undefined") {
  const initialize = () => configureTableDensity();
  document.addEventListener("DOMContentLoaded", initialize);
  document.addEventListener("turbo:load", initialize);
  if (document.readyState !== "loading") initialize();
}
