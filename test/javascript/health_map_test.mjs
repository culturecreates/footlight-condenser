import test from "node:test";
import assert from "node:assert/strict";
import { selectHealthMapNode } from "../../app/javascript/health_map.js";

test("selection switches existing inspector and connector without invoking actions", () => {
  const panels = ["refresh","artsdata"].map(mapDetail => ({dataset:{mapDetail},hidden:false}));
  const nodes = ["refresh","artsdata"].map(mapNode => ({dataset:{mapNode},setAttribute(k,v){this[k]=v},removeAttribute(k){delete this[k]}}));
  const edges = ["refresh","artsdata"].map(mapConnector => ({dataset:{mapConnector}}));
  const root = {querySelectorAll(selector){return {"[data-map-detail]":panels,"[data-map-node]":nodes,"[data-map-connector]":edges}[selector]}};
  assert.equal(selectHealthMapNode(root,"artsdata"),true);
  assert.deepEqual(panels.map(p=>p.hidden),[true,false]);
  assert.equal(nodes[1]["aria-current"],"true");
  assert.equal(edges[1].dataset.selected,"true");
  assert.equal(selectHealthMapNode(root,"unknown"),false);
  assert.equal(selectHealthMapNode(root,"refresh"),true);
  assert.deepEqual(panels.map(p=>p.hidden),[false,true]);
});
