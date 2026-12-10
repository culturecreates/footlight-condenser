import assert from "node:assert/strict";
import test from "node:test";
import { createColorizer, tokenizeBody, sourceSlotAt, alignmentGap } from "../../app/javascript/dsl_preview.js";

const kinds = { xpath: "extraction", api: "navigation" };
test("initial and on-demand coloring preserves every character", () => {
  const text = 'xpath=//h1;'+ '\n' +'ruby=$array.map{|e| "<script>Événement</script>"};$$META_TITLE$$;%%RL-URL%%;api="$$SELF_URL$$/x";';
  const colorizer = createColorizer(kinds);
  const steps = colorizer.update(text, 0, true);
  assert.equal(steps.map(s => s.raw + (s.separator ? ";" : "")).join(""), text);
  assert.deepEqual(steps.filter(s => s.description).map(s => s.description.kind), ["extraction", "ruby-a", "library", "library", "navigation"]);
  for (const s of steps.filter(s => s.description)) {
    assert.equal(s.tokens.map(t => t.text).join(""), s.description.body);
  }
});

test("typing uses basic colors; crossing instruction boundary tokenizes the previous instruction only", () => {
  const calls = [];
  const colorizer = createColorizer(kinds, (body, prefix) => {
    calls.push(prefix);
    return tokenizeBody(body, prefix);
  });
  const xpath = "xpath=//div[@class='tarifications']";
  let steps = colorizer.update(xpath, xpath.length);
  assert.equal(steps[0].tokens, undefined);
  assert.deepEqual(calls, []);
  const draft = xpath + ";ruby=$array";
  steps = colorizer.update(draft, draft.length);
  const xpathTokens = steps[0].tokens;
  assert.ok(xpathTokens);
  assert.equal(steps[1].tokens, undefined);
  assert.deepEqual(calls, ["xpath="]);
  steps = colorizer.update(draft + ".first", draft.length + 6);
  assert.equal(steps[0].tokens, xpathTokens);
  assert.deepEqual(calls, ["xpath="]);
  steps = colorizer.update(draft + ".first", 1);
  assert.ok(steps[1].tokens);
  assert.deepEqual(calls, ["xpath=", "ruby="]);
});

test("editing invalidates only the changed instruction, paste and manual tokenization work", () => {
  const colorizer = createColorizer(kinds);
  const text = "xpath=//h1;ruby=$array;api='x'";
  let steps = colorizer.update(text, 0, true);
  const unchanged = steps[1].tokens;
  steps = colorizer.update("xpath=//h2;ruby=$array;api='x'", 9);
  assert.equal(steps[0].tokens, undefined);
  assert.equal(steps[1].tokens, unchanged);
  steps = colorizer.update("xpath=//h2;ruby=$array;api='x'", 9, true);
  assert.ok(steps[0].tokens);
  assert.equal(steps[1].tokens, unchanged);
});

test("tokenization failure preserves the original instruction", () => {
  const colorizer = createColorizer(kinds, () => { throw Error("invalid"); });
  const step = colorizer.update("xpath=//[", 8, true)[0];
  assert.equal(step.raw, "xpath=//[");
  assert.equal(step.tokens, undefined);
  assert.equal(step.description.kind, "extraction");
});

test("source slots match literal segments including blanks and multiline Ruby", () => {
  const text = "xpath=//h1;;\nruby=\n$array;$$A$$;$$A$$";
  assert.equal(sourceSlotAt(text, 3), 0);
  assert.equal(sourceSlotAt(text, text.indexOf("$array")), 2);
  assert.equal(sourceSlotAt(text, text.lastIndexOf("$$A$$") + 2), 4);
});

test("alignment spaces outputs towards visible instruction ends without moving earlier results backwards", () => {
  assert.equal(alignmentGap(435, 300, 100, 600), 135);
  assert.equal(alignmentGap(250, 300, 100, 600), 0);
  assert.equal(alignmentGap(700, 300, 100, 600), 0);
  assert.equal(alignmentGap(80, 300, 100, 600), 0);
});
