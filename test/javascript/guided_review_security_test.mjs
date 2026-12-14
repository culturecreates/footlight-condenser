import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
function harness(){
 let handler;
 const context={URL,Map,Set,Error,importScripts(){},highlight(){},fetch:async()=>({json:async()=>['http://localhost:3000']}),chrome:{runtime:{getURL:p=>'chrome-extension://fixed/'+p,onMessage:{addListener:f=>handler=f}},permissions:{contains:async()=>false}}};
 vm.runInNewContext(readFileSync(new URL('../../browser/guided_review/background.js',import.meta.url),'utf8'),context);
 return (message,sender={tab:{id:1},url:'http://localhost:3000/websites/1/guided_review'})=>new Promise(resolve=>handler(message,sender,resolve));
}
test('bridge rejects publisher and unconfigured application senders',async()=>{
 const send=harness();for(const origin of ['https://publisher.example','http://localhost:3001'])assert.match((await send({op:'pending'},{tab:{id:1},url:origin})).error,/Untrusted/);
});
test('publisher permission request is explicit and never silently granted',async()=>{
 const reply=await harness()({op:'permissions',args:{origins:['https://publisher.example/*']}});assert.match(reply.error,/authorize/);
});
test('credentials and application URLs cannot become publisher origins',async()=>{
 for(const origin of ['https://user:secret@publisher.example/*','http://localhost:3000/*'])assert.ok((await harness()({op:'permissions',args:{origins:[origin]}})).error);
});
test('arbitrary scripts and foreign tab access are rejected',async()=>{
 const send=harness();assert.match((await send({op:'executeScript'})).error,/Unsupported/);assert.match((await send({op:'highlight',args:{tabId:99,spec:{}}})).error,/does not belong/);
});
test('one publisher window is reused and navigated to the explicitly requested Event',async()=>{
 let handler,created=0,updates=[];
 const context={URL,Map,Set,Error,importScripts(){},highlight(){},fetch:async()=>({json:async()=>['http://localhost:3000']}),chrome:{runtime:{getURL:p=>'chrome-extension://fixed/'+p,onMessage:{addListener:f=>handler=f}},permissions:{contains:async()=>true},windows:{create:async()=>{created++;return {id:5,tabs:[{id:10}]};}},tabs:{get:async()=>({id:10}),update:async(id,args)=>updates.push([id,args.url])}}};
 vm.runInNewContext(readFileSync(new URL('../../browser/guided_review/background.js',import.meta.url),'utf8'),context);
 const send=url=>new Promise(resolve=>handler({op:'create',args:{url}},{tab:{id:1},url:'http://localhost:3000/websites/1/guided_review'},resolve));
 assert.equal((await send('https://publisher.example/first')).result.id,5);
 assert.equal((await send('https://publisher.example/second')).result.id,5);
 assert.equal(created,1);assert.equal(updates[0][1],'https://publisher.example/second');
});

test('content bridge unwraps success and forwards worker errors',async()=>{
 let handler;const posted=[];const win={addEventListener:(name,fn)=>handler=fn,postMessage:(message,origin)=>posted.push({message,origin})};
 const origin='http://localhost:3000';let response={result:{id:5}};
 const context={window:win,location:{origin},chrome:{runtime:{sendMessage:async()=>response}}};
 vm.runInNewContext(readFileSync(new URL('../../browser/guided_review/bridge.js',import.meta.url),'utf8'),context);
 const event={source:win,origin,data:{channel:'footlight-guided-request',id:1,op:'create',args:{}}};
 await handler(event);assert.equal(posted[0].message.result.id,5);
 response={error:'Authorize listed origins'};await handler(event);assert.equal(posted[1].message.error,'Authorize listed origins');
 await handler({...event,origin:'https://publisher.example'});assert.equal(posted.length,2);
});
