// Same draft, separate evidence; no operational Statement refresh.
export function comparisonSelection(choices) {
  if (!choices.length) return {valid:false,message:"Select up to five Statements of the same Source."};
  const pages = [...new Set(choices.map(c => c.webpageId))];
  if (new Set(choices.map(c => c.sourceId)).size !== 1 || new Set(choices.map(c => c.editorPath)).size !== 1)
    return {valid:false,message:"Select Statements of one Source only."};
  if (pages.length > 5) return {valid:false,message:"Choose at most five distinct webpages."};
  if (pages.length < 2) return {valid:false,message:"Select another webpage of this Source."};
  return {valid:true,pages,path:choices[0].editorPath,message:pages.length+" webpages · Source #"+choices[0].sourceId};
}
export function setupComparisonSelection(panel) {
  const boxes = [...panel.closest("main").querySelectorAll("[data-source-comparison-choice]")];
  const button = panel.querySelector("[data-compare-selected]"), status = panel.querySelector("[data-comparison-selection-status]");
  const selected = () => comparisonSelection(boxes.filter(b => b.checked).map(b => b.dataset));
  function refresh() { const state = selected(); button.disabled = !state.valid; status.textContent = state.message; }
  for (const box of boxes) { box.hidden = false; box.addEventListener("change",refresh); }
  button.addEventListener("click",() => {
    const state = selected(); if (!state.valid) return;
    const browser = panel.ownerDocument.defaultView, url = new URL(state.path,browser.location.href);
    for (const id of state.pages) url.searchParams.append("comparison_webpage_ids[]",id);
    browser.location.assign(url.href);
  });
  panel.hidden = false; refresh();
}
export async function compareWebpages({pages,draft,mode,snapshots,execute,onProgress=()=>{}}) {
  const results = new Map();
  for (const page of pages) {
    onProgress(results.size,pages.length);
    const tokens = snapshots.get(page) || {};
    try {
      const payload = await execute({page,draft,mode,tokens});
      if (payload.receipt && String(payload.receipt.webpage_id) !== page) throw Error("Unexpected webpage");
      snapshots.set(page,{cached:payload.cached_token || tokens.cached,fresh:payload.fresh_token || tokens.fresh});
      results.set(page,payload);
    } catch { results.set(page,{error:"Diagnostic request failed"}); }
  }
  onProgress(results.size,pages.length); return results;
}
export function comparisonRevisionMismatch(results) {
  return new Set([...results.values()].filter(p=>p.receipt).map(({receipt:r})=>
    JSON.stringify([r.source_updated_at,r.saved_algorithm_digest,r.algorithm_digest,r.expanded_digest]))).size > 1;
}
export function comparisonSlots(results,draft) {
  const slots = new Set();
  draft.split(";").forEach((part,i)=>{if(part.trim())slots.add(i)});
  for(const {receipt} of results.values()) for(const step of receipt?.steps||[])
    if(Number.isInteger(step.source_slot)&&step.source_slot>=0)slots.add(step.source_slot);
  return [...slots].sort((a,b)=>a-b);
}
export function setupSourceComparison(panel) {
  const document = panel.ownerDocument, editor = panel.closest("[data-dsl-editor]").querySelector(".source-algorithm-editor");
  const pages = [...panel.querySelectorAll("[data-compare-page]")].map(n=>n.dataset.comparePage);
  const body = panel.querySelector("[data-comparison-results]"), status = panel.querySelector("[data-comparison-status]");
  const buttons = [...panel.querySelectorAll("[data-compare-mode]")], snapshots = new Map();
  let busy=false,lastDraft=null,lastResults=null;
  function refresh() {
    for(const button of buttons) {
      const mode=button.dataset.compareMode, pin=mode==="repeat_cached"?"cached":mode==="repeat_fresh"?"fresh":null;
      button.disabled=busy || Boolean(pin&&!pages.every(page=>snapshots.get(page)?.[pin]));
    }
    if(!busy&&lastResults)status.textContent=lastDraft!==editor.value?"Previous draft — run again.":
      comparisonRevisionMismatch(lastResults)?"Source or library revision changed during comparison — rerun.":
      pages.length+" results · inspect values (completion is not correctness)";
  }
  function element(tag,text,cls) { const n=document.createElement(tag); if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n; }
  function value(cell,captured) {
    if(!captured){cell.append(element("span","Not captured","comparison-note"));return;}
    if(!captured.complete)cell.append(element("span",captured.unavailable?"Not captured":"Partial preview ("+captured.bytes+" bytes)","comparison-note"));
    const text=captured.complete?JSON.stringify(captured.value,null,2):captured.preview;
    if(text!==undefined)cell.append(element("pre",text));
  }
  function render(results,draft) {
    const rows=[];
    function row(label,fill) {
      const tr=element("tr"), th=element("th",label);th.scope="row";tr.append(th);
      for(const page of pages){const td=element("td");fill(td,results.get(page));tr.append(td);}rows.push(tr);
    }
    row("Final result",(cell,payload)=>{
      const receipt=payload?.receipt;
      if(!receipt){cell.append(element("span",payload?.error||"Unavailable"));return;}
      cell.append(element("strong",receipt.outcome.replaceAll("_"," ")));
      cell.append(element("div",receipt.document_mode+" · "+receipt.document_observed_at,"comparison-note"));
      value(cell,receipt.result);
      const evidence=element("details");evidence.append(element("summary","Evidence"));
      evidence.append(element("pre",JSON.stringify({document:receipt.document_fingerprint,revision:receipt.source_updated_at,algorithm:receipt.algorithm_digest,expanded:receipt.expanded_digest},null,2)));
      if(receipt.dependency){evidence.append(element("strong","URL dependency · "+receipt.dependency.outcome));value(evidence,receipt.dependency.result);}
      cell.append(evidence);
    });
    const parts=draft.split(";");
    for(const slot of comparisonSlots(results,draft)){
      const raw=(parts[slot]||"").trim();
      row((slot+1)+" · "+(raw.split("=")[0].slice(0,40)||"Instruction"),(cell,payload)=>{
        const steps=(payload?.receipt?.steps||[]).filter(step=>step.source_slot===slot);
        if(!steps.length){cell.append(element("span","Not reached","comparison-note"));return;}
        for(const step of steps){
          if(steps.length>1)cell.append(element("strong",step.step+" · "+step.type));
          value(cell,step.output);
          if(step.error){cell.append(element("strong","Error"));value(cell,step.error);}
          const detail=element("details");detail.append(element("summary","Input / executed code"));value(detail,step.input);
          detail.append(element("pre",step.type==="%%RL-URL%%"?step.type:step.type+"="+step.code));
          if(step.probe){detail.append(element("strong","Assertion / absence"));value(detail,step.probe);}
          cell.append(detail);
        }
      });
    }
    body.replaceChildren(...rows);
  }
  async function run(mode){
    if(busy||pages.length<2||pages.length>5)return;
    busy=true;const draft=editor.value;lastDraft=null;lastResults=null;body.replaceChildren();refresh();
    const csrf=document.querySelector('meta[name="csrf-token"]');
    try{
      const results=await compareWebpages({pages,draft,mode,snapshots,onProgress:(done,total)=>{status.textContent="Running "+done+"/"+total+" webpages…";},
        execute:async({page,draft,mode,tokens})=>{
          const fields=new URLSearchParams({comparison:"1",webpage_id:page,draft_algorithm:draft,document_mode:mode});
          if(tokens.cached)fields.set("cached_snapshot_token",tokens.cached);
          if(tokens.fresh)fields.set("fresh_snapshot_token",tokens.fresh);
          const response=await fetch(panel.dataset.endpoint,{method:"POST",credentials:"same-origin",redirect:"error",
            headers:{"Content-Type":"application/x-www-form-urlencoded","X-CSRF-Token":csrf?.content||""},body:fields});
          if(!response.ok&&response.status!==422)throw Error("HTTP "+response.status);
          return response.json();
        }});
      render(results,draft);lastDraft=draft;lastResults=results;
    }catch{status.textContent="Comparison could not be displayed.";}
    finally{busy=false;refresh();}
  }
  for(const button of buttons)button.addEventListener("click",()=>run(button.dataset.compareMode));
  editor.addEventListener("input",refresh);panel.hidden=false;refresh();
}
if(typeof document!=="undefined")document.addEventListener("DOMContentLoaded",()=>{
  document.querySelectorAll("[data-source-comparison-selection]").forEach(setupComparisonSelection);
  document.querySelectorAll("[data-source-comparison]").forEach(setupSourceComparison);
});
