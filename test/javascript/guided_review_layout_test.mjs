import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
import {reviewSeconds,alignmentOffset,changePace,retainedSteps,displayDate} from '../../app/javascript/guided_review_layout.mjs';
test('half-second pace changes scale each Property and stay within bounds',()=>{
 assert.equal(changePace(2,1),2.5);assert.equal(changePace(2.5,-1),2);
 assert.equal(changePace(1,-1),.5);assert.equal(changePace(.5,-1),.5);assert.equal(changePace(6,1),6);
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

test('retained evidence is cumulative, excludes active duplicates, and includes final flags',()=>{
 const steps=[{label:'Title'},{label:'Image'},{label:'Dates'}];
 const marks=new Map([[0,'timed'],[1,'manual']]);let complete=false;
 const progress={get:i=>marks.get(i),outcome:()=>complete?'flagged':null};
 assert.deepEqual(retainedSteps(steps,progress,2).map(x=>x.index),[0,1]);
 assert.deepEqual(retainedSteps(steps,progress,0).map(x=>x.index),[1]);
 marks.set(2,'flagged');complete=true;
 assert.deepEqual(retainedSteps(steps,progress,2).map(x=>x.mark),['timed','manual','flagged']);
 complete=false;marks.delete(0);
 assert.deepEqual(retainedSteps(steps,progress,0).map(x=>x.index),[1,2]);
});
test('human-readable dates retain local wall-clock time, timezone, and exact nonstandard values',()=>{
 const value='2027-04-06T19:30:00-04:00';
 assert.match(displayDate(value,'fr'),/6 avril 2027.*19 h 30.*UTC-04:00/);
 assert.match(displayDate(value,'en'),/6 April 2027.*19:30.*UTC-04:00/);
 assert.match(displayDate('2027-04-06T19:30:15.25Z','en'),/19:30:15\.25.*UTC\+00:00/);
 assert.match(displayDate('2027-04-06','en'),/6 April 2027/);
 assert.equal(displayDate('2027-02-30T19:30:00-05:00','fr'),'2027-02-30T19:30:00-05:00');
 assert.equal(displayDate('unknown','fr'),'unknown');
});
