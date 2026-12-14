const pending=new Map();let serial=0;
function rpc(op,args){return new Promise((resolve,reject)=>{const id=++serial;const timeout=setTimeout(()=>{pending.delete(id);reject(Error('Guided Review extension unavailable; install/configure the trusted application origin.'));},5000);pending.set(id,{resolve,reject,timeout});window.postMessage({channel:'footlight-guided-request',id,op,args},location.origin);});}
window.addEventListener('message',event=>{if(event.source!==window||event.origin!==location.origin||event.data?.channel!=='footlight-guided-result')return;const p=pending.get(event.data.id);if(!p)return;pending.delete(event.data.id);clearTimeout(p.timeout);event.data.error?p.reject(Error(event.data.error)):p.resolve(event.data.result);});
window.footlightGuidedBridge={permissions:{request:args=>rpc('permissions',args)},windows:{create:args=>rpc('create',args)},tabs:{get:tabId=>rpc('get',{tabId}),update:(tabId,args)=>rpc('update',{tabId,...args}),query:async args=>{const tabs=await rpc('query',args);window.__guidedPublisherTab=tabs[0]?.id;return tabs;},onRemoved:{addListener(){}},onUpdated:{addListener(){}}},scripting:{executeScript:args=>rpc('highlight',{tabId:args.target.tabId,spec:args.args[0]})}};

// Detect publisher navigation while the timer is running, without allowing
// publisher messages or content to drive the review window.
let previous=null;
setInterval(async()=>{try{
 const tabId=window.__guidedPublisherTab;
 if(tabId==null)return;
 const tab=await rpc('get',{tabId});
 if(previous&&(tab.url!==previous.url||tab.status==='loading'))window.dispatchEvent(new CustomEvent('guided-publisher-navigation'));
 previous=tab;
}catch{window.dispatchEvent(new CustomEvent('guided-publisher-navigation'));}},500);
