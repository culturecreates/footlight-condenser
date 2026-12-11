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
const timeout=setTimeout(()=>{browser.kill('SIGTERM');process.exitCode=1;},90000);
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
  const origin=process.env.MISSION_BROWSER_MODE==='creation'?'http://127.0.0.1:3195':process.env.MISSION_BROWSER_MODE==='google'?'http://127.0.0.1:3194':'http://127.0.0.1:3192';
  const evaluate=async(expression)=>{const x=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(x.exceptionDetails)throw Error('Browser evaluation failed');return x.result.value;};
  const wait=async(selector)=>{for(let i=0;i<600;i++){if(await evaluate('!!document.querySelector('+JSON.stringify(selector)+')'))return;await delay(100);}console.error(await evaluate(`JSON.stringify({title:document.title,path:location.pathname,text:document.body?.innerText.slice(0,350)})`));throw Error('Missing UI '+selector);};
  await call('Network.setBlockedURLs',{urls:['https://*','http://localhost:*/*','http://127.0.0.1:3009/*']});
  if(process.env.MISSION_BROWSER_MODE==='creation') {
    const createPath='/websites/114/entity_linking/places';
    await call('Page.navigate',{url:origin+createPath+'/new?query=Mission%20Independent%20Synthetic%20Venue'});await wait('input[name="search_proof"]');
    await evaluate(`(()=>{document.querySelector('[name=metadata_source]').value='https://publisher.example/independent-venue';document.querySelector('[name=google_place_id]').value='mission-synthetic-browser-place';for(const name of ['reviewed_existing','independent_verified','allow_incomplete'])document.querySelector('[name='+name+']').checked=true;const form=document.querySelector('[name=search_proof]').form;window.missionCreationPayload=new URLSearchParams(new FormData(form)).toString();sessionStorage.setItem('missionCreationPayload',window.missionCreationPayload);document.body.dataset.creationPending='1';form.requestSubmit();})()`);
    for(let i=0;i<300;i++){if(await evaluate(`!location.pathname.includes('entity_linking')&&document.body?.dataset.creationPending!=='1'`))break;await delay(100);}
    const created=await evaluate(`({url:location.pathname+location.search,displayed:document.body.innerText.includes('Mission Independent Synthetic Venue'),failure:document.body.innerText.includes('Place was not created')})`);
    if(!created.displayed||created.failure||created.url.includes('entity_linking'))throw Error('Browser Place creation failed');
    const repeated=await evaluate(`(async()=>{const response=await fetch(${JSON.stringify(createPath)},{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded','X-CSRF-Token':document.querySelector('meta[name="csrf-token"]').content},body:sessionStorage.getItem('missionCreationPayload')});return {status:response.status,url:new URL(response.url).pathname+new URL(response.url).search};})()`);
    if(repeated.status!==200||repeated.url!==created.url)throw Error('Place creation retry did not reuse identity');
    await evaluate(`sessionStorage.removeItem('missionCreationPayload')`);
    console.log(JSON.stringify({status:'PASS_BROWSER_PLACE_CREATION',source:process.env.MISSION_SOURCE||'unrecorded',created,repeated,scope:'Actual Puma, explicit operator form and disposable recovered-data operations QA clone; no live network or Event linking'}));
  } else if(process.env.MISSION_BROWSER_MODE==='google') {
    await call('Page.navigate',{url:origin+'/websites/114/entity_linking/google'});await wait('input[name="google_query"]');
    await evaluate(`document.querySelector('input[name="google_query"]').value='Synthetic venue';document.querySelector('form').requestSubmit()`);
    await wait('input[name="place_id"]');
    const suggestions=await evaluate(`({count:document.querySelectorAll('input[name="place_id"]').length,attribution:document.querySelector('[translate=no]').textContent})`);
    await evaluate(`document.querySelector('input[name="place_id"]').form.requestSubmit()`);await wait('.google-place-inspection h2');
    const details=await evaluate(`({heading:document.querySelector('h2').textContent,incomplete:document.body.innerText.includes('Provider details are incomplete'),boundary:document.body.innerText.includes('Only the Google Place ID may be retained')})`);
    const repeated=await evaluate(`(async()=>{const token=document.querySelector('meta[name="csrf-token"]').content;const response=await fetch(location.pathname,{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded','X-CSRF-Token':token},body:new URLSearchParams({google_query:'Synthetic venue',place_id:'synthetic-venue'})});return response.status;})()`);
    if(suggestions.count!==1||suggestions.attribution!=='Google Maps'||!details.incomplete||!details.boundary||repeated!==409)throw Error('Google transient workflow contract failed');
    console.log(JSON.stringify({status:'PASS_BROWSER_GOOGLE_FIXTURE',source:process.env.MISSION_SOURCE||'unrecorded',suggestions,details,repeated_status:repeated,scope:'Actual Puma and read-only recovered database; synthetic provider transport, no paid/live request'}));
  } else if(process.env.MISSION_BROWSER_MODE==='quality') {
    await call('Page.navigate',{url:origin+'/websites/114/entity_linking/places'});await wait('table[data-table-density-key="place-quality"]');
    const quality=await evaluate(`({heading:document.querySelector('h1').textContent,rows:document.querySelectorAll('tbody tr').length,maintenance:document.body.innerText.includes('separate from operational incidents'),scope:document.body.innerText.includes('QA copies excluded'),density:!!document.querySelector('[data-table-density-key="place-quality"]')})`);
    if(quality.heading!=='Portfolio Place quality'||!quality.rows||!quality.maintenance||!quality.scope||!quality.density)throw Error('Place quality census UI failed');
    console.log(JSON.stringify({status:'PASS_BROWSER_PLACE_QUALITY',source:process.env.MISSION_SOURCE||'unrecorded',quality,scope:'Actual Puma and migrated read-only recovered database; no external provider'}));
  } else {
  await call('Page.navigate',{url:origin+'/websites/114/entity_linking'});await wait('#entity-backlog');
  const initial=await evaluate(`({locations:document.querySelector('h2')?.textContent,enrichment:[...document.querySelectorAll('[data-entity-enrichment]')].map(e=>({name:e.dataset.entityEnrichment,open:e.open})),links:document.querySelectorAll('a[href*="entity_linking/search"]').length})`);
  if(initial.locations!=='Locations'||initial.enrichment.some(e=>e.open))throw Error('Priority/disclosure contract failed');
  if(initial.links){await evaluate(`document.querySelector('a[href*="entity_linking/search"]').click()`);await wait('#query');}
  else {await call('Page.navigate',{url:origin+'/websites/114/entity_linking/search?property=Location&query=Place'});await wait('#query');}
  const form=await evaluate(`({editable:!document.querySelector('#query').readOnly,providers:[...document.querySelector('#provider').options].map(o=>o.value),city:document.querySelector('#city')?.value,province:document.querySelector('#province')?.value})`);
  if(!form.editable||form.providers.join(',')!=='Footlight,Artsdata,Wikidata'||form.city!=='Montréal'||form.province!=='QC')throw Error('Search form contract failed');
  await evaluate(`document.querySelector('#query').value='MissionNoSuchPlace';if(document.querySelector('#city'))document.querySelector('#city').value='';if(document.querySelector('#province'))document.querySelector('#province').value='ON';document.querySelector('#provider').value='Footlight';document.querySelector('form[action*="entity_linking/search"]').requestSubmit()`);
  await wait('#entity-search-results');
  const result=await evaluate(`({empty:document.querySelector('#entity-search-results').textContent.includes('No candidates returned'),failed:!!document.querySelector('#entity-search-results [role=alert]')})`);
  if(!result.empty||result.failed)throw Error('Successful empty search contract failed');
  await call('Page.navigate',{url:origin+'/websites/114/entity_linking/search?property=Performed%20by&query=MissionSuggestion&entity_class=Person'});await wait('#entity_class');
  await evaluate(`document.querySelector('#entity_class').value='Organization';document.querySelector('form[action*="entity_linking/search"]').requestSubmit()`);await wait('#entity-search-results');
  const switched=await evaluate(`new URL(location.href).searchParams.get('entity_class')==='Organization'`);if(!switched)throw Error('Independent class switching failed');
  console.log(JSON.stringify({status:'PASS_BROWSER_SEARCH_BOUNDARIES',source:'30acf2c1 plus migration harness',initial,form,result,class_switch:switched,scope:'Actual Puma and migrated PdA copy; Footlight search only; remote providers not live-qualified.'}));
  }
} finally { clearTimeout(timeout);socket?.close();browser.kill('SIGTERM');await delay(250);await rm(profile,{recursive:true,force:true});}
