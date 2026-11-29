import assert from "node:assert/strict";
import test from "node:test";
import { configurePairingSections } from "../../app/javascript/pairing_section_state.js";

function fixture({ site = "584", mode = "observed", storage, initial = {} } = {}) {
  const sections = ["keyed", mode, "natural"].map((id) => ({
    open: initial[id] ?? id === "keyed",
    dataset: { pairingSection: id },
    events: {},
    addEventListener(type, callback) { (this.events[type] ||= []).push(callback); },
    toggle() { this.open = !this.open; this.events.toggle?.forEach((fn) => fn()); }
  }));
  const panel = { dataset: { pairingWebsiteId: site },
    querySelectorAll: () => sections };
  const root = { getElementById: (id) => id === "website-check-pairing" ? panel : null };
  configurePairingSections(root, storage);
  return { sections, panel };
}

function store() {
  const values = new Map();
  return {
    getItem(key) { return values.get(key) ?? null; },
    setItem(key, value) { values.set(key, value); }
  };
}

test("density reload restores each manually expanded or collapsed comparison", () => {
  const storage = store();
  const before = fixture({ storage });
  before.sections[1].toggle(); // open observed
  before.sections[2].toggle(); // open natural
  before.sections[0].toggle(); // close keyed
  const after = fixture({ storage });
  assert.deepEqual(after.sections.map((section) => section.open), [false, true, true]);
  configurePairingSections({ getElementById: () => after.panel }, storage);
  assert.equal(after.sections[0].events.toggle.length, 1);
});

test("date ordering uses the same observation section key as website ordering", () => {
  const storage = store();
  const website = fixture({ storage });
  website.sections[1].toggle();
  const byDate = fixture({ storage, mode: "observed" });
  assert.equal(byDate.sections[1].open, true);
});

test("different websites do not share open state", () => {
  const storage = store();
  fixture({ storage }).sections[2].toggle();
  const other = fixture({ site: "999", storage });
  assert.equal(other.sections[2].open, false);
});

test("unavailable sessionStorage leaves native default disclosure working", () => {
  const blocked = { getItem() { throw new Error("blocked"); }, setItem() { throw new Error("blocked"); } };
  const result = fixture({ storage: blocked });
  assert.deepEqual(result.sections.map((section) => section.open), [true, false, false]);
  result.sections[1].toggle();
  assert.equal(result.sections[1].open, true);
});

test("a denied sessionStorage getter does not interrupt page initialization", () => {
  const original = globalThis.window;
  globalThis.window = Object.defineProperty({}, "sessionStorage", { get() { throw new Error("SecurityError"); } });
  try { assert.doesNotThrow(() => fixture()); }
  finally {
    if (original === undefined) delete globalThis.window;
    else globalThis.window = original;
  }
});
