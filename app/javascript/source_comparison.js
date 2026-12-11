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
      const next = {cached:payload.cached_token || tokens.cached,fresh:payload.fresh_token || tokens.fresh};
      if(payload.failure_kind==="snapshot" && mode.startsWith("repeat_")) delete next[comparisonMode(mode)];
      snapshots.set(page,next);
      results.set(page,payload);
    } catch { results.set(page,{error:"Diagnostic request failed",failure_kind:"request"}); }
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
// Source slots, not execution step indices, identify each owning block.
// An edited or mixed-revision trace must not be attached to current code.
export function comparisonBlockResults(results, lastDraft, currentDraft) {
  return results && lastDraft === currentDraft && !comparisonRevisionMismatch(results) ? results : null;
}
export function comparisonStepsForSlot(payload, slot) {
  return (payload?.receipt?.steps || []).filter(step => step.source_slot === slot);
}
export const comparisonMode = mode => mode === "fresh" || mode === "repeat_fresh" ? "fresh" : "cached";
export function comparisonTargets(pages, mode, snapshots) {
  return mode.startsWith("repeat_") ? pages.filter(page=>snapshots.get(page)?.[comparisonMode(mode)]) : pages;
}
// One latest attempt per page and mode, tagged with its exact draft.
// A run of one mode or page must not overwrite the other evidence.
export function mergeComparisonEvidence(evidence, results, draft, mode) {
  for(const [page,payload] of results) {
    const previous=evidence.get(page)||{};
    evidence.set(page,{...previous,[comparisonMode(mode)]:{draft,payload,mode}});
  }
  return evidence;
}
export function comparisonCurrentEvidence(evidence,draft) {
  const current=new Map();
  for(const [page,modes] of evidence) for(const [kind,record] of Object.entries(modes))
    if(record.draft===draft)current.set(page+":"+kind,record.payload);
  return current;
}
export function comparisonOutcomeSummary(records) {
  const counts=new Map();
  for(const payload of records.values()){
    const outcome=payload.receipt?.outcome;
    const label=outcome==="completed"?"completed":outcome==="completed_empty"?"empty":
      outcome==="aborted"?"aborted":outcome==="dependency_failed"?"dependency failure":
      outcome?"other outcome":payload.failure_kind==="acquisition"?"acquisition failure":
      payload.failure_kind==="snapshot"?"snapshot failure":payload.failure_kind==="request"?"request failure":"diagnostic failure";
    counts.set(label,(counts.get(label)||0)+1);
  }
  return [...counts].map(([label,n])=>n+" "+label+(n>1&&label.endsWith("failure")?"s":"")).join(" · ");
}
export function setupSourceComparison(panel) {
  const document = panel.ownerDocument, workspace = panel.closest("[data-dsl-editor]");
  const editor = workspace.querySelector(".source-algorithm-editor");
  const columns = workspace.querySelector(".source-block-columns");
  const list = workspace.querySelector("[data-block-list]");
  const final = workspace.querySelector("[data-comparison-final]");
  const saved = workspace.querySelector("[data-comparison-saved]");
  const pageHeaders = [...panel.querySelectorAll("[data-compare-page]")];
  const pages = pageHeaders.map(n=>n.dataset.comparePage);
  const body = panel.querySelector("[data-comparison-results]"), status = panel.querySelector("[data-comparison-status]");
  const buttons = [...panel.querySelectorAll("[data-compare-mode]")], snapshots = new Map(), evidence = new Map();
  const individual=[];
  let busy=false, pending=new Set();
  function element(tag,text,cls) { const n=document.createElement(tag); if(text!==undefined)n.textContent=text;if(cls)n.className=cls;return n; }
  function refresh() {
    for(const button of buttons) {
      const mode=button.dataset.compareMode, pin=mode.startsWith("repeat_"), count=comparisonTargets(pages,mode,snapshots).length;
      button.disabled=busy || !count;
      if(pin)button.textContent="Run pinned "+(comparisonMode(mode)==="cached"?"cache":"fresh")+" ("+count+"/"+pages.length+")";
    }
    for(const {select,button,page} of individual){
      for(const option of select.options)option.disabled=!comparisonTargets([page],option.value,snapshots).length;
      if(select.selectedOptions[0]?.disabled)select.value="cached";
      select.disabled=busy;button.disabled=busy;
    }
    if(!busy){
      const current=comparisonCurrentEvidence(evidence,editor.value);
      const summaries=["cached","fresh"].flatMap(kind=>{
        const records=new Map([...current].filter(([key])=>key.endsWith(":"+kind)));
        return records.size?[kind+" "+records.size+"/"+pages.length+": "+comparisonOutcomeSummary(records)]:[];
      });
      const total=[...evidence.values()].reduce((n,modes)=>n+Object.keys(modes).length,0);
      if(total>current.size)summaries.push((total-current.size)+" previous-draft result(s)");
      if(comparisonRevisionMismatch(current))summaries.push("Source/library revision mismatch — rerun affected modes");
      status.textContent=summaries.join(" | ") || "Not executed";
    }
  }
  function value(cell,captured) {
    if(!captured){cell.append(element("span","Not captured","comparison-note"));return;}
    if(!captured.complete)cell.append(element("span",captured.unavailable?"Not captured":"Partial preview ("+captured.bytes+" bytes)","comparison-note"));
    const text=captured.complete?JSON.stringify(captured.value,null,2):captured.preview;
    if(text!==undefined)cell.append(element("pre",text));
  }
  function fillFinal(cell,payload) {
    const receipt=payload?.receipt;
    if(!receipt){cell.append(element("span",payload?.error||"Unavailable","comparison-failure"));return;}
    cell.append(element("strong",receipt.outcome.replaceAll("_"," "), "comparison-outcome-"+receipt.outcome));
    cell.append(element("div",receipt.document_mode+" · "+receipt.document_observed_at,"comparison-note"));
    value(cell,receipt.result);
    const detail=element("details");detail.append(element("summary","Evidence"));
    detail.append(element("pre",JSON.stringify({document:receipt.document_fingerprint,revision:receipt.source_updated_at,algorithm:receipt.algorithm_digest,expanded:receipt.expanded_digest},null,2)));
    if(receipt.dependency){detail.append(element("strong","URL dependency · "+receipt.dependency.outcome));value(detail,receipt.dependency.result);}
    cell.append(detail);
  }
  function fillStep(cell,payload,slot) {
    if(!payload?.receipt){cell.append(element("span","Not executed — see final result","comparison-note"));return;}
    const steps=comparisonStepsForSlot(payload,slot);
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
  }
  function fillEvidence(cell,page,slot=null,mixed=false) {
    const records=evidence.get(page)||{};
    const kinds=["cached","fresh"].filter(kind=>records[kind]||pending.has(page+":"+kind));
    if(!kinds.length){cell.append(element("span","Not executed","comparison-note"));return;}
    for(const kind of kinds){
      const node=element("div",undefined,"comparison-evidence-mode");
      const record=records[kind], running=pending.has(page+":"+kind);
      const pinned=record?.mode.startsWith("repeat_") && !running;
      node.append(element("strong",kind==="cached"?(pinned?"Pinned cache":"Cached"):(pinned?"Pinned fresh":"Fresh"),"comparison-mode-label"));
      if(running)node.append(element("span","Running…","comparison-note"));
      else if(record){
        const stale=record.draft!==editor.value;
        if(stale||mixed){
          node.append(element("span",stale?"Previous draft — rerun":"Mixed revision — rerun","comparison-note"));
          if(slot===null)fillFinal(node,record.payload);
        }else if(slot===null)fillFinal(node,record.payload);
        else fillStep(node,record.payload,slot);
      }
      cell.append(node);
    }
  }
  function renderBlocks() {
    if(!list||!columns||!final||!workspace.classList.contains("source-block-mode"))return;
    const mixed=comparisonRevisionMismatch(comparisonCurrentEvidence(evidence,editor.value));
    function cell(page,slot=null) {
      const node=element("div",undefined,"source-block-result source-comparison-cell");
      node.dataset.comparisonCell=page;node.setAttribute("aria-label","Webpage #"+page);
      fillEvidence(node,page,slot,mixed);
      return node;
    }
    for(const block of list.querySelectorAll(".source-code-block[data-source-slot]")){
      for(const node of block.querySelectorAll("[data-comparison-cell]"))node.remove();
      const slot=Number(block.dataset.sourceSlot);
      for(const page of pages)block.append(cell(page,slot));
    }
    final.replaceChildren(element("strong","Final result"),...pages.map(page=>cell(page)));
  }
  function render() {
    const draft=editor.value,current=comparisonCurrentEvidence(evidence,draft),mixed=comparisonRevisionMismatch(current);
    const rows=[];
    function row(label,slot=null) {
      const tr=element("tr"), th=element("th",label);th.scope="row";tr.append(th);
      for(const page of pages){const td=element("td");fillEvidence(td,page,slot,mixed);tr.append(td);}rows.push(tr);
    }
    row("Final result");
    const parts=draft.split(";");
    for(const slot of comparisonSlots(current,draft)){
      const raw=(parts[slot]||"").trim();
      row((slot+1)+" · "+(raw.split("=")[0].slice(0,40)||"Instruction"),slot);
    }
    body.replaceChildren(...rows);
    renderBlocks();
  }
  async function run(mode,requested=pages){
    if(busy||pages.length<2||pages.length>5)return;
    const targets=comparisonTargets(requested,mode,snapshots);
    if(!targets.length)return;
    busy=true;const draft=editor.value;
    pending=new Set(targets.map(page=>page+":"+comparisonMode(mode)));refresh();render();
    const csrf=document.querySelector('meta[name="csrf-token"]');
    try{
      const results=await compareWebpages({pages:targets,draft,mode,snapshots,onProgress:(done,total)=>{status.textContent="Running "+comparisonMode(mode)+" "+done+"/"+total+" webpages…";},
        execute:async({page,draft,mode,tokens})=>{
          const fields=new URLSearchParams({comparison:"1",webpage_id:page,draft_algorithm:draft,document_mode:mode});
          if(tokens.cached)fields.set("cached_snapshot_token",tokens.cached);
          if(tokens.fresh)fields.set("fresh_snapshot_token",tokens.fresh);
          const response=await fetch(panel.dataset.endpoint,{method:"POST",credentials:"same-origin",redirect:"error",
            headers:{"Content-Type":"application/x-www-form-urlencoded","X-CSRF-Token":csrf?.content||""},body:fields});
          if(!response.ok&&response.status!==422)throw Error("HTTP "+response.status);
          return response.json();
        }});
      mergeComparisonEvidence(evidence,results,draft,mode);
    }catch{status.textContent="Comparison could not be displayed.";}
    finally{busy=false;pending.clear();refresh();render();}
  }
  function addControls(header,page){
    const controls=element("div",undefined,"comparison-page-actions");
    const select=element("select");select.setAttribute("aria-label","Diagnostic mode for webpage #"+page);
    for(const [mode,label] of [["cached","Cached"],["fresh","Fresh"],["repeat_cached","Pinned cache"],["repeat_fresh","Pinned fresh"]]){
      const option=element("option",label);option.value=mode;select.append(option);
    }
    const button=element("button","Run","operator-editor__button operator-editor__button--small");button.type="button";
    button.setAttribute("aria-label","Run diagnostic for webpage #"+page);
    button.addEventListener("click",()=>run(select.value,[page]));
    controls.append(select,button);header.append(controls);individual.push({select,button,page});
  }
  for(const button of buttons)button.addEventListener("click",()=>run(button.dataset.compareMode));
  editor.addEventListener("input",()=>{refresh();render();});
  if(list&&columns&&final){
    workspace.classList.add("source-comparison-mode");
    workspace.style.setProperty("--comparison-columns",String(pages.length));
    workspace.style.setProperty("--comparison-min-width",(17 + pages.length * 12) + "rem");
    columns.removeAttribute("aria-hidden");
    columns.replaceChildren(element("strong","Instruction"),...pageHeaders.map(header=>{
      const node=element("div",undefined,"source-comparison-column-heading");
      for(const child of header.children)node.append(child.cloneNode(true));
      addControls(node,header.dataset.comparePage);
      return node;
    }));
    if(saved){
      const cells=[...panel.querySelectorAll("[data-comparison-saved-row] td")];
      saved.replaceChildren(element("strong","Saved Statement (at open)"),...cells.map(cell=>{
        const node=element("div",undefined,"source-block-result source-comparison-cell");
        for(const child of cell.childNodes)node.append(child.cloneNode(true));
        return node;
      }));
    }
    workspace.addEventListener("source-block-layout",renderBlocks);
    workspace.querySelector('[data-dsl-mode="blocks"]')?.click();
  }
  for(const header of pageHeaders)addControls(header,header.dataset.comparePage);
  panel.hidden=false;refresh();render();
}
if(typeof document!=="undefined")document.addEventListener("DOMContentLoaded",()=>{
  document.querySelectorAll("[data-source-comparison-selection]").forEach(setupComparisonSelection);
  document.querySelectorAll("[data-source-comparison]").forEach(setupSourceComparison);
});
