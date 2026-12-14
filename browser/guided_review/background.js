importScripts('highlight.js');
const storage=chrome.storage.session, prefix='guided-review:';let trusted=[];
const key=id=>prefix+id;
const save=(id,s)=>storage.set({[key(id)]:s});
async function ownedTab(s){if(s.tabId===null)return null;try{const t=await chrome.tabs.get(s.tabId);return t.windowId===s.windowId?t:null;}catch{return null;}}
chrome.tabs.onRemoved.addListener(id=>{storage.remove(key(id)).catch(()=>{});});
const policy=fetch(chrome.runtime.getURL('trusted-origins.json')).then(r=>r.json()).then(v=>trusted=v);
function url(value){const u=new URL(value);if(!['http:','https:'].includes(u.protocol)||u.username||u.password||u.port)throw Error('Unsupported publisher URL');if(trusted.includes(u.origin))throw Error('Application origin cannot be a publisher');return u;}
chrome.runtime.onMessage.addListener((message,sender,reply)=>{
 (async()=>{await policy;
  if(message.op==='pending'&&sender.url===chrome.runtime.getURL('permissions.html')){const entries=await storage.get(null);return [...new Set(Object.entries(entries).filter(([k,v])=>k.startsWith(prefix)&&trusted.includes(v.origin)).flatMap(([,v])=>v.pending||[]))];}
  if(!sender.tab||!trusted.includes(new URL(sender.url).origin))throw Error('Untrusted application');
  const id=sender.tab.id,origin=new URL(sender.url).origin;
  let s=(await storage.get(key(id)))[key(id)];if(s?.origin!==origin)s={origin,tabId:null,pending:[]};
  const a=message.args||{};
  const own=async()=>{if(a.tabId!==s.tabId||s.tabId===null)throw Error('Publisher tab does not belong to this review');const t=await ownedTab(s);if(!t)throw Error('Publisher window is closed');return t;};
  switch(message.op){
   case 'permissions':{
    const origins=[...new Set(a.origins.map(v=>url(v.replace(/\*$/,'')).origin+'/*'))];s.pending=origins;await save(id,s);
    if(!await chrome.permissions.contains({origins}))throw Error('Click the extension icon to authorize the listed publisher origins, then Open live publisher again');return true;}
   case 'create':{const u=url(a.url);if(!await chrome.permissions.contains({origins:[u.origin+'/*']}))throw Error('Publisher permission required');
    const tab=await ownedTab(s);if(tab){await chrome.tabs.update(tab.id,{url:u.href});return {id:s.windowId};}
    const w=await chrome.windows.create({url:u.href,type:'popup',width:1100,height:900,focused:false});s.tabId=w.tabs[0].id;s.windowId=w.id;await save(id,s);return {id:w.id};}
   case 'query': if(a.windowId!==s.windowId||!await ownedTab(s))throw Error('Wrong publisher window');return [{id:s.tabId}];
   case 'get': {const t=await own();return {id:t.id,url:t.url,status:t.status};}
   case 'update': await own();{const u=url(a.url);if(!await chrome.permissions.contains({origins:[u.origin+'/*']}))throw Error('Publisher permission required');await chrome.tabs.update(s.tabId,{url:u.href});return true;}
   case 'highlight': {const t=await own();if(!a.spec.clear){url(a.spec.url);if(new URL(t.url).origin!==new URL(a.spec.url).origin)throw Error('Unexpected publisher origin');if(!await chrome.permissions.contains({origins:[new URL(a.spec.url).origin+'/*']}))throw Error('Publisher permission required');}
    return chrome.scripting.executeScript({target:{tabId:s.tabId},func:highlight,args:[a.spec]});}
   default:throw Error('Unsupported operation');
  }
 })().then(result=>reply({result}),error=>reply({error:error.message}));return true;
});
