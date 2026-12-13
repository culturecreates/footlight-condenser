// Quantify visible saved evidence, not semantic correctness. Keep raw geometry,
// original/compact views and screenshots; agent image inspection is separate.
import {writeFile} from 'node:fs/promises';

function visibleWords(root) {
  let words = 0;
  const region = root.getBoundingClientRect();
  const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
  let node;
  while ((node = walk.nextNode())) {
    const parent = node.parentElement;
    if (!parent || parent.closest('script,style,template') || !parent.checkVisibility({checkVisibilityCSS:true,checkOpacity:true})) continue;
    const text = node.textContent.slice(0,16000);
    for (const match of [...text.matchAll(/\S+/gu)].slice(0,2000)) {
      const range = document.createRange();range.setStart(node,match.index);range.setEnd(node,match.index+match[0].length);
      const r = range.getBoundingClientRect();
      if (!r.width || !r.height || r.top < Math.max(0,region.top)-1 || r.bottom > Math.min(innerHeight,region.bottom)+1 || r.left < Math.max(0,region.left)-1 || r.right > Math.min(innerWidth,region.right)+1) continue;
      let clipped = false;
      for (let ancestor = parent; ancestor && ancestor !== root.parentElement; ancestor = ancestor.parentElement) {
        const s = getComputedStyle(ancestor), a = ancestor.getBoundingClientRect();
        if ((s.overflowY !== 'visible' && (r.top < a.top-1 || r.bottom > a.bottom+1)) || (s.overflowX !== 'visible' && (r.left < a.left-1 || r.right > a.right+1))) { clipped = true;break; }
      }
      if (clipped) continue;
      const hit = document.elementFromPoint((r.left+r.right)/2,(r.top+r.bottom)/2);
      if (hit && (parent.contains(hit) || hit.contains(parent))) words++;
    }
  }
  return words;
}

