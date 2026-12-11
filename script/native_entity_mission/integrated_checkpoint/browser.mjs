import {spawn} from 'node:child_process';
import {mkdtemp,readFile,writeFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import path from 'node:path';
import {pathToFileURL} from 'node:url';
import Chromium from '/workspace/scratch/bdfe72e18079/runtime/lifecycle-browser/node_modules/@sparticuz/chromium/build/index.js';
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
  const origin=['creation','reviewed','bulk','reports','debugger'].includes(process.env.MISSION_BROWSER_MODE)?'http://127.0.0.1:3195':process.env.MISSION_BROWSER_MODE==='google'?'http://127.0.0.1:3194':'http://127.0.0.1:3192';
  const evaluate=async(expression)=>{const x=await call('Runtime.evaluate',{expression,returnByValue:true,awaitPromise:true});if(x.exceptionDetails)throw Error('Browser evaluation failed');return x.result.value;};
  const wait=async(selector)=>{for(let i=0;i<600;i++){if(await evaluate('!!document.querySelector('+JSON.stringify(selector)+')'))return;await delay(100);}console.error(await evaluate(`JSON.stringify({title:document.title,path:location.pathname,text:document.body?.innerText.slice(0,350)})`));throw Error('Missing UI '+selector);};
  await call('Network.setBlockedURLs',{urls:['https://*','http://localhost:*/*','http://127.0.0.1:3009/*']});
  for(let i=0;i<30;i++){try{await fetch(origin+'/reports',{signal:AbortSignal.timeout(500)});break;}catch{}await delay(100);}
  if(process.env.MISSION_BROWSER_MODE==='reports') {
    const expected=JSON.parse(await readFile(process.env.MISSION_REPORT_EXPECTED,'utf8'));
    await call('Page.navigate',{url:origin+'/reports'});await wait('form[action="/reports"]');
    await evaluate(`document.querySelector('form[action="/reports"]').requestSubmit()`);await wait('h2');
    for(let i=0;i<400;i++){if(await evaluate(`!!document.body?.innerText.includes('Maintenance/enrichment')&&location.pathname.startsWith('/reports/')`))break;await delay(100);}
    const data=await evaluate(`({path:location.pathname,text:document.body.innerText})`);
    if(!data.text.includes(expected.incomplete_with_current_references+' incomplete Places affect '+expected.affected_current_events+' distinct current Events'))throw Error('Saved current-reference impact absent');
    if(!data.text.includes(expected.incomplete_without_known_current_references+' incomplete Places have no known current references'))throw Error('Optional backlog absent');
    if(!data.text.includes('Initial outstanding:')||!data.text.includes('Notification eligibility:')||!data.text.includes('No email sent.'))throw Error('Saved maintenance state or delivery separation absent');
    await call('Page.reload');await wait('h2');
    if(!await evaluate(`document.body.innerText.includes('Initial outstanding:')`))throw Error('Reload lost saved metrics');
    console.log(JSON.stringify({status:'PASS_BROWSER_REPORT_METRICS',source:process.env.MISSION_SOURCE,path:data.path,expected,persisted:true,real_email:false}));
  } else if(process.env.MISSION_BROWSER_MODE==='bulk') {
    const fixture=JSON.parse(await readFile(process.env.MISSION_FIXTURE_INFO,'utf8'));
    const rows=fixture.rows;
    await call('Page.navigate',{url:origin+'/websites/114/entity_linking?location_name='+encodeURIComponent('Mission bulk independent venue')});await wait('input[name="statement_ids[]"]');
    const offered=await evaluate(`Array.from(document.querySelectorAll('[name="statement_ids[]"]')).map(x=>Number(x.value))`);
    const expected=['first','second','broken','deferred'].map(k=>rows[k].statement_id).sort((a,b)=>a-b);
    if(JSON.stringify(offered.sort((a,b)=>a-b))!==JSON.stringify(expected))throw Error('Wrong group choices or manual row exposed');
    await evaluate(`(()=>{const f=document.querySelector('input[name="request_key"]').form;f.querySelectorAll('[name="statement_ids[]"]').forEach(x=>x.checked=true);sessionStorage.setItem('missionBulkBody',new URLSearchParams(new FormData(f)).toString());f.requestSubmit();})()`);
    await wait('[aria-label="Location refresh outcomes"]');
    const outcomes=await evaluate(`document.querySelector('[aria-label="Location refresh outcomes"]').innerText`);
    if((outcomes.match(/Refreshed/g)||[]).length!==2||!outcomes.includes('Failed')||!outcomes.includes('Deferred'))throw Error('Partial outcomes did not remain independent');
    const retry=await evaluate(`fetch('/websites/114/entity_linking/locations/refresh',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:sessionStorage.getItem('missionBulkBody')}).then(async r=>({status:r.status,text:await r.text()}))`);
    if(retry.status!==200||(retry.text.match(/ · Refreshed/g)||[]).length!==2)throw Error('Idempotent retry did not preserve completed outcomes');
    await call('Page.navigate',{url:origin+'/websites/114/entity_linking?location_name='+encodeURIComponent('Mission ambiguous alias')});await wait('input[name="statement_ids[]"]');
    const amb=await evaluate(`Array.from(document.querySelectorAll('[name="statement_ids[]"]')).map(x=>Number(x.value))`);
    if(JSON.stringify(amb)!==JSON.stringify([rows.ambiguous.statement_id]))throw Error('Ambiguous group leaked unrelated choices');
    await evaluate(`(()=>{const f=document.querySelector('input[name="request_key"]').form;f.querySelector('[name="statement_ids[]"]').checked=true;sessionStorage.setItem('missionAmbiguousBody',new URLSearchParams(new FormData(f)).toString());f.requestSubmit();})()`);await wait('[aria-label="Location refresh outcomes"]');
    if(!await evaluate(`document.querySelector('[aria-label="Location refresh outcomes"]').innerText.includes('Held ambiguous or unknown')`))throw Error('Ambiguous alias was not held');
    const protectedResult=await evaluate(`(()=>{const p=new URLSearchParams(sessionStorage.getItem('missionAmbiguousBody'));p.delete('statement_ids[]');p.append('statement_ids[]',${rows.reviewed.statement_id});p.set('request_key',crypto.randomUUID());return fetch('/websites/114/entity_linking/locations/refresh',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:p.toString()}).then(async r=>({status:r.status,text:await r.text()}))})()`);
    if(protectedResult.status!==200||!protectedResult.text.includes(' · Protected'))throw Error('Reviewed Statement was not protected');
    const bounded=await evaluate(`(()=>{const p=new URLSearchParams(sessionStorage.getItem('missionAmbiguousBody'));p.delete('statement_ids[]');for(let i=1;i<=51;i++)p.append('statement_ids[]',i);p.set('request_key',crypto.randomUUID());return fetch('/websites/114/entity_linking/locations/refresh',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:p.toString()}).then(r=>r.status)})()`);
    if(bounded!==422)throw Error('51-row boundary was not rejected');
    console.log(JSON.stringify({status:'PASS_BROWSER_BULK_LOCATION',source:process.env.MISSION_SOURCE,explicit_group_choices:offered,partial_outcomes:outcomes,idempotent_retry:true,ambiguous_hold:true,reviewed_protected:true,max_50_enforced:true,deferred_transport:'isolated fixture; no publisher/network request'}));
  } else if(process.env.MISSION_BROWSER_MODE==='debugger') {
    const data=JSON.parse(await readFile(process.env.MISSION_FIXTURE_INFO,'utf8')).chosen;
    if(!data||data.source_id!==1841||data.webpage_id!==15056)throw Error('Real Cogeco fixture not verified');
    const testPath='/sources/'+data.source_id+'/cached_test?webpage_id='+data.webpage_id;
    await call('Page.navigate',{url:origin+testPath});await wait('#draft_algorithm');
    const saved=await evaluate('document.querySelector("#draft_algorithm").value');
    if(saved!==data.algorithm.replaceAll(String.fromCharCode(13,10),String.fromCharCode(10)))throw Error('Saved DSL changed beyond textarea newline normalization');
    await evaluate(`(()=>{const b=document.querySelector('button[name="document_mode"][value="cached"]');b.form.requestSubmit(b);})()`);await wait('#cached-test-final-result');
    const savedText=await evaluate('document.body.innerText');
    if(!savedText.includes('Accumulator entries: 0 → 12')||!savedText.includes('Accumulator entries: 12 → 11')||!(savedText.includes('saved DSL')||savedText.includes('same saved instructions (formatting differs)')))throw Error('Saved extraction counts or revision label wrong');
    const fingerprint=await evaluate('document.querySelector("[name=document_fingerprint]").value');
    if(fingerprint!==data.fingerprint)throw Error('Browser selected a different historical document');
    const formatting='\n  '+saved.trim()+'\n';
    await evaluate(`(()=>{document.querySelector('#draft_algorithm').value=${JSON.stringify(formatting)};const b=document.querySelector('button[name="document_mode"][value="repeat"]');document.body.dataset.pending='1';b.form.requestSubmit(b);})()`);
    for(let i=0;i<300;i++){if(await evaluate(`!!document.body&&document.body.dataset.pending!=='1'&&!!document.querySelector('#cached-test-final-result')`))break;await delay(100);}
    if(!await evaluate(`document.body.innerText.includes('same saved instructions (formatting differs)')`))throw Error('Formatting-only draft mislabeled');
    await evaluate(`(()=>{document.querySelector('#draft_algorithm').value=${JSON.stringify(data.draft_algorithm)};const b=document.querySelector('button[name="document_mode"][value="repeat"]');document.body.dataset.pending='1';b.form.requestSubmit(b);})()`);
    for(let i=0;i<300;i++){if(await evaluate(`!!document.body&&document.body.dataset.pending!=='1'&&!!document.querySelector('#cached-test-final-result')`))break;await delay(100);}
    const draftText=await evaluate('document.body.innerText');
    if(!draftText.includes('unsaved draft DSL')||!draftText.includes('Accumulator entries: 11 → 12')||!draftText.includes('Accumulator entries: 12 → 11'))throw Error('Draft accumulator or revision labels wrong');
    const sameDocument=await evaluate('document.querySelector("[name=document_fingerprint]").value')===fingerprint;
    if(!sameDocument)throw Error('Draft rerun changed its input');
    await call('Page.navigate',{url:origin+'/sources/'+data.source_id+'/edit?webpage_id='+data.webpage_id});await wait('[data-dsl-mode="blocks"]');
    const propertyBefore=await evaluate('document.querySelector("#source_property_id").value');
    await evaluate(`document.querySelector('[data-dsl-mode="blocks"]').click()`);await wait('[data-block-list] textarea');
    const rawBefore=await evaluate('document.querySelector("#source_algorithm_value").value');
    await evaluate(`(()=>{const t=document.querySelector('[data-block-list] textarea');t.value=t.value+String.fromCharCode(10)+' ';t.dispatchEvent(new Event('input',{bubbles:true}));document.querySelector('[data-dsl-mode="raw"]').click();})()`);
    const synchronized=await evaluate('document.querySelector("#source_algorithm_value").value')!==rawBefore;
    if(!synchronized||await evaluate('document.querySelector("#source_property_id").value')!==propertyBefore)throw Error('Blocks/raw synchronization altered identity config or lost draft');
    console.log(JSON.stringify({status:'PASS_BROWSER_SOURCE_DEBUGGER',source:process.env.MISSION_SOURCE,source_id:data.source_id,webpage_id:data.webpage_id,saved_accumulator:[0,12,11],draft_accumulator:[11,12,11],same_document:sameDocument,formatting_only_label:true,modified_label:true,blocks_raw_sync:true,property_id_preserved:true,source_save:false,statement_refresh:false,live_fetch:false}));
  } else if(process.env.MISSION_BROWSER_MODE==='reviewed') {
    const fixture=JSON.parse(await readFile(process.env.MISSION_FIXTURE_INFO,'utf8'));
    if(fixture.website_id!==114||!Number.isSafeInteger(fixture.statement_id)||!Number.isSafeInteger(fixture.place_page_id))throw Error('Invalid isolated fixture');
    for(let i=0;i<100;i++){try{if((await fetch(origin+'/up')).ok)break;}catch{}await delay(100);}
    const decision='/websites/114/entity_linking/statements/'+fixture.statement_id;
    for(const id of fixture.recovery_undo_ids||[]) {
      await call('Page.navigate',{url:origin+decision+'?operation_id='+id});await wait('input[name="undo_operation_id"][value="'+id+'"]');
      await evaluate(`(()=>{const f=document.querySelector('input[value="Undo this decision"]').form;const review=f.querySelector('[name=edit_reviewed]');if(review)review.checked=true;document.body.dataset.recoveryPending='1';f.requestSubmit();})()`);
      for(let i=0;i<200;i++){if(await evaluate(`!!document.body&&document.body.dataset.recoveryPending!=='1'`))break;await delay(100);}
    }
    await call('Page.navigate',{url:origin+decision});await wait('a[href*="entity_linking/search"]');
    await evaluate(`document.querySelector('a[href*="entity_linking/search"]').click()`);await wait('#query');
    await evaluate(`document.querySelector('#query').value=${JSON.stringify(fixture.place_name)};document.querySelector('#provider').value='Footlight';document.querySelector('form[action*="entity_linking/search"]').requestSubmit()`);
    await wait('input[value="Link reviewed candidate"]');
    await evaluate(`(()=>{const f=document.querySelector('input[value="Link reviewed candidate"]').form;const review=f.querySelector('[name=edit_reviewed]');if(review)review.checked=true;f.requestSubmit();})()`);await wait('input[value="Undo this decision"]');
    const addedPath=await evaluate('location.pathname+location.search');
    await evaluate(`(()=>{const f=document.querySelector('input[value="Unlink this entity"]').form;f.querySelector('[name=edit_reviewed]').checked=true;f.requestSubmit();})()`);
    for(let i=0;i<200;i++){if(await evaluate(`!!document.body?.innerText.includes('No effective entity links.')`))break;await delay(100);}
    if(!await evaluate(`!!document.body?.innerText.includes('No effective entity links.')`))throw Error('Unlink did not remove effective link');
    await evaluate(`(()=>{const f=document.querySelector('input[value="Undo this decision"]').form;f.querySelector('[name=edit_reviewed]').checked=true;f.requestSubmit();})()`);await wait('input[value="Unlink this entity"]');
    await call('Page.navigate',{url:origin+addedPath});
    const addedID=new URL(origin+addedPath).searchParams.get('operation_id');await wait('input[name="undo_operation_id"][value="'+addedID+'"]');
    await evaluate(`(()=>{const f=document.querySelector('input[value="Undo this decision"]').form;f.querySelector('[name=edit_reviewed]').checked=true;f.requestSubmit();})()`);
    for(let i=0;i<200;i++){if(await evaluate(`!!document.body?.innerText.includes('No effective entity links.')`))break;await delay(100);}
    const undone=await evaluate(`!!document.body?.innerText.includes('No effective entity links.')`);if(!undone)throw Error('Undo did not restore original links');
    await call('Page.navigate',{url:origin+'/websites/114/entity_linking/places/'+fixture.place_page_id+'/edit'});await wait('[name=metadata_source]');
    const proposed={'Street Address':'1 Independent Fixture Street','Address Locality':'Montréal','Address Region':'QC','Address Country':'CA','Latitude':'45.5','Longitude':'-73.5'};
    await evaluate(`(()=>{const values=${JSON.stringify(proposed)};for(const [key,value]of Object.entries(values))document.getElementsByName('fields['+key+']')[0].value=value;document.querySelector('[name=metadata_source]').value='https://publisher.example/mission-venue';document.querySelector('[name=independent_verified]').checked=true;document.querySelector('[name=metadata_version]').form.requestSubmit();})()`);
    for(let i=0;i<200;i++){if(await evaluate(`!!document.body?.innerText.includes('Place enriched.')`))break;await delay(100);}
    const enriched=await evaluate(`!!document.body?.innerText.includes('Place enriched.')&&document.body.innerText.includes(${JSON.stringify(fixture.place_uri)})`);
    if(!enriched)throw Error('Missing-metadata enrichment did not preserve identity');
    console.log(JSON.stringify({status:'PASS_BROWSER_REVIEWED_WORKFLOWS',source:process.env.MISSION_SOURCE||'unrecorded',link_unlink_and_undo:undone,enrichment:enriched,scope:'Actual Puma; controlled synthetic Event/Place in recovered operations QA clone; no live publisher/provider or publication'}));
  } else if(process.env.MISSION_BROWSER_MODE==='creation') {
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
