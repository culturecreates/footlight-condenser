import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";

const script = readFileSync(new URL("../../app/javascript/navigation/header.js", import.meta.url), "utf8");

function page(storage = new Map(), blocked = false) {
  const root = { dataset: {} };
  const listeners = new Map(), attrs = new Map();
  const toggle = { hidden: true, setAttribute: (k,v) => attrs.set(k,v), addEventListener: (k,v) => listeners.set("toggle:" + k,v) };
  const header = { querySelector: selector => selector === "[data-sidebar-toggle]" ? toggle : null, addEventListener() {} };
  const document = { documentElement: root, querySelector: () => header, addEventListener: (k,v) => listeners.set(k,v) };
  const window = { addEventListener: (k,v) => listeners.set(k,v), get localStorage() {
    if (blocked) throw Error("blocked");
    return { getItem: key => storage.get(key), setItem: (key,value) => storage.set(key,value) };
  }};
  runInNewContext(script, {document, window});
  listeners.get("DOMContentLoaded")();
  return { root, toggle, attrs, click: () => listeners.get("toggle:click")(), restore: () => listeners.get("pageshow")({persisted:true}) };
}

test("sidebar collapse persists across navigation with accessible state", () => {
  const storage = new Map();
  const first = page(storage);
  assert.equal(first.toggle.hidden, false);
  assert.equal(first.attrs.get("aria-expanded"), "true");
  first.click();
  assert.equal(first.root.dataset.sidebarCollapsed, "true");
  assert.equal(first.attrs.get("aria-expanded"), "false");
  const second = page(storage);
  assert.equal(second.root.dataset.sidebarCollapsed, "true");
  second.click();
  first.restore();
  assert.equal(first.root.dataset.sidebarCollapsed, "false");
  assert.equal(first.attrs.get("aria-label"), "Collapse sidebar");
});

test("sidebar remains collapsible when localStorage is unavailable", () => {
  const current = page(new Map(), true);
  current.click();
  assert.equal(current.root.dataset.sidebarCollapsed, "true");
  current.click();
  assert.equal(current.root.dataset.sidebarCollapsed, "false");
});
