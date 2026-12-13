// Screenshots are mandatory evidence; geometric checks alone do not qualify R17.3.
import {writeFile} from 'node:fs/promises';
export async function aboveFoldBrowserChecks(fixture,{origin,call,evaluate,wait,assert,record,report}){
  report.above_fold=[];
  for(const sample of fixture.above_fold_cases){
    for(const [width,height] of [[1920,1080],[3840,2160]]){
      await call('Emulation.setDeviceMetricsOverride',{width,height,deviceScaleFactor:1,mobile:false});
      await call('Emulation.setPageScaleFactor',{pageScaleFactor:1});
      await evaluate(`(()=>{try{sessionStorage.clear()}catch{}})()`);
      await call('Page.navigate',{url:origin+`/websites/${sample.website_id}/event_reviews/visual?webpage_id=${sample.webpage_id}`});
      await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'&&document.querySelectorAll('[data-primary-group]').length===10`);
      await evaluate(`document.fonts.ready.then(()=>{scrollTo(0,0);document.querySelector('.event-review-field-stack').scrollTop=0;})`);
      const layout=await evaluate(`(()=>{const pane=document.querySelector('.event-review-field-stack');return {viewport:{width:innerWidth,height:innerHeight,scale:visualViewport.scale},scroll:{x:scrollX,y:scrollY,pane:pane.scrollTop},groups:[...document.querySelectorAll('[data-primary-group]')].map(node=>{const r=node.getBoundingClientRect(),h=node.querySelector('h2'),hr=h.getBoundingClientRect();return {key:node.dataset.primaryGroup,label:h.innerText,top:r.top,bottom:r.bottom,labelBottom:hr.bottom,font:getComputedStyle(h).fontSize,visible:h.checkVisibility({checkVisibilityCSS:true})};}),photo:[...document.querySelectorAll('[data-review-photo]')].map(img=>({loaded:img.complete&&img.naturalWidth>0,hidden:img.hidden})),minimumContentFont:Math.min(...[...document.querySelectorAll('[data-primary-group] h2,[data-primary-group] p,[data-primary-group] span,[data-primary-group] summary')].filter(n=>n.checkVisibility({checkVisibilityCSS:true})).map(n=>parseFloat(getComputedStyle(n).fontSize))),enabled:document.querySelectorAll('[data-review-target]:not([disabled])').length};})()`);
      const name=`${sample.name}-${width}x${height}`;
      const shot=await call('Page.captureScreenshot',{format:'png'});
      await writeFile(`${fixture.screenshot_directory}/${name}.png`,Buffer.from(shot.data,'base64'));
      if(width===3840){const crop=await call('Page.captureScreenshot',{format:'png',clip:{x:0,y:0,width:1280,height:Math.min(height,1200),scale:1}});await writeFile(`${fixture.screenshot_directory}/${name}-detail.png`,Buffer.from(crop.data,'base64'));}
      report.above_fold.push({sample:sample.name,width,height,...layout,screenshot:`${name}.png`,manual_screenshot_review:'PENDING'});
      await record(`${name}: initial screenshot captured before interaction`);
      assert(layout.viewport.scale===1&&layout.scroll.y===0&&layout.scroll.pane===0,'Initial view was scaled or scrolled');
      assert(layout.groups.every(group=>group.visible&&group.top>=0&&group.labelBottom<height),'Principal Property identification requires scrolling');
      assert(layout.groups.every(group=>parseFloat(group.font)>=16),'Primary labels were reduced below comfortable baseline');
      assert(layout.minimumContentFont>=16,'Primary content text fell below 16px');
      if(sample.name==='complex-bilingual-thumbnail') {
        assert(layout.photo.some(photo=>photo.loaded&&!photo.hidden),'Available saved image did not render as a thumbnail');
        assert(await evaluate(`document.querySelector('[data-primary-group="title"] .event-review-language').textContent.includes('FR / EN')`),'Identical bilingual Title did not combine');
      }
      assert(layout.enabled===0,'Clamped previews silently enabled assessment');
      // All full content remains accessible; only opened fields may enter a batch.
      const description=await evaluate(`(()=>{const d=document.querySelector('[data-primary-group="description"] [data-review-value-details]');if(!d)return false;d.open=true;return true;})()`);
      if(description){
        await wait(`document.querySelectorAll('[data-primary-group="description"] [data-review-target]:not([disabled])').length>0`);
        assert(await evaluate(`document.querySelectorAll('[data-review-target]:not([disabled])').length===document.querySelectorAll('[data-primary-group="description"] [data-review-target]').length`),'Opening Description enables unrelated fields');
        await evaluate(`document.querySelector('[data-review-select-inspected]').click()`);
        assert(await evaluate(`document.querySelectorAll('[data-review-target]:checked').length===document.querySelectorAll('[data-primary-group="description"] [data-review-target]').length`),'Inspected-only batch scope changed');
        await evaluate(`document.querySelector('[data-review-clear]').click()`);
      }
      await record(`${name}: 10 visible principal labels, normal zoom, readable labels and full-value inspection gate`);
    }
  }
  report.qualification='Automated geometry and screenshots executed. Acceptance also requires separately recorded actual screenshot inspection; this harness does not replace it.';
}
