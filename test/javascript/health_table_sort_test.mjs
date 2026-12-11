import test from "node:test";
import assert from "node:assert/strict";
import { compareHealthValues, sortHealthTable, captureHealthSorts, restoreHealthSorts } from "../../app/javascript/health_table_sort.js";

test("numeric counts, zero and unknown sort correctly in both directions", () => {
  const values = ["", "9", "713", "0", "32"];
  assert.deepEqual(values.slice().sort((a,b) => compareHealthValues(a,b,"number","desc")), ["713","32","9","0",""]);
  assert.deepEqual(values.slice().sort((a,b) => compareHealthValues(a,b,"number","asc")), ["0","9","32","713",""]);
  assert.equal(compareHealthValues("2026-12-09T22:00:00-05:00","2026-12-10T02:30:00Z","date","asc") > 0, true);
  assert.equal(compareHealthValues("Site 2","Site 10","text","asc") < 0, true);
});
test("compound display uses numeric keys and sort survives polling replacement", () => {
  const header = { cellIndex: 0, setAttribute(name,value) { this[name] = value; } };
  const button = { closest: () => header, dataset: { healthSortType: "number" } };
  const makeTable = () => {
    const body = { rows: ["9","713",""].map(n => ({cells:[{dataset:{sortValue:n},textContent:n + " Event identities"}]})),
      appendChild(row) { this.rows.splice(this.rows.indexOf(row),1); this.rows.push(row); } };
    return { tBodies:[body], dataset:{healthSortKey:"findings"}, querySelectorAll:()=>[header],
      tHead:{rows:[{cells:[{querySelector:()=>button}]}]} };
  };
  const first = makeTable();
  sortHealthTable(first,button,"desc");
  assert.deepEqual(first.tBodies[0].rows.map(r=>r.cells[0].dataset.sortValue),["713","9",""]);
  assert.equal(header["aria-sort"],"descending");
  const state = captureHealthSorts({querySelectorAll:()=>[first]});
  const replacement = makeTable();
  restoreHealthSorts({querySelectorAll:()=>[replacement]},state);
  assert.deepEqual(replacement.tBodies[0].rows.map(r=>r.cells[0].dataset.sortValue),["713","9",""]);
});