export async function simultaneousBrowserChecks(fixture,{origin,call,evaluate,wait,assert,record,report}) {
  report.simultaneous=[];
  const inCapture = async expression => {
    const tree=await call('Page.getFrameTree');
    const child=tree.frameTree.childFrames?.[0];assert(child,'Saved capture frame missing');
    const world=await call('Page.createIsolatedWorld',{frameId:child.frame.id,worldName:'simultaneous-review-validation'});
    const result=await call('Runtime.evaluate',{expression,contextId:world.executionContextId,returnByValue:true});
    if(result.exceptionDetails)throw Error(result.exceptionDetails.text);
    return result.result.value;
  };
  const publisher = () => inCapture(`(()=>{const count=${visibleWords.toString()};const nodes=[...document.querySelectorAll('[data-review-match]')];const visible=nodes.filter(n=>count(n)>0||n.tagName==='IMG'&&n.checkVisibility({checkVisibilityCSS:true})&&n.getBoundingClientRect().top>=0&&n.getBoundingClientRect().bottom<=innerHeight);return {viewport:[innerWidth,innerHeight],scroll:scrollY,total_marked_elements:nodes.length,visible_marked_elements:visible.length,visible_statement_ids:[...new Set(visible.flatMap(n=>n.dataset.reviewMatch.split(' ')))],visible_matched_words:visible.reduce((s,n)=>s+count(n),0),correspondence_order:nodes.map(n=>[n.dataset.reviewMatch,n.textContent]),collapsed_sections:document.querySelectorAll('[data-review-collapsed]:not([open])').length,csp:document.querySelector('meta[http-equiv="Content-Security-Policy"]').content,scripts:document.scripts.length};})()`);
  const screenshot=async(name,width,height)=>{
    const shot=await call('Page.captureScreenshot',{format:'png'});await writeFile(`${fixture.screenshot_directory}/${name}.png`,Buffer.from(shot.data,'base64'));
    if(width===3840){
      for(const [label,x] of [['content',0],['publisher',Math.floor(await evaluate(`document.querySelector('.event-review-capture-column').getBoundingClientRect().left`))]]){
        const shot=await call('Page.captureScreenshot',{format:'png',clip:{x,y:0,width:Math.min(1400,width-x),height:1400,scale:1}});
        await writeFile(`${fixture.screenshot_directory}/${name}-${label}.png`,Buffer.from(shot.data,'base64'));
      }
    }
  };
  for(const sample of fixture.simultaneous_cases) for(const [width,height] of [[1920,1080],[3840,2160]]) {
    await call('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
    await call('Emulation.setPageScaleFactor',{pageScaleFactor:1});
    await evaluate(`(()=>{try{sessionStorage.clear();localStorage.removeItem('event-review-visual-layout:v1')}catch{/* Initial about:blank has no storage origin. */}})()`);
    const url=origin+`/websites/${sample.website_id}/event_reviews/visual?webpage_id=${sample.webpage_id}`;
    await call('Page.navigate',{url});
    await wait(`document.querySelector('[data-review-visual-layout]')?.dataset.captureReady==='true'&&document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'`);
    await evaluate(`document.fonts.ready.then(()=>scrollTo(0,0))`);
    const extracted=await evaluate(`(()=>{const count=${visibleWords.toString()},pane=document.querySelector('.event-review-field-stack');return {scroll:scrollY,pane_scroll:pane.scrollTop,zoom:visualViewport.scale,pane_height:pane.clientHeight,groups:[...document.querySelectorAll('[data-primary-group]')].map(n=>({key:n.dataset.primaryGroup,top:n.getBoundingClientRect().top,bottom:n.getBoundingClientRect().bottom,label_bottom:n.querySelector('h2').getBoundingClientRect().bottom,visible_words:count(n),visible_value_words:[...n.querySelectorAll('.event-review-primary-preview,.event-review-schedule')].reduce((sum,v)=>sum+count(v),0),description_words:n.dataset.primaryGroup==='description'?count(n):null})),photo:[...document.querySelectorAll('[data-review-photo]')].map(n=>({decoded:n.complete&&n.naturalWidth>0,height:n.getBoundingClientRect().height,visible:n.checkVisibility({checkVisibilityCSS:true})})),font:Math.min(...[...document.querySelectorAll('[data-primary-group] p,[data-primary-group] h2,[data-primary-group] span')].filter(n=>n.checkVisibility({checkVisibilityCSS:true})).map(n=>parseFloat(getComputedStyle(n).fontSize))),enabled:document.querySelectorAll('[data-review-target]:not([disabled])').length};})()`);
    const compact=await publisher(), name=`${sample.name}-${width}x${height}`;
    await screenshot(`${name}-compact`,width,height);
    report.simultaneous.push({sample:sample.name,width,height,extracted,compact,screenshot:`${name}-compact.png`,manual_screenshot_review:'PENDING'});
    await record(`${name}: compact screenshot and simultaneous-evidence metrics saved`);
    assert(extracted.zoom===1&&extracted.scroll===0&&extracted.pane_scroll===0,'Initial view scaled or scrolled');
    assert(extracted.groups.length===10&&extracted.groups.every(g=>g.top>=0&&g.label_bottom<height),'Principal Property identification regressed');
    assert(extracted.groups.every(g=>g.bottom<=height-14),'Principal preview was clipped below the viewport');
    assert(compact.viewport[1]>=600,'Publisher viewport collapsed instead of using available space');
    assert(extracted.font>=16&&extracted.enabled===0,'Readable font or inspection gate regressed');
    if(sample.name==='complex-bilingual-thumbnail') {
      assert(extracted.photo.some(p=>p.decoded&&p.visible),'Saved thumbnail did not decode');
      if(width===3840)assert(extracted.photo.some(p=>p.height>65),'Large viewport did not expand the available thumbnail');
      assert(await evaluate(`document.querySelector('[data-primary-group="title"] .event-review-language').textContent.includes('FR / EN')`),'Identical bilingual Title split');
      assert(await evaluate(`document.querySelector('[data-primary-group="dates"]').innerText.includes('00:07:03')`),'Exceptional start time concealed');
    }
    assert(await evaluate(`document.querySelector('[data-review-visual-capture]').contentDocument===null`),'Publisher sandbox lost opaque origin');
    await evaluate(`document.querySelector('[data-review-layout-toggle]').click()`);
    await wait(`document.querySelector('[data-review-visual-layout]').dataset.captureReady==='true'&&document.querySelector('[data-review-visual-layout]').dataset.previewMode==='original'`);
    const original=await publisher();report.simultaneous.at(-1).original=original;
    await screenshot(`${name}-original`,width,height);
    assert(JSON.stringify(original.correspondence_order)===JSON.stringify(compact.correspondence_order),'Compact mode changed matched content or document order');
    assert(compact.csp===original.csp&&compact.scripts===0&&original.scripts===0,'Projection security changed');
    assert(compact.visible_marked_elements>=original.visible_marked_elements,'Compact preview concealed visible matched evidence');
    await inCapture('scrollTo(0,document.body.scrollHeight)');
    assert(await evaluate(`scrollY===0&&document.querySelector('.event-review-field-stack').scrollTop===0`),'Publisher scroll moved extracted content');
    await evaluate(`document.querySelector('[data-review-layout-toggle]').click()`);
    await wait(`document.querySelector('[data-review-visual-layout]').dataset.captureReady==='true'&&document.querySelector('[data-review-visual-layout]').dataset.previewMode==='compact'`);
    const scrollProof=await inCapture(`(()=>{scrollTo(0,document.scrollingElement.scrollHeight);return {scroll:scrollY,document_height:document.scrollingElement.scrollHeight,viewport_height:innerHeight}})()`);
    report.simultaneous.at(-1).publisher_scroll=scrollProof;
    if(scrollProof.document_height>scrollProof.viewport_height+16)assert(scrollProof.scroll>0,'Compact publisher pane cannot independently scroll');
    assert(await evaluate(`scrollY===0&&document.querySelector('.event-review-field-stack').scrollTop===0`),'Compact publisher scroll moved extracted content');
    const scrollOwners=()=>inCapture(`(()=>{const nodes=[document.scrollingElement,...document.querySelectorAll('body *')];return nodes.filter(n=>n.clientHeight>80&&n.scrollHeight>n.clientHeight+16).map(n=>({tag:n.tagName,id:n.id,class:n.className,top:n.scrollTop,height:n.clientHeight,content_height:n.scrollHeight,overflow:getComputedStyle(n).overflowY}));})()`);
    await inCapture(`(()=>{scrollTo(0,0);for(const n of document.querySelectorAll('body *'))if(n.scrollTop)n.scrollTop=0;})()`);
    const wheelPoint=await evaluate(`(()=>{const r=document.querySelector('[data-review-visual-capture]').getBoundingClientRect();return {x:r.left+r.width/2,y:r.top+Math.min(r.height/2,400)}})()`);
    const ownersBefore=await scrollOwners();
    await call('Input.dispatchMouseEvent',{type:'mouseMoved',...wheelPoint});
    await call('Input.dispatchMouseEvent',{type:'mouseWheel',...wheelPoint,deltaX:0,deltaY:600});
    await new Promise(resolve=>setTimeout(resolve,250));
    const ownersAfter=await scrollOwners();
    report.simultaneous.at(-1).wheel_scroll={before:ownersBefore,after:ownersAfter,progressed:ownersAfter.some(n=>n.top>0)};
    assert(await evaluate(`scrollY===0&&document.querySelector('.event-review-field-stack').scrollTop===0`),'Wheel scroll escaped the publisher pane');
    if(ownersBefore.some(n=>['auto','scroll','overlay'].includes(n.overflow)))assert(ownersAfter.some(n=>n.top>0),'Native publisher wheel scroll failed');
    // Exercise actual pointer resizing and a persisted reload, not just CSS.
    const divider=await evaluate(`(()=>{const r=document.querySelector('[data-review-divider]').getBoundingClientRect(),l=document.querySelector('[data-review-visual-layout]').getBoundingClientRect();return{x:r.x+r.width/2,y:r.y+50,to:l.x+l.width*.48}})()`);
    await call('Input.dispatchMouseEvent',{type:'mousePressed',x:divider.x,y:divider.y,button:'left',clickCount:1});
    await call('Input.dispatchMouseEvent',{type:'mouseMoved',x:divider.to,y:divider.y,button:'left',buttons:1});
    await call('Input.dispatchMouseEvent',{type:'mouseReleased',x:divider.to,y:divider.y,button:'left',clickCount:1});
    const stored=await evaluate(`JSON.parse(localStorage.getItem('event-review-visual-layout:v1'))`);
    assert(stored&&Math.abs(stored.share-48)<2,'Pointer divider preference not saved');
    await call('Page.navigate',{url});
    await wait(`document.querySelector('[data-review-visual-layout]')?.dataset.captureReady==='true'`);
    assert(await evaluate(`Math.abs(Number(document.querySelector('[data-review-divider]').getAttribute('aria-valuenow'))-48)<2`),'Pane preference not restored');
    await evaluate(`(()=>{const d=document.querySelector('[data-review-divider]');d.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowLeft',bubbles:true}));})()`);
    assert(await evaluate(`Math.abs(Number(document.querySelector('[data-review-divider]').getAttribute('aria-valuenow'))-46)<2`),'Keyboard divider did not adjust');
    await record(`${name}: original switch, correspondence/order/security preservation, independent scroll and persisted pointer/keyboard divider PASS`);
  }
  report.qualification='Visible-word metrics are bounded geometric proxies, not semantic precision or a human efficiency study. Actual screenshot inspection required separately.';
}
