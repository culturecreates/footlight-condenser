import assert from "node:assert/strict";
import test from "node:test";
import {comparisonSelection,compareWebpages,comparisonSlots,comparisonRevisionMismatch,comparisonBlockResults,comparisonStepsForSlot} from "../../app/javascript/source_comparison.js";
test("two to five distinct webpages, one Source",()=>{
 const c=(page,source="12")=>({webpageId:String(page),sourceId:source,editorPath:"/sources/"+source+"/edit"});
 assert.equal(comparisonSelection([c(1)]).valid,false);
 assert.equal(comparisonSelection([c(1),c(2,"13")]).valid,false);
 assert.equal(comparisonSelection([c(1),c(1)]).valid,false);
 assert.deepEqual(comparisonSelection([c(1),c(2)]).pages,["1","2"]);
 assert.equal(comparisonSelection(Array.from({length:6},(_,i)=>c(i))).valid,false);
});
test("one draft, separate pins, independent failures and missing steps",async()=>{
 const snapshots=new Map(),calls=[];
 const results=await compareWebpages({pages:["1","2","3"],draft:"xpath=//h1",mode:"cached",snapshots,execute:async args=>{
   calls.push(args);if(args.page==="2")throw Error("unavailable");
   return {cached_token:"pin-"+args.page,receipt:{webpage_id:Number(args.page),steps:[{source_slot:0},{source_slot:2}]}};
 }});
 assert.deepEqual(calls.map(c=>c.draft),["xpath=//h1","xpath=//h1","xpath=//h1"]);
 assert.equal(results.get("2").error,"Diagnostic request failed");
 assert.equal(snapshots.get("1").cached,"pin-1");
 assert.equal(snapshots.get("3").cached,"pin-3");
 assert.deepEqual(comparisonSlots(results,"xpath=//h1;ruby=$array;;ruby=$array"),[0,1,2,3]);
 const next=await compareWebpages({pages:["1","3"],draft:"xpath=//h2",mode:"repeat_cached",snapshots,execute:async args=>{
   assert.equal(args.tokens.cached,"pin-"+args.page);return {receipt:{webpage_id:Number(args.page),source_updated_at:args.page}};
 }});
 assert.equal(comparisonRevisionMismatch(next),true);
});

test("block columns use webpage identity and original source slot, including library expansions",()=>{
 const a={receipt:{webpage_id:1,source_updated_at:"r1",steps:[{step:1,source_slot:0,output:"A1"},{step:2,source_slot:0,output:"A2"},{step:3,source_slot:2,output:"A3"}]}};
 const b={receipt:{webpage_id:2,source_updated_at:"r1",steps:[{step:1,source_slot:0,output:"B1"}]}};
 const results=new Map([["1",a],["2",b],["3",{error:"Unavailable"}]]);
 const draft="$$LIBRARY$$;;ruby=$array";
 assert.equal(comparisonBlockResults(results,draft,draft),results);
 assert.deepEqual(comparisonStepsForSlot(results.get("1"),0).map(s=>s.output),["A1","A2"]);
 assert.deepEqual(comparisonStepsForSlot(results.get("2"),0).map(s=>s.output),["B1"]);
 assert.deepEqual(comparisonStepsForSlot(results.get("2"),2),[]);
 assert.deepEqual(comparisonStepsForSlot(results.get("3"),0),[]);
 assert.equal(comparisonBlockResults(results,draft,"ruby=$array;$$LIBRARY$$"),null);
 b.receipt.source_updated_at="r2";
 assert.equal(comparisonBlockResults(results,draft,draft),null);
});
