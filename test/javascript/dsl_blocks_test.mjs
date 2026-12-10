import assert from "node:assert/strict";
import test from "node:test";
import { editInstructionSlots, createResultPairing, splitInstructions } from "../../app/javascript/dsl_preview.js";

test("untouched slots round trip including empty segments, whitespace, multiline Ruby and library tokens", () => {
  const text = ";;xpath=//h1; \nruby=\n$array.map(&:upcase);$$META_TITLE$$;";
  assert.equal(splitInstructions(text).map(part => part.raw).join(";"), text);
  const edited = editInstructionSlots(text, 2, "edit", "xpath=//h2");
  assert.equal(edited.text, ";;xpath=//h2; \nruby=\n$array.map(&:upcase);$$META_TITLE$$;");
  assert.equal(editInstructionSlots(edited.text, 2, "edit", "xpath=//h1").text, text);
});

test("insert, duplicate, move and remove preserve the existing raw instruction text", () => {
  let next = editInstructionSlots("xpath=//h1;\nruby=$array;", 0, "insert", "$$META_TITLE$$");
  assert.deepEqual(next, { text: "xpath=//h1;\n$$META_TITLE$$;\nruby=$array;", slot: 1 });
  next = editInstructionSlots(next.text, 1, "duplicate");
  assert.deepEqual(next, { text: "xpath=//h1;\n$$META_TITLE$$;\n$$META_TITLE$$;\nruby=$array;", slot: 2 });
  next = editInstructionSlots(next.text, 3, "move", 1);
  assert.deepEqual(next, { text: "xpath=//h1;\nruby=$array;\n$$META_TITLE$$;\n$$META_TITLE$$;", slot: 1 });
  next = editInstructionSlots(next.text, 3, "remove");
  assert.deepEqual(next, { text: "xpath=//h1;\nruby=$array;\n$$META_TITLE$$;", slot: 3 });
  assert.equal(editInstructionSlots("", 0, "insert", "xpath=").text, "xpath=");
});

test("semicolons pasted into one block split using the actual interpreter contract", () => {
  assert.deepEqual(editInstructionSlots("xpath=//h1;manual=x", 0, "edit", "xpath=//h2;;ruby=$array"),
    { text: "xpath=//h2;;ruby=$array;manual=x", slot: 2 });
});

// A small DOM double tracks real node identity and order. No browser dependency.
function node(dataset = {}, comment = false) {
  return {
    dataset, comment, parentNode: null, nodes: [], style: { removeProperty() {} }, classList: { remove() {} },
    get children() { return this.nodes.filter(n => !n.comment); },
    get firstElementChild() { return this.children[0]; },
    append(...items) { for (const n of items) { n.remove(); n.parentNode = this; this.nodes.push(n); } },
    remove() { if (this.parentNode) { this.parentNode.nodes.splice(this.parentNode.nodes.indexOf(this), 1); this.parentNode = null; } },
    before(n) { const parent = this.parentNode; n.remove(); parent.nodes.splice(parent.nodes.indexOf(this), 0, n); n.parentNode = parent; },
    replaceWith(n) { this.before(n); this.remove(); },
    querySelectorAll(selector) {
      if (selector === ":scope > [data-result-slot]") return this.children.filter(n => n.dataset.resultSlot !== undefined);
      if (selector === "[data-block-result-slot]") return this.children.filter(n => n.dataset.blockResultSlot !== undefined);
      return [];
    },
    querySelector(selector) { return this.children.find(n => selector === "[data-source-test-response]" ? n.dataset.receipt : n.dataset.main); }
  };
}

test("library outputs share their owning block, preserving actual DOM nodes and restoring their order", () => {
  const document = { createComment: () => node({}, true) };
  const result = node(), receipt = node({ receipt: true }), main = node({ main: true }), list = node();
  const a = node({ resultSlot: "0" }), b = node({ resultSlot: "0" }), c = node({ resultSlot: "2" });
  const first = node({ blockResultSlot: "0" }), second = node({ blockResultSlot: "2" });
  result.append(receipt); receipt.append(main); main.append(a, b, c); list.append(first, second);
  const pairing = createResultPairing(document, result, list);
  assert.equal(pairing.pair(), true);
  assert.deepEqual(first.children, [a, b]); assert.deepEqual(second.children, [c]);
  assert.equal(main.children.length, 0);
  pairing.restore();
  assert.deepEqual(main.children, [a, b, c]); assert.equal(first.children.length, 0);
  const dependency = node(); receipt.append(dependency);
  assert.equal(pairing.pair(), false); // Dependency stays in the supplemental pane.
  assert.equal(dependency.parentNode, receipt);
  pairing.restore();
  const unlinked = node(); main.append(unlinked);
  assert.equal(pairing.pair(), false);
  assert.deepEqual(main.children, [unlinked]);
  pairing.restore();
  assert.deepEqual(main.children, [a, b, c, unlinked]);
});
