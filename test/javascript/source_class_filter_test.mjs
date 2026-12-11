import assert from "node:assert/strict";
import test from "node:test";
import { filterSourceProperties, configureSourceClassFilters } from "../../app/javascript/source_class_filter.js";

const option = (value) => ({ value, cloneNode() { return option(value); } });
const group = (rdfsClass, values) => ({
  dataset: { rdfsClass }, children: values.map(option), cloneNode() { return group(rdfsClass, values); }
});
function harness() {
  const catalog = { children: [group("Event", ["1"]), group("Event", ["2"]), group("Place", ["3", "4"]), group("Person", ["5"])] };
  const property = {
    value: "3", options: [option(""), ...catalog.children.flatMap((g) => g.children)],
    replaceChildren(any, ...groups) { this.options = [any, ...groups.flatMap((g) => g.children)]; }
  };
  return { property, catalog };
}

test("switching to Event removes incompatible properties and clears a stale selection", () => {
  const { property, catalog } = harness();
  filterSourceProperties(property, catalog, "Event");
  assert.deepEqual(property.options.map((o) => o.value), ["", "1", "2"]);
  assert.equal(property.value, "");
  property.value = "2";
  filterSourceProperties(property, catalog, "");
  assert.deepEqual(property.options.map((o) => o.value), ["", "1", "2", "3", "4", "5"]);
  assert.equal(property.value, "2");
  filterSourceProperties(property, catalog, "Person");
  assert.deepEqual(property.options.map((o) => o.value), ["", "5"]);
  assert.equal(property.value, "");
  assert.equal(catalog.children.length, 4);
});

test("compatible selection is retained and a class without properties offers Any", () => {
  const { property, catalog } = harness();
  filterSourceProperties(property, catalog, "Place");
  assert.equal(property.value, "3");
  assert.deepEqual(property.options.map((o) => o.value), ["", "3", "4"]);
  filterSourceProperties(property, catalog, "ResourceList");
  assert.deepEqual(property.options.map((o) => o.value), [""]);
  assert.equal(property.value, "");
});

test("class changes filter immediately without submitting the form and bind once", () => {
  const { property, catalog } = harness();
  const handlers = [];
  const klass = { value: "Event", addEventListener(name, fn) { assert.equal(name, "change"); handlers.push(fn); } };
  const controls = {
    "[data-source-class-filter]": klass,
    "[data-source-property-filter]": property,
    "template[data-source-property-catalog]": { content: { querySelector: () => catalog } }
  };
  const form = { querySelector: (selector) => controls[selector], requestSubmit: () => assert.fail("unexpected submit") };
  const root = { querySelectorAll: () => [form] };
  configureSourceClassFilters(root);
  configureSourceClassFilters(root);
  assert.equal(handlers.length, 1);
  handlers[0]();
  assert.deepEqual(property.options.map((o) => o.value), ["", "1", "2"]);
});
