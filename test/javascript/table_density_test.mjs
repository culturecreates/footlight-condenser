import test from "node:test";
import assert from "node:assert/strict";
import { configureTableDensity, densityKey } from "../../app/javascript/table_density.js";

function fixture() {
  const header = { children: [], appendChild(child) { this.children.push(child); } };
  const table = { dataset: { healthSortKey: "portfolio-findings" }, tHead: { rows: [{ cells: [header] }] }, closest: () => null };
  const root = { querySelectorAll: () => [table], createElement: () => ({
    children: [], attrs: {}, append(...children) { this.children.push(...children); },
    setAttribute(k, v) { this.attrs[k] = v; }, addEventListener(k, fn) { this[k] = fn; }
  }) };
  return { root, table, header };
}

test("gear toggles density and restores it on replacement without rebinding", () => {
  const values = new Map();
  const storage = { getItem: k => values.get(k), setItem: (k,v) => values.set(k,v) };
  const first = fixture();
  const path = "/health_portfolio_reports/8";
  configureTableDensity(first.root, storage, path);
  configureTableDensity(first.root, storage, path);
  assert.equal(first.header.children.length, 1);
  const button = first.header.children[0];
  assert.equal(first.table.dataset.tableDensityMode, "normal");
  assert.equal(button.type, "button");
  button.click();
  assert.equal(first.table.dataset.tableDensityMode, "tight");
  assert.equal(button.attrs["aria-pressed"], "true");
  assert.equal(values.get(densityKey(path, first.table, 0)), "tight");
  const replacement = fixture();
  configureTableDensity(replacement.root, storage, path);
  assert.equal(replacement.table.dataset.tableDensityMode, "tight");
  replacement.header.children[0].click();
  assert.equal(replacement.table.dataset.tableDensityMode, "normal");
});

test("existing pairing and journal density controls are not duplicated", () => {
  const f = fixture();
  f.table.closest = () => ({});
  configureTableDensity(f.root, null, "/websites/15/check_pairing");
  assert.equal(f.header.children.length, 0);
});
