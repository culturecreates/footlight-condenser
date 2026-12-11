import assert from "node:assert/strict";
import test from "node:test";
import { sourceSaveSnapshot, setupSourceDirtyState } from "../../app/javascript/source_dirty_state.js";

function target() {
  const listeners = new Map();
  return {
    addEventListener(name, callback) { listeners.set(name, callback); },
    removeEventListener(name, callback) { if (listeners.get(name) === callback) listeners.delete(name); },
    emit(name, event = {}) { listeners.get(name)?.(event); },
    has(name) { return listeners.has(name); }
  };
}
function fixture(initial = "saved") {
  const browser = target();
  const status = { dataset: {}, hidden: true, textContent: "" }, save = { hidden: true };
  const document = { title: "Condenser DEV", defaultView: browser };
  const classes = new Set();
  const form = Object.assign(target(), {
    ownerDocument: document, dataset: { sourceSaveState: initial }, target: "",
    classList: { toggle(name, value) { if (value) classes.add(name); else classes.delete(name); } },
    querySelector(selector) { return selector === "[data-source-dirty-status]" ? status : save; }
  });
  let entries = [["source[algorithm_value]", "xpath=//h1"], ["source[selected]", "0"], ["source[selected]", "1"], ["diagnostic_webpage_id", "12"]];
  const guard = setupSourceDirtyState(form, browser, () => sourceSaveSnapshot(entries));
  return { browser, status, save, document, form, classes, guard, set(index, value) { entries[index][1] = value; form.emit("input"); } };
}
test("source fields only; diagnostic controls and mode switches do not create unsaved changes", () => {
  const f = fixture();
  assert.equal(f.status.textContent, "Saved");
  assert.equal(f.save.hidden, false);
  f.set(3, "13");
  assert.equal(f.guard.dirty(), false);
  assert.equal(f.browser.has("beforeunload"), false);
  f.set(0, "xpath=//h2");
  assert.equal(f.status.textContent, "Unsaved changes");
  assert.equal(f.document.title, "* Condenser DEV");
  let warned = false;
  const event = { preventDefault() { warned = true; } };
  f.browser.emit("beforeunload", event);
  assert.equal(warned, true);
  assert.equal(event.returnValue, "");
  f.set(0, "xpath=//h1");
  assert.equal(f.browser.has("beforeunload"), false);
  assert.equal(f.status.textContent, "Saved");
  f.set(2, "0");
  assert.equal(f.guard.dirty(), true); // Configuration also matters.
});
test("only uncancelled same-tab Source save suppresses unload; it does not claim saved", () => {
  const f = fixture();
  f.set(0, "ruby=$array");
  f.browser.emit("submit", { target: {} });
  f.browser.emit("submit", { target: f.form, defaultPrevented: true });
  f.browser.emit("submit", { target: f.form, submitter: { formTarget: "_blank" } });
  assert.equal(f.browser.has("beforeunload"), true);
  f.browser.emit("submit", { target: f.form });
  assert.equal(f.browser.has("beforeunload"), false);
  assert.equal(f.status.textContent, "Saving…");
  assert.equal(f.guard.dirty(), true);
  f.browser.emit("pageshow");
  assert.equal(f.status.textContent, "Unsaved changes");
  assert.equal(f.browser.has("beforeunload"), true);
});
test("validation failure remains unsaved and a new untouched Source is not called saved", () => {
  const failed = fixture("failed");
  assert.equal(failed.status.textContent, "Unsaved changes");
  assert.equal(failed.browser.has("beforeunload"), true);
  const fresh = fixture("new");
  assert.equal(fresh.status.textContent, "New Source");
  assert.equal(fresh.browser.has("beforeunload"), false);
});
