import assert from "node:assert/strict";
import test from "node:test";
import { readFileSync } from "node:fs";
import { configureResourceListPolling, resourceListReportUrl } from "../../app/javascript/resource_list_polling.js";

function fixture(status = "running") {
  const timers = [];
  const listeners = new Map();
  const calls = [];
  const doc = { hidden: false, addEventListener: (name, fn) => listeners.set(name, fn),
    removeEventListener: (name) => listeners.delete(name) };
  const panel = { dataset: { runStatus: status, runId: "7", statusUrl: "/websites/1/resource_list_test.json" },
    isConnected: true, ownerDocument: doc, replaceWith(node) { this.replaced = node; this.isConnected = false; } };
  doc.getElementById = () => panel;
  const options = { setTimer: (fn) => { timers.push(fn); return fn; }, clearTimer: () => {},
    fetcher: async (url, opts) => { calls.push([url, opts]); return { ok: true,
      json: async () => ({ run_id: 7, status: "passed" }), text: async () => "report" }; } };
  return { doc, panel, options, timers, listeners, calls };
}

test("polling is part of the application bundle", () => {
  assert.match(readFileSync(new URL("../../app/javascript/application.js", import.meta.url), "utf8"),
    /import ["']\.\/resource_list_polling["']/);
});

test("report URLs retain query parameters without a literal replacement token", () => {
  assert.equal(resourceListReportUrl("/websites/1/resource_list_test.json"), "/websites/1/resource_list_test");
  assert.equal(resourceListReportUrl("/websites/1/resource_list_test.json?view=qa"), "/websites/1/resource_list_test?view=qa");
});

test("completion performs two GETs and replaces only the report", async () => {
  const f = fixture();
  const original = globalThis.DOMParser;
  const replacement = { dataset: { runStatus: "passed" } };
  globalThis.DOMParser = class { parseFromString() { return { getElementById: () => replacement }; } };
  try {
    configureResourceListPolling(f.doc, f.options);
    await f.timers.shift()();
    assert.deepEqual(f.calls.map(([url]) => url), ["/websites/1/resource_list_test.json", "/websites/1/resource_list_test"]);
    assert(f.calls.every(([, options]) => !options.method && options.cache === "no-store"));
    assert.equal(f.panel.replaced, replacement);
    assert.equal(f.listeners.size, 0);
    assert.equal(f.timers.length, 0);
  } finally {
    if (original === undefined) delete globalThis.DOMParser;
    else globalThis.DOMParser = original;
  }
});

test("finished reports do not poll and removed panels release listeners", async () => {
  const finished = fixture("passed");
  configureResourceListPolling(finished.doc, finished.options);
  assert.equal(finished.timers.length, 0);
  const f = fixture();
  configureResourceListPolling(f.doc, f.options);
  f.panel.isConnected = false;
  await f.timers.shift()();
  assert.equal(f.calls.length, 0);
  assert.equal(f.listeners.size, 0);
});

test("authentication loss stops polling without requesting or altering the report", async () => {
  const f = fixture();
  f.options.fetcher = async () => ({ ok: false, status: 401 });
  configureResourceListPolling(f.doc, f.options);
  await f.timers.shift()();
  assert.equal(f.panel.replaced, undefined);
  assert.equal(f.timers.length, 0);
  assert.equal(f.listeners.size, 0);
});

test("a late response after stopping cannot replace the page", async () => {
  const f = fixture();
  let complete;
  f.options.fetcher = () => new Promise((resolve) => { complete = resolve; });
  const stop = configureResourceListPolling(f.doc, f.options);
  const pending = f.timers.shift()();
  stop();
  complete({ ok: true, json: async () => ({ run_id: 7, status: "passed" }) });
  await pending;
  assert.equal(f.panel.replaced, undefined);
  assert.equal(f.timers.length, 0);
});

test("temporary failures back off without launching another test", async () => {
  const f = fixture();
  const delays = [];
  f.options.setTimer = (fn, ms) => { f.timers.push(fn); delays.push(ms); return fn; };
  f.options.fetcher = async () => { throw new Error("offline"); };
  const stop = configureResourceListPolling(f.doc, f.options);
  await f.timers.shift()();
  await f.timers.shift()();
  assert.deepEqual(delays, [3000, 6000, 12000]);
  assert.equal(f.panel.replaced, undefined);
  stop();
});
