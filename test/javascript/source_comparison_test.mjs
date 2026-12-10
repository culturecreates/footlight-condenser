import assert from "node:assert/strict";
import test from "node:test";
import {comparisonSelection,compareWebpages,comparisonSlots,comparisonRevisionMismatch} from "../../app/javascript/source_comparison.js";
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
