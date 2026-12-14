import test from 'node:test';
import assert from 'node:assert/strict';
import {publisherState,waitForPublisher} from '../../app/javascript/guided_review_navigation.mjs';
const url='https://publisher.example/event',other='https://publisher.example/listing';
const same=(a,b)=>a===b,delay=async()=>{};
const ready={status:'complete',url},loading={status:'loading',url};
const samples=states=>{let i=0;return async()=>states[Math.min(i++,states.length-1)];};
test('a brief load resets the stability window before evidence starts',async()=>{
 let calls=0;const get=samples([ready,loading,ready,ready,ready]);
 assert.equal((await waitForPublisher(async()=>{calls++;return get();},url,same,delay)).url,url);
 assert.equal(calls,5);
});
test('previous document can settle during explicit navigation',async()=>{
 assert.equal((await waitForPublisher(samples([{status:'complete',url:other},loading,ready,ready,ready]),url,same,delay)).url,url);
});
test('confirmed departure stops ongoing review; unresolved loads are bounded',async()=>{
 await assert.rejects(waitForPublisher(samples([{status:'complete',url:other}]),url,same,delay,{strict:true}),/different page/);
 await assert.rejects(waitForPublisher(samples([loading]),url,same,delay,{attempts:4}),/did not settle/);
 assert.equal(publisherState({status:'loading'},url,same),'settling');
});
