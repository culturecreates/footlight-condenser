// Real saved captures, no writes or publisher requests. Uses the shared CDP harness.
export async function hybridBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record, report }) {
  for (const sample of fixture.hybrid_cases) {
    await call('Page.navigate', {url:origin+`/websites/${sample.website_id}/event_reviews/visual?webpage_id=${sample.webpage_id}`});
    await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true' && !!document.querySelector('[data-review-visual-capture]')`);
    assert(await evaluate(`document.body.innerText.includes('Shown capture: fr')`), 'Shared values left the default-language representation');
    assert(await evaluate(`document.querySelector('[data-review-metadata] > summary')?.textContent.trim()==='Metadata'`), 'Metadata label missing');
    assert(await evaluate(`!document.querySelector('[data-review-metadata]').open && document.querySelector('[data-review-metadata]').getBoundingClientRect().height<=48`), 'Metadata is not a thin collapsed rectangle');
    assert(await evaluate(`document.querySelectorAll('article[data-visual-field] details:not([open])').length>0`), 'Intermediate correspondence diagnostics are not collapsed');
    assert(await evaluate(`document.querySelector('[data-review-visual-capture]').contentDocument===null`), 'Publisher capture lost opaque sandbox');
    const tree=await call('Page.getFrameTree');
    const world=await call('Page.createIsolatedWorld',{frameId:tree.frameTree.childFrames[0].frame.id,worldName:'hybrid-review-qa'});
    const inner=async expression=>(await call('Runtime.evaluate',{expression,contextId:world.executionContextId,returnByValue:true})).result.value;
    assert(await inner(`document.querySelectorAll('script,iframe,link,base,[href],[onclick],[onload]').length`)===0,'Active publisher content remains');
    const colors=await evaluate(`[...document.querySelectorAll('[data-visual-field]')].map(node=>getComputedStyle(node).borderTopColor)`);
    const nodes=await inner(`[...document.querySelectorAll('[style*="outline:3px solid"]')].map(node=>({color:getComputedStyle(node).outlineColor,label:node.title,visible:node.checkVisibility({checkOpacity:true,checkVisibilityCSS:true})}))`);
    assert(nodes.every(node=>colors.includes(node.color)),'Property colors do not match correspondence outlines');
    assert(nodes.every(node=>/Direct input|Corroborating visible/.test(node.label)),'An uncertain or unfiltered input acquired an outline');
    report.hybrid_cases ||= [];
    report.hybrid_cases.push({site:sample.seedurl,outlined:nodes.length,browser_visible:nodes.filter(node=>node.visible).length,metadata_height:await evaluate(`document.querySelector('[data-review-metadata]').getBoundingClientRect().height`)});
    await evaluate(`document.querySelector('a[href^="#event-review-metadata-"]').click()`);
    assert(await evaluate(`document.querySelector('[data-review-metadata]').open`),'One-click metadata reference did not disclose its evidence');
    await evaluate(`document.querySelector('[data-review-metadata]').open=false`);
    await record(sample.seedurl+': thin Metadata rectangle, one-click disclosure, explicit correspondence kinds, matching colors and inert default-language capture');
    const visibleText=await inner(`(()=>{const node=[...document.querySelectorAll('[style*="outline:3px solid"]')].find(node=>node.textContent.trim().length>40&&node.checkVisibility({checkOpacity:true,checkVisibilityCSS:true}));if(!node)return false;window.__qaCorrespondenceNode=node;node.scrollIntoView({block:'center'});return true;})()`);
    await evaluate(`document.querySelector('.event-review-capture-column').scrollIntoView({block:'start'})`);
    report.hybrid_cases.at(-1).readable_text_correspondence=visibleText;
    await call('Page.getLayoutMetrics');
    report.hybrid_cases.at(-1).render_diagnostics=await inner(`(()=>{const n=window.__qaCorrespondenceNode;if(!n)return null;const r=n.getBoundingClientRect();const x=Math.min(innerWidth-1,Math.max(0,r.left+r.width/2));const y=Math.min(innerHeight-1,Math.max(0,r.top+r.height/2));const hit=document.elementFromPoint(x,y);return {text:n.textContent.trim().slice(0,120),rect:{x:r.x,y:r.y,width:r.width,height:r.height},viewport:{width:innerWidth,height:innerHeight},scroll:{y:scrollY,height:document.documentElement.scrollHeight},hit:{tag:hit?.tagName,cls:hit?.className,belongsToCorrespondence:!!hit&&(hit===n||n.contains(hit))},ancestors:[n,...function*(n){while(n.parentElement){n=n.parentElement;yield n;}}(n)].slice(0,12).map(a=>{const s=getComputedStyle(a);return {tag:a.tagName,cls:a.className,display:s.display,opacity:s.opacity,overflow:s.overflow,position:s.position,transform:s.transform,clip:s.clipPath,height:a.getBoundingClientRect().height};})};})()`);

    assert(report.hybrid_cases.at(-1).render_diagnostics?.hit.belongsToCorrespondence, 'Matched text remains obscured by saved publisher UI');
    if (sample.seedurl==='dansedanse-ca') await call('Page.captureScreenshot',{format:'png'}).then(result=>import('node:fs/promises').then(fs=>fs.writeFile(fixture.hybrid_screenshot,Buffer.from(result.data,'base64'))));
  }
}
