import test from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import {readFileSync} from 'node:fs';
function harness({allowed=false}={}){
 const store={},tabs=new Map();let created=0;
 function worker(){
  let handler;
  const context={URL,Map,Set,Error,importScripts(){},highlight(){},fetch:async()=>({json:async()=>['http://localhost:3000']}),chrome:{
   storage:{session:{get:async k=>k===null?{...store}:{[k]:store[k]?JSON.parse(JSON.stringify(store[k])):undefined},set:async data=>{Object.assign(store,JSON.parse(JSON.stringify(data)));},remove:async k=>{delete store[k];}}},
   runtime:{getURL:p=>'chrome-extension://fixed/'+p,onMessage:{addListener:f=>handler=f}},
   permissions:{contains:async()=>allowed},
   windows:{create:async({url})=>{created++;const id=10+created,windowId=5+created;tabs.set(id,{id,windowId,url,status:'complete'});return {id:windowId,tabs:[{id}]};}},
   tabs:{onRemoved:{addListener(){}},get:async id=>{if(!tabs.has(id))throw Error('No tab');return tabs.get(id);},update:async(id,{url})=>{if(!tabs.has(id))throw Error('No tab');tabs.get(id).url=url;}},
   scripting:{executeScript:async()=>[{result:{}}]}
  }};
  vm.runInNewContext(readFileSync(new URL('../../browser/guided_review/background.js',import.meta.url),'utf8'),context);
  return (message,sender={tab:{id:1},url:'http://localhost:3000/websites/1/guided_review'})=>new Promise(resolve=>handler(message,sender,resolve));
 }
 return {worker,tabs,created:()=>created,setAllowed:v=>allowed=v};
}
test('bridge rejects publisher and unconfigured application senders',async()=>{
 const send=harness().worker();for(const origin of ['https://publisher.example','http://localhost:3001'])assert.match((await send({op:'pending'},{tab:{id:1},url:origin})).error,/Untrusted/);
});
test('publisher permission request is explicit and survives worker restart',async()=>{
 const h=harness();const reply=await h.worker()({op:'permissions',args:{origins:['https://publisher.example/*']}});assert.match(reply.error,/authorize/);
 const pending=await h.worker()({op:'pending'},{url:'chrome-extension://fixed/permissions.html'});
 assert.equal(pending.result[0],'https://publisher.example/*');
});
test('credentials and application URLs cannot become publisher origins',async()=>{
 for(const origin of ['https://user:secret@publisher.example/*','http://localhost:3000/*'])assert.ok((await harness().worker()({op:'permissions',args:{origins:[origin]}})).error);
});
test('arbitrary scripts and foreign tab access are rejected',async()=>{
 const send=harness().worker();assert.match((await send({op:'executeScript'})).error,/Unsupported/);assert.match((await send({op:'highlight',args:{tabId:99,spec:{}}})).error,/does not belong/);
});
test('publisher window survives worker restart and navigates to next Event',async()=>{
 const h=harness({allowed:true});let send=h.worker();
 const first=(await send({op:'create',args:{url:'https://publisher.example/first'}})).result;
 const id=(await send({op:'query',args:{windowId:first.id}})).result[0].id;
 send=h.worker();assert.equal((await send({op:'get',args:{tabId:id}})).result.url,'https://publisher.example/first');
 assert.equal((await send({op:'create',args:{url:'https://publisher.example/second'}})).result.id,first.id);
 assert.equal(h.created(),1);assert.equal(h.tabs.get(id).url,'https://publisher.example/second');
 assert.match((await send({op:'get',args:{tabId:id}},{tab:{id:2},url:'http://localhost:3000/websites/2/guided_review'})).error,/does not belong/);
 h.tabs.delete(id);
 assert.notEqual((await send({op:'create',args:{url:'https://publisher.example/third'}})).result.id,first.id);
 assert.equal(h.created(),2);
 h.setAllowed(false);
 assert.match((await send({op:'create',args:{url:'https://publisher.example/fourth'}})).error,/permission required/);
 assert.equal(h.created(),2);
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
