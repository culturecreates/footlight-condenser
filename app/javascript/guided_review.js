import {stepText,inputSpec} from './guided_review_presentation.mjs';
import {createReviewProgress,manualReviewChoice} from './guided_review_progress.mjs';
import {publisherState,waitForPublisher} from './guided_review_navigation.mjs';
import {reviewSeconds,alignmentOffset,changePace,retainedSteps,displayDate} from './guided_review_layout.mjs';
'use strict';
const $=id=>document.getElementById(id);
const chrome=window.footlightGuidedBridge;
let events=[],ei=0,si=0,tabId=null,loaded=null,busy=false,playing=false,auto=true,ready=false,manualAllowed=false,timer=null,remaining=0,diag=null,epoch=0,progress=null,finished=false,polling=false;
const decisions=new Map();
const ev=()=>events[ei], st=()=>ev().steps[si];
let activeInput=null;
let pace=2;
const duration=s=>reviewSeconds(s.seconds,ev().base_seconds||3,pace);
const updateDuration=()=>{$('property').textContent=st().label+(st().manual?' · Manual / protected':'')+' · '+duration(st())+' s';};
const delay=ms=>new Promise(r=>setTimeout(r,ms));
const target=()=>activeInput?.url||st().document_url||ev().url;
function validUrl(value){try{const u=new URL(value);return ['https:','http:'].includes(u.protocol)&&!!u.hostname&&!u.username&&!u.password&&!u.port;}catch{return false;}}
function samePage(a,b){try{const x=new URL(a),y=new URL(b);return validUrl(a)&&validUrl(b)&&x.origin===y.origin&&x.pathname.replace(/\/$/,'')===y.pathname.replace(/\/$/,'')&&x.search===y.search&&x.hash===y.hash;}catch{return false;}}
function say(v){$('state').textContent=v;}
function stopTimer(){playing=false;clearInterval(timer);timer=null;}
function halt(){stopTimer();buttons();}
function outcome(){return !finished&&!busy&&!playing&&progress?.outcome();}
function buttons(){
 const e=events.length>0&&!finished,o=outcome();
 $('open').disabled=!e||busy||playing;
 $('speedDown').disabled=busy||pace<=.5;$('speedUp').disabled=busy||pace>=6;$('speedValue').textContent=pace+' s';
 $('play').disabled=!e||busy||(!ready&&!playing)||!!o;
 $('play').textContent=playing?'Pause':'Play';
 $('retry').disabled=!e||busy||playing||tabId===null;
 $('prev').disabled=!e||busy||si===0;
 $('next').disabled=!e||busy||si===ev().steps.length-1;
 $('backEvent').disabled=!e||busy||ei===0;
 const choice=e?manualReviewChoice(st(),diag):null;
 $('manual').textContent=choice?.label||'Checked manually →';
 $('manual').disabled=!e||busy||playing||ready||!manualAllowed||!choice||!!o;
 $('flag').disabled=!e||busy||playing||!!o;
 $('flagEvent').disabled=!e||busy;
 $('skipEvent').disabled=!e||busy;
 $('nextEvent').disabled=!o;
 $('nextEvent').textContent=(o==='flagged'?'Flag':'Review')+' and '+(ei===events.length-1?'Finish':'Next')+' →';
 $('nextEvent').dataset.outcome=o||'pending';
 $('reviewCount').textContent=[...decisions.values()].filter(v=>v!=='skipped').length+' / '+events.length+' confirmed · '+[...decisions.values()].filter(v=>v==='skipped').length+' skipped';
 $('stepCount').textContent=progress?progress.size+' / '+ev().steps.length+' properties checked or flagged':'';
 for(const [i,b] of [...$('steps').children].entries()){b.disabled=busy||finished;b.dataset.mark=progress?.get(i)||'';}
 renderRetained();
}
const displayValues=stepText;
let retainedEvent=null,retainedKey='';
function renderRetained(){
 const panel=$('retainedEvidence'),list=$('retainedSteps'),block=$('evidenceBlock');
 const event=ev(),complete=!!progress?.outcome();
 const items=event&&progress?retainedSteps(event.steps,progress,si):[];
 block.hidden=complete;panel.hidden=!items.length;
 $('retainedHeading').textContent=complete?'Final comparison — confirm Event':'Presented / checked Properties';
 const key=items.map(({index,mark})=>index+':'+mark).join('|');
 if(retainedEvent!==event||retainedKey!==key){
   retainedEvent=event;retainedKey=key;list.replaceChildren();
   for(const {step,index,mark} of items){
     const button=document.createElement('button');button.type='button';button.className='retained-step';button.dataset.mark=mark;
     const heading=document.createElement('span');heading.className='retained-label';
     heading.textContent=step.label+(step.language&&step.language!==event.language?' · '+step.language:'')+' · '+({timed:step.manual?'Presented · manual / protected':'Presented',manual:'Checked manually',trusted:'Manual value trusted',absence:'Expected absence confirmed',flagged:'Flagged'}[mark]);
     button.append(heading);
     const value=document.createElement('span');value.className='retained-value';value.textContent=displayValues(step,event);
     if(step.label==='Dates')value.title=step.values.join('\n');
     if(step.label==='Image'&&validUrl(step.values[0])){
       const img=document.createElement('img');img.alt='Saved image thumbnail';img.referrerPolicy='no-referrer';img.className='retained-image';
       value.hidden=true;img.onerror=()=>{img.hidden=true;value.hidden=false;align();};img.onload=align;img.src=step.values[0];button.append(img);
     }
     button.append(value);button.onclick=()=>{button.blur();jump(ei,index);};list.append(button);
   }
 }
 for(const b of list.children)b.disabled=busy||finished;
}
function align(){
 const pane=$('evidencePane'), block=$('evidenceBlock');
 block.style.marginTop='0px';
 if(block.hidden||$('alignment').value!=='adaptive'||!diag?.anchor)return;
 const a=diag.anchor;
 // Screen coordinates and browser chrome estimates can differ across DPI/monitors.
 // Keep this advisory alignment bounded; never hide or crop the extracted value.
 const value=st().label==='Image'&&!$('image').hidden?$('image'):$('value');
 const publisherTop=a.screenY+a.chromeHeight+a.top;
 const valueTop=window.screenY+Math.max(0,window.outerHeight-window.innerHeight)+value.getBoundingClientRect().top;
 const style=getComputedStyle(pane),summary=$('retainedEvidence'),limit=pane.clientHeight-block.offsetHeight-(summary.hidden?0:summary.offsetHeight+12)-parseFloat(style.paddingTop)-parseFloat(style.paddingBottom);
 block.style.marginTop=alignmentOffset(publisherTop,valueTop,limit)+'px';
}
function render(){
 const e=ev(),s=st();activeInput=null;renderContext(s);ready=false;manualAllowed=false;remaining=duration(s)*1000;diag=null;align();
 $('event').textContent='Event '+(ei+1)+'/'+events.length+' · '+e.site+' · #'+e.id+' · '+e.language;
 $('steps').replaceChildren();e.steps.forEach((x,i)=>{const b=document.createElement('button');b.type='button';b.textContent=x.label+(x.manual?' · Manual':'')+(x.language&&x.language!==e.language?' · '+x.language:'');b.className=i===si?'active':'';b.onclick=()=>{b.blur();jump(ei,i);};$('steps').append(b);});
 updateDuration();
 $('value').textContent=displayValues(s,e);$('value').title=s.label==='Dates'?s.values.join('\n'):'';$('value').hidden=false;
 $('dateRaw').hidden=s.label!=='Dates'||!s.values.length;$('dateRawText').textContent=s.label==='Dates'?s.values.join('\n'):'';
 $('imageUrl').hidden=true;$('imageUrlText').textContent='';
 const image=$('image');image.onerror=null;image.hidden=true;image.removeAttribute('src');
 if(s.label==='Image'&&validUrl(s.values[0])){image.hidden=false;image.src=s.values[0];$('value').hidden=true;$('imageUrl').hidden=false;$('imageUrlText').textContent=s.values[0];}
 image.onerror=()=>{if(st()!==s)return;image.hidden=true;$('value').hidden=false;$('imageUrl').hidden=true;if(ready){halt();ready=false;progress.clear(si);say('Paused: saved image URL did not load; inspect manually.');buttons();}align();};
 image.onload=align;
 $('progress').value=0;$('diagnostics').textContent=JSON.stringify({source:s.source,selectors:s.selectors,notes:s.notes,stop:s.stop},null,2);buttons();
}
function renderContext(s){
 const panel=$('guidedContext'),text=$('guidedContextText'),documents=$('guidedDocuments');
 if(!panel||!text||!documents)return;
 panel.hidden=false;text.textContent=JSON.stringify({presentation:s.presentation,evidence:s.evidence,notes:s.notes},null,2);
 documents.replaceChildren();
 const original=document.createElement('button');original.type='button';original.textContent='Inspect Event page';original.onclick=()=>selectInput(null);documents.append(original);
 for(const input of s.additional_inputs||[]){
   const p=document.createElement('p');p.textContent=(input.url||'Unavailable recorded input')+' · '+input.state+' · '+input.reason;documents.append(p);
   if(input.state==='recorded_capture'&&validUrl(input.url)){
     const b=document.createElement('button');b.type='button';b.textContent='Inspect recorded publisher input';b.onclick=()=>selectInput(input);documents.append(b);
   }
 }
}
async function selectInput(input){
 if(busy||finished)return;
 stopTimer();ready=false;manualAllowed=false;progress.clear(si);activeInput=input;epoch++;busy=true;buttons();
 try{if(!await chrome.permissions.request({origins:[new URL(target()).origin+'/*']}))throw Error('Publisher permission declined');await connectPublisher(target());}
 catch(e){say('Paused: '+e.message);busy=false;buttons();return;}
 busy=false;await inspect();
}
async function clearMarks(){if(tabId!==null)try{await chrome.scripting.executeScript({target:{tabId},func:null,args:[{clear:true}]});}catch{}}
async function connectPublisher(url){
 const w=await chrome.windows.create({url,type:'popup',width:1100,height:900,focused:false});
 const [tab]=await chrome.tabs.query({windowId:w.id});if(!tab)throw Error('No publisher tab');
 tabId=tab.id;loaded=url;
}
const waitPage=(url,options)=>waitForPublisher(()=>chrome.tabs.get(tabId),url,samePage,delay,options);
async function inspect({navigate=false,strict=false}={}){
 if(busy||tabId===null||finished)return;
 const s=st(),url=target();busy=true;epoch++;stopTimer();ready=false;manualAllowed=false;progress.clear(si);buttons();say('Waiting for live publisher evidence…');
 try{
   if(navigate||loaded!==url){await clearMarks();await connectPublisher(url);await waitPage(url);}else await waitPage(url,{strict});
   // Metadata can be available before an animated or hydrated visible element.
   // Retry only missing visual guidance; never retry a redirect or bypass a blocker.
   for(let attempt=0;attempt<3;attempt++){
     const result=await chrome.scripting.executeScript({target:{tabId},func:null,args:[inputSpec(s,activeInput,url,s.language||ev().language)]});
     diag=result[0]?.result;if(!diag)throw Error('No browser result');
     await waitPage(url,{attempts:12,stableSamples:2,strict:true});
     if(!diag.stop?.startsWith('No useful visible guidance')||attempt===2)break;
     say('Waiting for visible publisher content…');await delay(400);
   }
   manualAllowed=!!manualReviewChoice(s,diag);
   $('diagnostics').textContent=JSON.stringify({source:s.source,selectors:s.selectors,...diag},null,2);align();
   if(diag.stop&&!manualAllowed)throw Error(diag.stop);
   if(s.missing_value||!s.values.length)throw Error('No saved value — confirm absence only if the publisher also omits it; otherwise flag.');
   if(diag.stop&&s.manual)throw Error('Manual / protected value — trust if publisher provides no contradictory information; otherwise flag.');
   if(diag.stop)throw Error(diag.stop);
   if(diag.partialDates)throw Error('Date/time guidance incomplete; compare every performance manually');
   if(s.label==='Image'){const img=$('image');if(!img.hidden&&!img.complete)await Promise.race([img.decode().catch(()=>{}),delay(2000)]);if(img.hidden||!img.complete||!img.naturalWidth)throw Error('Saved image preview not loaded; Retry');}
   ready=true;say('Ready — '+diag.guidance+'; verify visually');
 }catch(e){stopTimer();say('Paused: '+e.message);}
 finally{busy=false;buttons();if(ready&&auto)countdown();}
}
function completed(kind){
 epoch++;stopTimer();progress.mark(si,kind);ready=false;manualAllowed=false;
 const next=progress.next(si);
 if(next!==null){si=next;render();if(tabId!==null)inspect();else say('Open live publisher to continue.');return;}
 $('progress').value=1;
 say(progress.outcome()==='flagged'?'Sequence complete with flagged evidence — confirm Flag and Next.':'Sequence complete — confirm Review and Next. No assessment is saved.');
 buttons();
}
function countdown(){
 if(!ready||busy||finished)return;
 stopTimer();playing=true;auto=true;
 const start=performance.now(),budget=remaining>0?remaining:duration(st())*1000,total=duration(st())*1000;
 say('Reviewing — '+(diag?.guidance||'live evidence'));buttons();
 timer=setInterval(()=>{remaining=Math.max(0,budget-(performance.now()-start));$('progress').value=1-remaining/total;if(!remaining)completed('timed');},50);
}
function toggle(){if(busy||finished)return;if(playing){auto=false;halt();say('Paused by reviewer');return;}if(ready)countdown();}
function startEvent(i){
 epoch++;stopTimer();ei=i;si=0;auto=true;progress=createReviewProgress(ev().steps.length);render();
 if(tabId!==null)inspect({navigate:true});else say('Open publisher. If permission is needed, approve it through the extension, then retry.');
}
function jump(e,s){
 if(busy||finished)return;
 if(e!==ei){startEvent(e);return;}
 epoch++;stopTimer();si=s;progress.clear(si);render();if(tabId!==null)inspect();
}
function advance(decision){
 if(busy||finished||!events.length)return;
 epoch++;stopTimer();ready=false;manualAllowed=false;
 decisions.set(ev().identity||ev().id,decision);
 if(ei+1<events.length){startEvent(ei+1);return;}
 finished=true;clearMarks();
 const count=kind=>[...decisions.values()].filter(v=>v===kind).length;
 say('Queue complete — '+count('reviewed')+' reviewed, '+count('flagged')+' flagged, '+count('skipped')+' skipped. Session only; no assessment saved.');buttons();
}
function confirm(){
 const o=outcome();if(!o)return;
 $('nextEvent').blur();advance(o);
}
async function loadQueue(){
 try{
   const response=await fetch(location.pathname+'.json'+location.search,{credentials:'same-origin',redirect:'error',headers:{Accept:'application/json'}});
   if(!response.ok)throw Error('Queue unavailable: '+response.status);
   const queue=await response.json();
   if(!Array.isArray(queue)||queue.some(e=>!Array.isArray(e.steps)||!e.steps.length))throw Error('Invalid review queue');
   events=queue;if(!events.length){say('No Events in this queue.');buttons();return;}
   startEvent(0);
 }catch(e){say(e.message);buttons();}
}
$('open').onclick=async()=>{
 if(busy||playing||finished||!events.length)return;
 $('open').blur();busy=true;epoch++;stopTimer();auto=true;ready=false;manualAllowed=false;buttons();say('Opening live publisher…');
 try{
   const origins=[...new Set(events.flatMap(e=>e.steps.map(s=>s.document_url||e.url)).map(url=>new URL(url).origin+'/*'))];
   if(!await chrome.permissions.request({origins}))throw Error('Publisher access declined');
   await connectPublisher(target());
 }catch(e){tabId=null;loaded=null;say('Paused: '+e.message);}
 finally{busy=false;buttons();}
 if(tabId!==null)await inspect();
};
$('play').onclick=()=>{$('play').blur();toggle();};
$('retry').onclick=()=>{$('retry').blur();auto=true;inspect();};
$('prev').onclick=()=>{$('prev').blur();jump(ei,si-1);};
$('next').onclick=()=>{$('next').blur();jump(ei,si+1);};
$('backEvent').onclick=()=>{$('backEvent').blur();jump(ei-1,0);};
$('manual').onclick=()=>{if(!$('manual').disabled){$('manual').blur();auto=true;completed(manualReviewChoice(st(),diag).kind);}};
$('flag').onclick=()=>{if(!$('flag').disabled){$('flag').blur();auto=true;completed('flagged');}};
$('nextEvent').onclick=confirm;
$('flagEvent').onclick=()=>{$('flagEvent').blur();advance('flagged');};
$('skipEvent').onclick=()=>{$('skipEvent').blur();advance('skipped');};
window.addEventListener('keydown',e=>{
 if(!events.length||busy||finished||e.ctrlKey||e.altKey||e.metaKey||e.target?.isContentEditable||['INPUT','SELECT','TEXTAREA'].includes(e.target?.tagName))return;
 if(e.key==='Enter'&&outcome()){e.preventDefault();if(!e.repeat)confirm();return;}
 if(e.target?.tagName==='BUTTON')return;
 if(e.code==='Space'){e.preventDefault();if(!e.repeat)toggle();}
 else if(e.key==='ArrowLeft'&&si>0){e.preventDefault();jump(ei,si-1);}
 else if(e.key==='ArrowRight'&&si<ev().steps.length-1){e.preventDefault();jump(ei,si+1);}
});
const poll=setInterval(async()=>{
 if(polling||busy||finished||tabId===null||!events.length||(!ready&&!manualAllowed&&progress?.outcome()!=='reviewed'))return;
 polling=true;const ticket=epoch,id=tabId,url=target();
 try{
   const tab=await chrome.tabs.get(id);
   if(ticket!==epoch||busy||id!==tabId||finished)return;
   const state=publisherState(tab,url,samePage);
   if(state==='different')throw Error('Publisher navigated to a different page: '+tab.url);
   if(state==='settling'){
     // Stop timing immediately, then re-establish evidence without reloading.
     // An operator pause remains a pause; completed evidence must be rechecked.
     const resume=playing&&auto;
     stopTimer();ready=false;manualAllowed=false;progress.invalidateEvidence(si);
     remaining=duration(st())*1000;$('progress').value=0;auto=resume;
     say('Publisher is settling — rechecking evidence…');buttons();
     await inspect({strict:true});
   }
 }catch(e){
   if(ticket!==epoch||busy||id!==tabId||finished)return;
   epoch++;stopTimer();ready=false;manualAllowed=false;progress.invalidateEvidence(si);say('Paused: '+e.message);buttons();
 }finally{polling=false;}
},500);
function cleanup(){clearInterval(poll);stopTimer();}
window.addEventListener('pagehide',cleanup,{once:true});
document.addEventListener('turbo:before-cache',cleanup,{once:true});
const root=document.querySelector('.guided-review');
for(const [id,key,fallback] of [['alignment','guided-review-alignment','adaptive'],['publisherSide','guided-review-side','right']]){
 const select=$(id);try{const saved=localStorage.getItem(key);select.value=[...select.options].some(o=>o.value===saved)?saved:fallback;}catch{select.value=fallback;}
 select.onchange=()=>{try{localStorage.setItem(key,select.value);}catch{}root.dataset.publisherSide=$('publisherSide').value;align();};
}
try{const saved=Number(localStorage.getItem('guided-review-speed'));if(saved>=.5&&saved<=6&&Number.isInteger(saved*2))pace=saved;}catch{}
function adjustSpeed(direction){
 if(busy)return;
 const before=pace,wasPlaying=playing;pace=changePace(pace,direction);
 try{localStorage.setItem('guided-review-speed',String(pace));}catch{}
 if(events.length&&!finished){
   if(wasPlaying)stopTimer();
   remaining=remaining*pace/before;updateDuration();
   if(wasPlaying)countdown();
 }
 buttons();
}
$('speedDown').onclick=()=>{$('speedDown').blur();adjustSpeed(-1);};
$('speedUp').onclick=()=>{$('speedUp').blur();adjustSpeed(1);};
root.dataset.publisherSide=$('publisherSide').value;window.addEventListener('resize',align);
buttons();loadQueue();
