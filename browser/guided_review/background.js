importScripts('highlight.js');
const sessions=new Map();let trusted=[];
const policy=fetch(chrome.runtime.getURL('trusted-origins.json')).then(r=>r.json()).then(v=>trusted=v);
function url(value){const u=new URL(value);if(!['http:','https:'].includes(u.protocol)||u.username||u.password||u.port)throw Error('Unsupported publisher URL');if(trusted.includes(u.origin))throw Error('Application origin cannot be a publisher');return u;}
chrome.runtime.onMessage.addListener((message,sender,reply)=>{
 (async()=>{await policy;
  if(message.op==='pending'&&sender.url===chrome.runtime.getURL('permissions.html'))return [...new Set([...sessions.values()].flatMap(s=>s.pending||[]))];
  if(!sender.tab||!trusted.includes(new URL(sender.url).origin))throw Error('Untrusted application');
  let s=sessions.get(sender.tab.id);if(!s){s={tabId:null,pending:[]};sessions.set(sender.tab.id,s);}
  const a=message.args||{};
  const own=()=>{if(a.tabId!==s.tabId||s.tabId===null)throw Error('Publisher tab does not belong to this review');};
  switch(message.op){
   case 'permissions':{
    const origins=[...new Set(a.origins.map(v=>url(v.replace(/\*$/,'')).origin+'/*'))];s.pending=origins;
    if(!await chrome.permissions.contains({origins}))throw Error('Click the extension icon to authorize the listed publisher origins, then Open live publisher again');return true;}
   case 'create':{const u=url(a.url);if(!await chrome.permissions.contains({origins:[u.origin+'/*']}))throw Error('Publisher permission required');
    if(s.tabId!==null){try{await chrome.tabs.get(s.tabId);await chrome.tabs.update(s.tabId,{url:u.href});return {id:s.windowId};}catch{s.tabId=null;}}
    const w=await chrome.windows.create({url:u.href,type:'popup',width:1100,height:900,focused:false});s.tabId=w.tabs[0].id;s.windowId=w.id;return {id:w.id};}
   case 'query': if(a.windowId!==s.windowId)throw Error('Wrong publisher window');return [{id:s.tabId}];
   case 'get': own();{const t=await chrome.tabs.get(s.tabId);return {id:t.id,url:t.url,status:t.status};}
   case 'update': own();{const u=url(a.url);if(!await chrome.permissions.contains({origins:[u.origin+'/*']}))throw Error('Publisher permission required');await chrome.tabs.update(s.tabId,{url:u.href});return true;}
   case 'highlight': own();{const t=await chrome.tabs.get(s.tabId);if(!a.spec.clear){url(a.spec.url);if(new URL(t.url).origin!==new URL(a.spec.url).origin)throw Error('Unexpected publisher origin');}
    return chrome.scripting.executeScript({target:{tabId:s.tabId},func:highlight,args:[a.spec]});}
   default:throw Error('Unsupported operation');
  }
 })().then(result=>reply({result}),error=>reply({error:error.message}));return true;
});
