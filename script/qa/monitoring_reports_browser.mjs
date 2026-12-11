import {spawn} from 'node:child_process';
import {mkdtemp,readFile,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import Chromium from '../../../runtime/lifecycle-browser/node_modules/@sparticuz/chromium/build/index.js';
const profile=await mkdtemp(path.join(tmpdir(),'lifecycle-chrome-'));
const browser=spawn(await Chromium.executablePath(),[...Chromium.args,'--headless','--no-sandbox','--disable-gpu','--disable-dev-shm-usage',
  '--disable-background-networking','--disable-component-update','--disable-sync','--disable-extensions','--no-first-run',
  '--no-default-browser-check','--remote-debugging-address=127.0.0.1','--remote-debugging-port=0','--user-data-dir='+profile,'about:blank'],
  {stdio:['ignore','ignore','ignore']});
let socket, serial=0;const pending=new Map();
const call=(method,params={})=>new Promise((resolve,reject)=>{const id=++serial;pending.set(id,{resolve,reject});socket.send(JSON.stringify({id,method,params}));});
const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
const timeout=setTimeout(()=>{browser.kill('SIGTERM');process.exitCode=1;},30000);
try {
  let port;
  for(let i=0;i<100;i++){try{port=(await readFile(path.join(profile,'DevToolsActivePort'),'utf8')).split('\n')[0];break;}catch{await delay(100);}}
  if(!port)throw Error('Headless Chromium did not start');
  const pages=await (await fetch('http://127.0.0.1:'+port+'/json/list')).json();
  socket=new WebSocket(pages.find(p=>p.type==='page').webSocketDebuggerUrl);
  await new Promise((resolve,reject)=>{socket.onopen=resolve;socket.onerror=reject;});
  socket.onmessage=event=>{const message=JSON.parse(event.data);if(!message.id)return;const item=pending.get(message.id);pending.delete(message.id);message.error?item.reject(Error(JSON.stringify(message.error))):item.resolve(message.result);};
  await call('Page.enable');await call('Network.enable');
  await call('Network.setBlockedURLs',{urls:['http://*','https://*']});
  const origin='http://127.0.0.1:3193';
  const evaluate=async(expression)=>{const x=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(x.exceptionDetails)throw Error('Browser evaluation failed');return x.result.value;};
  const wait=async(selector)=>{for(let i=0;i<100;i++){if(await evaluate('!!document.querySelector('+JSON.stringify(selector)+')'))return;await delay(100);}console.error(await evaluate(`JSON.stringify({title:document.title,text:document.body?.innerText.slice(0,350),path:location.pathname})`));throw Error('Missing report UI '+selector);};
  await call('Network.setBlockedURLs',{urls:['https://*','http://localhost:*/*','http://127.0.0.1:3009/*']});
  await call('Page.navigate',{url:origin+'/reports'});await wait('form[action="/reports"]');
  const before=await evaluate(`({heading:document.querySelector('h1').textContent,reports:document.querySelectorAll('a[href^="/reports/"]').length})`);
  await evaluate(`document.querySelector('form[action="/reports"]').requestSubmit()`);await wait('h2');
  const result=await evaluate(`({path:location.pathname,heading:document.querySelector('h1').textContent,operations:document.body.innerText.includes('Operational monitoring'),maintenance:document.body.innerText.includes('Maintenance/enrichment'),noMail:document.body.innerText.includes('No email sent.')})`);
  if(!result.operations||!result.maintenance||!result.noMail)throw Error('Report content or manual capture contract failed');
  await call('Page.reload');await wait('h2');
  const persisted=await evaluate(`location.pathname===${JSON.stringify(result.path)}&&document.body.innerText.includes('Operational monitoring')`);if(!persisted)throw Error('Report did not persist');
  console.log(JSON.stringify({status:'PASS_BROWSER_REPORT_CAPTURE',before,result,persisted,scope:'Actual Puma, synthetic disposable runtime QA database. No email or Redis.'}));
} finally { clearTimeout(timeout);socket?.close();browser.kill('SIGTERM');await delay(250);await rm(profile,{recursive:true,force:true});}
