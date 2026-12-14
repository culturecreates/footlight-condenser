async function highlight(spec){
 const old=globalThis.__footlightLiveReviewCleanup;if(typeof old==='function')old();
 if(spec.clear)return {cleared:true};
 const u=new URL(location.href), expected=new URL(spec.url);

 if(!['https:','http:'].includes(expected.protocol)||expected.username||expected.password||expected.port||u.username||u.password||u.origin!==expected.origin||u.pathname.replace(/\/$/,'')!==expected.pathname.replace(/\/$/,'')||u.search!==expected.search||u.hash!==expected.hash)return {stop:'Publisher navigated to a different page',url:location.href};
 if(!document.body||/^(?:404\b|access denied|service unavailable|page not found)/i.test(document.title.trim()))return {stop:'Publisher content appears unavailable; inspect manually',url:location.href};
 const norm=v=>(v||'').normalize('NFKC').replace(/[’‘]/g,"'").replace(/\s+/g,' ').trim().toLowerCase();
 const tight=v=>norm(v).replace(/\s/g,'');
 const eq=(a,b)=>norm(a)===norm(b)||tight(a)===tight(b);
 const text=e=>e.innerText||e.textContent||'';
 const delay=ms=>new Promise(r=>setTimeout(r,ms));
 const toUrl=v=>{try{return new URL(v,location.href).href;}catch{return '';}};
 const visible=e=>{if(!e||!e.isConnected||!e.getClientRects().length)return false;for(let n=e;n&&n.nodeType===1;n=n.parentElement){const c=getComputedStyle(n);if(c.display==='none'||c.visibility==='hidden'||Number(c.opacity)===0)return false;}return true;};
 const metadata=[],raw=[],direct=new Set(),corroborating=new Set(),counts=[],restores=[],imageCandidates=new Set(),notes=[...(spec.notes||[])];
 let partialDates=false,locationFiltered=false,anchor=null;
 const selectors=spec.selectors||[];
 function decorate(el,style){if(!el||!visible(el))return;const previous=['outline','outline-offset'].map(k=>[k,el.style.getPropertyValue(k),el.style.getPropertyPriority(k)]);el.style.setProperty('outline',`4px ${style} #16a34a`,'important');el.style.setProperty('outline-offset',spec.label==='Image'?'-5px':'3px','important');restores.push(()=>{for(const [k,v,p] of previous){if(v)el.style.setProperty(k,v,p);else el.style.removeProperty(k);}});}
 let overlay=null;globalThis.__footlightLiveReviewCleanup=()=>{for(const restore of restores.reverse())restore();overlay?.remove();};
 function report(stop){return {stop:stop||null,url:location.href,counts,visible:direct.size,corroborating:corroborating.size,metadata:metadata.length,partialDates,locationFiltered,anchor,raw:raw.slice(0,12),notes, guidance:direct.size?'Source input':corroborating.size?'Approximate visual guidance':'None'};}
 if(spec.stop)notes.push(spec.stop); // legacy export limitations are advisory
 const candidates=()=>Array.from(document.querySelectorAll('body *')).slice(0,12000).filter(e=>!e.closest('script,style,noscript,template,svg,head')&&!['BODY','HTML'].includes(e.tagName));
 const useful=e=>e&&e!==document.body&&e!==document.documentElement&&!e.closest('head,script,style,meta,link,title,source,template,noscript');
 const smallest=els=>els.filter(e=>!els.some(o=>o!==e&&e.contains(o))).slice(0,20);
 const hasGuidance=()=>direct.size+corroborating.size>0;
 for(const {kind,expression,approximate} of selectors){let nodes=[];try{if(kind==='css')nodes=Array.from(document.querySelectorAll(expression));else{const result=document.evaluate(expression,document,null,XPathResult.ORDERED_NODE_SNAPSHOT_TYPE,null);if(result.snapshotLength>120){notes.push('Selector exceeds 120-node limit');continue;}for(let i=0;i<result.snapshotLength;i++)nodes.push(result.snapshotItem(i));}}catch(e){notes.push('Selector error: '+e.message);continue;}counts.push(nodes.length);if(!nodes.length){notes.push('Selector returned zero nodes: '+expression);continue;}if(nodes.length>120){notes.push('Selector exceeds 120-node limit');continue;}
 for(const node of nodes){const el=node.nodeType===1?node:node.nodeType===2?node.ownerElement:node.parentElement;if(!el)continue;const val=(node.nodeType===2?node.value:node.textContent)||'';raw.push(val.slice(0,600));const hidden=!!el.closest('head,script,style,meta,link,title,source')||!visible(el);if(hidden||node.nodeType===2)metadata.push(val.slice(0,600));if(!hidden&&useful(el))(approximate?corroborating:direct).add(el);else if(useful(el)&&getComputedStyle(el).display==='contents'&&useful(el.parentElement)&&visible(el.parentElement))corroborating.add(el.parentElement);
 if(spec.label==='Image'){const picture=el.closest('picture'),img=el.tagName==='IMG'?el:picture?.querySelector('img');if(img){const target=toUrl(spec.values[0]);const candidates=[img.currentSrc,img.src,img.getAttribute('data-src'),val].filter(Boolean).map(toUrl);if(candidates.includes(target))imageCandidates.add(img);}}
 }
 }

 // Text matching is visual corroboration only. Keep complete visible elements,
 // never hide prefixes/suffixes or promote a contains match to a direct selector.
 function findTextGuidance(label,values,headings,pool,normalize,equal,renderedText,smallest){
  const vals=values.map(normalize).filter(Boolean);
  if(!vals.length)return {elements:[],partial:false};
  const max=Math.max(...vals.map(v=>v.length));
  const exact=els=>smallest(els.filter(e=>{const t=renderedText(e);return vals.some(v=>equal(v,t));}));
  const contained=els=>smallest(els.filter(e=>{
    const t=normalize(renderedText(e));
    return vals.some(v=>v.length>=(label==='Description'?80:5)&&
      t.length<=(label==='Description'?v.length*2+200:label==='Location'?v.length+100:v.length*2+80)&&t.includes(v));
  }));
  // Prefer meaningful headings to an exact match in an unrelated menu or nested span.
  const tiers=label==='Title'?[[headings,false],[headings,true],[pool,false],[pool,true]]:[[pool,false],[pool,true]];
  for(const [els,partial] of tiers){
    const elements=partial?contained(els):exact(els.filter(e=>renderedText(e).length<=max*2+80));
    if(elements.length)return {elements,partial};
  }
  return {elements:[],partial:false};
 }
 // Apply text guidance.
 if(['Title','Description','Location','Type','Status','Attendance','Performer','AggregateOffer'].includes(spec.label)&&spec.values.some(v=>v.trim())){
   const headings=spec.label==='Title'?Array.from(document.querySelectorAll('h1,h2,h3,h4,h5,h6,[role="heading"]')).slice(0,12000).filter(e=>useful(e)&&visible(e)):[];
   const pool=candidates().filter(e=>useful(e)&&visible(e));
   const renderedText=e=>typeof e.innerText==='string'?e.innerText:(e.textContent||'');
   const {elements:found,partial}=findTextGuidance(spec.label,spec.values,headings,pool,norm,eq,renderedText,smallest);
   if(partial)notes.push('Literal text containment — compare the complete publisher text, including prefixes and suffixes.');
   if(found.length){const h=found[0];if(!hasGuidance()){h.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'});await delay(500);}for(const el of found)if(visible(el))corroborating.add(el);}
 }
 function srcsetUrls(value){
 // Standard srcset URL tokens with optional width/density descriptors.
 // Preserve embedded commas in URLs; strip only a trailing candidate separator.
 const urls=[];
 for(const match of (value||'').matchAll(/(?:^|,\s*|\s+)([^\s,][^\s]*?)(?:\s+(?:\d+w|(?:\d+(?:\.\d+)?|\.\d+)x)(?=\s*(?:,|$))|(?=,|$))/g)){
   const candidate=match[1].replace(/,+$/,'');if(candidate)urls.push(candidate);
 }
 return urls;
}
 function imageMatch(target,urls,parse){
 const t=parse(target);if(!t)return 0;
 let rank=0;
 for(const value of urls){
  const u=parse(value);if(!u)continue;
  if(u.href===t.href)return 2;
  // Path correspondence is approximate, never a cross-host identity assertion.
  // Do not discard queries, filename suffixes or directories to create a match.
  if(u.pathname===t.pathname&&u.search===t.search&&u.pathname.split('/').filter(Boolean).length>=2&&/\.[a-z0-9]{2,5}$/i.test(u.pathname))rank=1;
 }
 return rank;
}
 function chooseImage(candidates){return candidates.filter(x=>x.rank>0&&x.area>0).sort((a,b)=>b.rank-a.rank||b.area-a.area)[0]||null;}
 if(spec.label==='Image'){
   const parse=value=>{try{const url=new URL(value,location.href);return ['http:','https:'].includes(url.protocol)&&!url.username&&!url.password?url:null;}catch{return null;}};
   const matches=[];
   for(const img of Array.from(document.images).slice(0,12000)){
     if(!visible(img))continue;
     const urls=[img.currentSrc,img.src,img.getAttribute('data-src'),...srcsetUrls(img.getAttribute('srcset'))].filter(Boolean);
     // For art-directed pictures, consider only a source that supplied the
     // actual current URL, not alternate media crops that are not displayed.
     for(const source of img.closest('picture')?.querySelectorAll('source[srcset]')||[]){
       const variants=srcsetUrls(source.getAttribute('srcset'));
       if(variants.some(v=>toUrl(v)===img.currentSrc))urls.push(...variants);
     }
     const rank=Math.max(imageMatch(spec.values[0],urls,parse),imageCandidates.has(img)?2:0);
     const r=img.getBoundingClientRect();
     if(rank)matches.push({img,rank,area:r.width*r.height});
   }
   const chosen=chooseImage(matches);
   if(chosen){
     const {img,rank}=chosen;
     img.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'});await delay(700);
     if(visible(img)){
       corroborating.add(img);
       if(rank===1)notes.push('Image asset path matches across URLs (including responsive candidates); visually compare the poster. Not proof of byte identity.');
       else notes.push('Image URL matches a displayed image or its responsive source set; visually compare the poster.');
     }
   }
 }

 // All raw XPath hits remain in diagnostics. Prefer exact saved Location input
 // for the active outline, without claiming to have executed Ruby filtering.
 if(spec.label==='Location'&&direct.size>1){const matches=[...direct].filter(e=>spec.values.some(v=>v&&eq(v,text(e))));if(matches.length){locationFiltered=matches.length<direct.size;direct.clear();for(const e of matches)direct.add(e);}}
 // Match displayed wall-clock dates, not converted browser-local timestamps.
 // Date-only and range evidence are deliberately approximate; no semantic verification.
 if(spec.label==='Dates'&&spec.values.length){
   const dates=spec.values.map(v=>/^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2})/.exec(v)).filter(Boolean);
   const plain=v=>norm(v).normalize('NFD').replace(/\p{M}/gu,'').replace(/\./g,'');
   const esc=v=>v.replace(/[.*+?^${}()|[\]\\]/g,'\\$&');
   const pool=candidates().filter(e=>e.textContent.length<=400&&visible(e));
   const full=[],dayOnly=[];
   for(const m of dates.slice(0,60)){
     const [,y,mo,d,h,mi]=m,day=Number(d),hour=Number(h),monthDate=new Date(Date.UTC(2000,Number(mo)-1,1));
     const months=[...new Set(['fr','en'].flatMap(l=>['long','short'].map(month=>plain(new Intl.DateTimeFormat(l,{month,timeZone:'UTC'}).format(monthDate)))))].map(esc).sort((a,b)=>b.length-a.length).join('|');
     const date=new RegExp(`(?:^|[^\\d])(?:0?${day}\\s+(?:${months})(?:\\s+${y}|(?!\\s+\\d{4}\\b))|(?:${months})\\s+0?${day}(?:,?\\s+${y}|(?!,?\\s+\\d{4}\\b))|${y}-${mo}-${d})(?![\\p{L}\\d])`,'iu');
     const time=new RegExp(`(?:^|[^\\d])(?:0?${hour}\\s*(?::|h)\\s*${mi}|${hour%12||12}${mi==='00'?'(?::00)?':':'+mi}\\s*${hour<12?'am':'pm'})(?!\\d)`,'i');
     const days=pool.filter(e=>date.test(plain(text(e))));
     const both=smallest(days.filter(e=>time.test(plain(text(e)))));
     if(both.length)full.push(...both);else dayOnly.push(...smallest(days));
   }
   for(const el of [...full,...dayOnly].slice(0,30))corroborating.add(el);
   partialDates=dayOnly.length>0||(!full.length&&dates.length>0);
   if(dayOnly.length)notes.push('Date-only visual guidance; individual times not established');
   if(full.length)notes.push('Visible date/time correspondence; not proof of complete schedule or timezone');
 }
 for(const e of direct)decorate(e,'solid');for(const e of corroborating)if(!direct.has(e))decorate(e,'dashed');
 const guidance=[...new Set([...corroborating,...direct])];
 const first=guidance[0];
 if(first){first.scrollIntoView({block:'center',inline:'nearest',behavior:'instant'});await delay(600);}
 overlay=document.createElement('div');const shadow=overlay.attachShadow({mode:'closed'});const tag=document.createElement('div');tag.textContent=`${spec.label} · ${counts.reduce((a,b)=>a+b,0)} selector matches${locationFiltered?' · retained Location input emphasized':''}${metadata.length?' · METADATA: '+spec.label:''}${partialDates?' · dates approximate':''}${corroborating.size?' · dashed: guidance':''}`;tag.style.cssText='font:14px system-ui;background:white;color:#173c22;border:2px solid #16a34a;padding:6px 10px;border-radius:4px;';shadow.append(tag);overlay.style.cssText='position:fixed!important;top:5px!important;right:5px!important;z-index:2147483647!important;pointer-events:none!important;';document.documentElement.append(overlay);
 if(!first)return report('No useful visible guidance — continue manually with Property → or Next Event');
 // Inspect every highlighted occurrence in the viewport. A covered duplicate
 // must not invalidate a separate usable occurrence of the same evidence.
 function visibilityEvidence(el){
   const rect=el.getBoundingClientRect();
   if(!visible(el)||rect.bottom<=0||rect.top>=innerHeight||rect.right<=0||rect.left>=innerWidth)return {el,rect,inView:false,hit:false,modal:false};
   const l=Math.max(0,rect.left),r=Math.min(innerWidth-1,rect.right),t=Math.max(0,rect.top),b=Math.min(innerHeight-1,rect.bottom);
   const samples=[.2,.5,.8].flatMap(f=>[.2,.5,.8].map(g=>document.elementFromPoint(l+(r-l)*f,t+(b-t)*g))).filter(Boolean);
   const hit=samples.some(top=>el.contains(top)||top.contains(el));
   const modal=samples.some(top=>top.closest('[role="dialog"],[aria-modal="true"],dialog[open],#axeptio_overlay'));
   return {el,rect,inView:true,hit,modal};
 }
 function selectEvidence(evidence){
 const inView=evidence.filter(e=>e.inView);
 const usable=inView.find(e=>e.hit&&!e.modal);
 if(usable)return {chosen:usable,stop:null,advisory:false};
 if(!inView.length)return {chosen:evidence[0],stop:'Highlighted input not in viewport; inspect page and Retry',advisory:false};
 if(inView.some(e=>e.modal))return {chosen:inView[0],stop:'Publisher evidence may be covered by a dialog; dismiss it and Retry',advisory:false};
 return {chosen:inView[0],stop:null,advisory:true};
}
 const evidence=guidance.map(visibilityEvidence);
 const {chosen,stop,advisory}=selectEvidence(evidence);
 const rect=chosen.rect;
 anchor={top:Math.max(0,rect.top),height:rect.height,viewportHeight:innerHeight,screenY:window.screenY,chromeHeight:Math.max(0,window.outerHeight-window.innerHeight)};
 if(stop)return report(stop);
 // Hit testing measures pointer targeting, not optical visibility. A publisher's
 // pointer-events or presentation layers can hide a hit without hiding content.
 // Do not treat an inconclusive hit as an obstruction or as proof of fidelity.
 if(advisory)notes.push('Pointer hit test inconclusive; verify the highlighted publisher content visually.');
 if(spec.label==='Image'&&(!corroborating.size||![...corroborating].some(img=>img.complete&&img.naturalWidth>0)))notes.push('Image correspondence not established; inspect manually');
 if(spec.required&&(spec.missing_value||!spec.values.length))return report('No saved value — inspect discrepancy manually');
 if(partialDates)notes.push('Date guidance is approximate; verify every performance manually');
 return report(null);
}
