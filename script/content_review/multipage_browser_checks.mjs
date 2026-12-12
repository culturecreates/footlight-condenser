// Uses the same Chromium/CDP sandbox and network-denial harness as real evidence.
export async function multipageBrowserChecks(fixture, {origin, call, evaluate, wait, assert, record}) {
  const c=fixture.multipage_case;
  const base=`/websites/${c.website_id}/event_reviews/visual?webpage_id=${c.webpage_id}`;
  await call('Page.navigate',{url:origin+base});
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'`);
  assert(await evaluate(`document.querySelectorAll('[data-review-additional-input]').length`)===4,'Both fields must expose two authenticated additional inputs');
  const primary=await call('Page.getFrameTree');
  const world=await call('Page.createIsolatedWorld',{frameId:primary.frameTree.childFrames[0].frame.id,worldName:'main-no-remote-mapping'});
  assert((await call('Runtime.evaluate',{expression:`document.querySelectorAll('[style*="outline:"]').length`,contextId:world.executionContextId,returnByValue:true})).result.value===0,'Remote Price must not highlight coincidental main-page price');
  await record('Main capture holds remote-field mappings; recorded inputs available by field');
  for(const index of [0,1]){
    await call('Page.navigate',{url:origin+base+`&input_statement_id=${c.price_id}&dependency=${index}`});
    await wait(`document.querySelector('[data-review-visual-capture]') && document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'`);
    assert(await evaluate(`document.body.innerText.includes('Corroborating document')`),'Dependency confidence missing');
    assert(await evaluate(`document.querySelectorAll('article[data-visual-field]').length===1`),'Other fields must not acquire this document context');
    assert(await evaluate(`document.querySelector('[data-review-visual-capture]').contentDocument===null`),'Opaque sandbox lost');
    const tree=await call('Page.getFrameTree');
    const w=await call('Page.createIsolatedWorld',{frameId:tree.frameTree.childFrames[0].frame.id,worldName:'recorded-additional-'+index});
    const inner=async expression=>(await call('Runtime.evaluate',{expression,contextId:w.executionContextId,returnByValue:true})).result.value;
    assert(await inner(`document.querySelectorAll('script,[href],[src]').length`)===0,'Saved input executes or navigates');
    const nodes=await inner(`[...document.querySelectorAll('[style*="outline:3px solid"]')].map(n=>({text:n.textContent,label:n.title,color:getComputedStyle(n).outlineColor}))`);
    assert(nodes.length===1&&nodes[0].text==='32,00 $'&&nodes[0].label.includes('Corroborating dependency'),'Unrelated price or false direct-input highlight');
    assert(nodes[0].color===await evaluate(`getComputedStyle(document.querySelector('article[data-visual-field]')).borderTopColor`),'Colors diverged across documents');
    await record(`Recorded additional input ${index+1}: one retained Price corroboration, unrelated Price hidden, explicit confidence and inert sandbox`);
  }
  await call('Page.navigate',{url:origin+base+`&input_statement_id=${c.type_id}&dependency=1`});
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'`);
  const tree=await call('Page.getFrameTree');
  const w=await call('Page.createIsolatedWorld',{frameId:tree.frameTree.childFrames[0].frame.id,worldName:'removed-category'});
  assert((await call('Runtime.evaluate',{expression:`document.querySelectorAll('[style*="outline:"]').length`,contextId:w.executionContextId,returnByValue:true})).result.value===0,'Removed category manufactured a visual result');
  assert(await evaluate(`document.body.innerText.includes('No retained-value correspondence established')`),'Absent category is not explicit');
  await record('Removed ticket category with nested-empty saved value: no invented correspondence despite updated technical status');
}
