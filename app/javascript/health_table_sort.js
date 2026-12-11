// Sort bounded existing rows without another assessment or request.
export function compareHealthValues(left, right, type, direction) {
  const value = raw => {
    const text = String(raw ?? "").trim();
    if (!text || ["—", "Unknown", "Unverified"].includes(text)) return null;
    if (type === "number") return /^-?\d+(?:\.\d+)?$/.test(text) ? Number(text) : null;
    if (type === "date") { const parsed = Date.parse(text); return Number.isFinite(parsed) ? parsed : null; }
    return text;
  };
  const a = value(left), b = value(right);
  if (a === null || b === null) return a === b ? 0 : a === null ? 1 : -1;
  const result = type === "text" ? a.localeCompare(b, undefined, { numeric: true, sensitivity: "base" }) : a - b;
  return direction === "desc" ? -result : result;
}
export function sortHealthTable(table, button, direction) {
  const header = button.closest("th"), index = header.cellIndex, type = button.dataset.healthSortType;
  const read = row => row.cells[index]?.dataset.sortValue ?? row.cells[index]?.textContent ?? "";
  for (const body of table.tBodies) {
    const rows = [...body.rows];
    rows.sort((a, b) => compareHealthValues(read(a), read(b), type, direction));
    rows.forEach(row => body.appendChild(row));
  }
  table.querySelectorAll("thead th[aria-sort]").forEach(th => th.setAttribute("aria-sort", "none"));
  header.setAttribute("aria-sort", direction === "asc" ? "ascending" : "descending");
  table.dataset.healthSortColumn = String(index);
  table.dataset.healthSortDirection = direction;
}
export function captureHealthSorts(root) {
  return [...root.querySelectorAll("table[data-health-sort-key]")].filter(t => t.dataset.healthSortColumn !== undefined)
    .map(t => ({ key: t.dataset.healthSortKey, column: Number(t.dataset.healthSortColumn), direction: t.dataset.healthSortDirection }));
}
export function restoreHealthSorts(root, states) {
  const tables = [...root.querySelectorAll("table[data-health-sort-key]")];
  for (const state of states) {
    const table = tables.find(t => t.dataset.healthSortKey === state.key);
    const button = table?.tHead?.rows[0]?.cells[state.column]?.querySelector("[data-health-sort-type]");
    if (button) sortHealthTable(table, button, state.direction);
  }
}
if (typeof document !== "undefined") {
  document.addEventListener("click", event => {
    const button = event.target.closest?.("button[data-health-sort-type]");
    const table = button?.closest("table[data-health-sortable]");
    if (!table) return;
    const same = table.dataset.healthSortColumn === String(button.closest("th").cellIndex);
    const direction = same ? (table.dataset.healthSortDirection === "asc" ? "desc" : "asc") : button.dataset.healthSortDefault;
    sortHealthTable(table, button, direction);
  });
}
