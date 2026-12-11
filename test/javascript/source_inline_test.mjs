import assert from "node:assert/strict";
import test from "node:test";
import { setupInlineSourceTest } from "../../app/javascript/dsl_preview.js";

function element(dataset = {}) {
  const handlers = new Map();
  return {
    dataset, hidden: true, disabled: false, textContent: "", children: [],
    addEventListener(name, handler) { handlers.set(name, handler); },
    emit(name) { return handlers.get(name)?.(); },
    replaceChildren(...children) { this.children = children; },
    setAttribute() {}, removeAttribute() {}
  };
}

test("inline runs submit only current DSL and sample, keep snapshots per sample, never replace editor", async () => {
  const sample = Object.assign(element(), { value: "12" });
  const editor = Object.assign(element(), { value: "xpath=//h1", ownerDocument: {
    querySelector: () => ({ content: "csrf-token" })
  } });
  const result = element(), status = element(), overview = element();
  const receiptOverview = element();
  const buttons = ["cached", "fresh", "repeat"].map(diagnosticMode => element({ diagnosticMode }));
  const panel = Object.assign(element({ inlineSourceTest: "/sources/1/cached_test" }), {
    querySelector: selector => ({ "[data-diagnostic-sample]": sample, "[data-diagnostic-status]": status, "[data-diagnostic-result]": result, "[data-diagnostic-overview]": overview })[selector],
    querySelectorAll: () => buttons
  });
  const workspace = { querySelector: () => panel };
  const requests = [];
  const oldParser = globalThis.DOMParser;
  globalThis.DOMParser = class {
    parseFromString(body) { return { querySelector: () => ({ dataset: JSON.parse(body), querySelector: selector => selector === ".cached-test-overview" ? receiptOverview : null }) }; }
  };
  let settled = 0;
  const linkStates = [];
  const links = { setEnabled(value) { linkStates.push(value); } };
  const request = async (url, options) => {
    const fields = Object.fromEntries(options.body);
    requests.push({ url, fields, options });
    return { ok: true, text: async () => JSON.stringify({
      activeToken: fields.document_mode === "repeat" ? fields.snapshot_token : fields.document_mode + "-" + fields.webpage_id,
      documentFingerprint: fields.document_mode === "repeat" ? fields.document_fingerprint : fields.document_mode + "-fingerprint-" + fields.webpage_id
    }) };
  };
  try {
    setupInlineSourceTest(workspace, editor, () => settled++, request, links);
    assert.equal(panel.hidden, false);
    assert.equal(buttons[2].hidden, true);
    await buttons[0].emit("click");
    assert.deepEqual(requests[0].fields, { inline: "1", webpage_id: "12", draft_algorithm: "xpath=//h1", document_mode: "cached" });
    assert.equal(requests[0].options.headers["X-CSRF-Token"], "csrf-token");
    assert.equal(buttons[2].hidden, false);
    assert.equal(linkStates.at(-1), true);
    editor.value = "xpath=//h2";
    editor.emit("input");
    assert.match(status.textContent, /previous draft/);
    assert.equal(linkStates.at(-1), false);
    await buttons[1].emit("click");
    assert.equal(requests[1].fields.snapshot_token, "cached-12");
    assert.equal(requests[1].fields.draft_algorithm, "xpath=//h2");
    assert.equal(buttons[2].hidden, false);
    sample.value = "13";
    sample.emit("change");
    assert.equal(buttons[2].hidden, true);
    await buttons[0].emit("click");
    assert.equal(requests[2].fields.snapshot_token, undefined);
    sample.value = "12";
    sample.emit("change");
    await buttons[2].emit("click");
    assert.equal(requests[3].fields.document_mode, "repeat");
    assert.equal(requests[3].fields.snapshot_token, "fresh-12");
    assert.equal(requests[3].fields.document_fingerprint, "fresh-fingerprint-12");
    assert.equal(editor.value, "xpath=//h2");
    assert.equal(settled, 4);
    assert.equal(result.children.length, 1);
    assert.deepEqual(overview.children, [receiptOverview]);
  } finally {
    if (oldParser === undefined) delete globalThis.DOMParser;
    else globalThis.DOMParser = oldParser;
  }
});
