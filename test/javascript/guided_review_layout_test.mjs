import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
import {reviewSeconds,alignmentOffset,changePace} from '../../app/javascript/guided_review_layout.mjs';
test('half-second pace changes scale each Property and stay within bounds',()=>{
 assert.equal(changePace(2,1),2.5);assert.equal(changePace(2.5,-1),2);
 assert.equal(changePace(1,-1),1);assert.equal(changePace(6,1),6);
 assert.equal(reviewSeconds(6,3,2.5),5);assert.equal(reviewSeconds(9,3,2),6);
});
test('alignment uses actual value position and never crops from excessive offset',()=>{
 assert.equal(alignmentOffset(420,210,500),210);
 assert.equal(alignmentOffset(100,210,500),0);
 assert.equal(alignmentOffset(900,210,300),300);
 assert.equal(alignmentOffset(NaN,210,300),0);
});
test('visual guidance prefers usable highlights; pointer hit uncertainty alone is not a blocker',()=>{
 const source=readFileSync(new URL('../../browser/guided_review/highlight.js',import.meta.url),'utf8');
 const start=source.indexOf(' function selectEvidence('),end=source.indexOf('\n const evidence=',start);
 assert.ok(start>=0&&end>start);
 const select=vm.runInNewContext(source.slice(start,end)+'\nselectEvidence');
 const uncertain={inView:true,hit:false,modal:false},usable={inView:true,hit:true,modal:false};
 const dialog={inView:true,hit:true,modal:true},offscreen={inView:false,hit:false,modal:false};
 assert.equal(select([uncertain,usable]).chosen,usable);
 assert.equal(select([uncertain,usable]).advisory,false);
 assert.equal(select([uncertain]).stop,null);
 assert.equal(select([uncertain]).advisory,true);
 assert.equal(select([uncertain,{...uncertain}]).stop,null);
 assert.equal(select([uncertain,{...uncertain}]).advisory,true);
 assert.match(select([dialog,uncertain]).stop,/dialog/);
 assert.match(select([offscreen]).stop,/viewport/);
 assert.equal(select([dialog,usable]).stop,null);
});
