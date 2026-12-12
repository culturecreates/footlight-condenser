// Consumes a pinned real-data manifest through the existing browser harness.
// No assessment writes, refresh, discovery or remote browser requests.
export async function realBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record, report, screenshot, checkpoint }) {
  report.real_cases = [];
  for (const site of fixture.real_cases) {
    const url = origin + `/websites/${site.website_id}/event_reviews?cohort=all&per_page=50`;
    await call('Page.navigate', { url });
    await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound === 'true'`);
    assert(await evaluate(`document.body.innerText.includes(${JSON.stringify(site.logical_identities + ' Event identities')})`), 'Real logical identity count mismatch: ' + site.seedurl);
    assert(await evaluate(`document.querySelectorAll('[data-review-target]:not([disabled])').length`) === 0, 'Uninspected real values were enabled');
    await record(site.seedurl + ': canonical identity census and inspected-only selection');
    // Compare a live recalculated Health population, not a stale receipt count.
    await call('Page.navigate', { url: origin + `/websites/${site.website_id}/health?population=current_requirements` });
    await wait(`!!document.querySelector('[data-population-count]')`);
    const count = await evaluate(`parseInt(document.querySelector('[data-population-count]').textContent, 10)`);
    assert(Number.isFinite(count), 'Health count could not be read');
    const handoff = await evaluate(`document.querySelector('#health-affected-population a[href*="event_reviews"]')?.href`);
    assert(handoff, 'Health content investigation link missing');
    await call('Page.navigate', { url: handoff });
    await wait(`!!document.querySelector('section[aria-label="Originating Health population"]')`);
    assert(await evaluate(`document.body.innerText.includes(${JSON.stringify(count + ' Event identities')})`), 'Health and review populations differ');
    assert(await evaluate(`!![...document.querySelectorAll('a')].find(link=>link.textContent==='Return to originating Health population')`), 'Health return context lost');
    await record(site.seedurl + ': exact current-requirement Health handoff, including empty scope');
    for (const item of site.sample) {
      const started = Date.now();
      await call('Page.navigate', { url: origin + `/websites/${site.website_id}/event_reviews/visual?webpage_id=${item.pages[0]}&cohort=all&per_page=50` });
      if (item.visual.status === 'INCONCLUSIVE') {
        await wait(`document.body?.innerText.includes(${JSON.stringify(item.visual.reason)})`);
        assert(await evaluate(`document.querySelectorAll('[data-review-visual-capture]').length`) === 0, 'Unavailable evidence became a visual success');
        report.real_cases.push({ identity: item.identity, status: 'INCONCLUSIVE', reason: item.visual.reason });
        await checkpoint();
        continue;
      }
      await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound === 'true' && !!document.querySelector('[data-review-visual-capture]')`);
      assert(await evaluate(`document.body.innerText.includes('Shown capture: fr')`), 'Real default-language capture was not selected');
      assert(await evaluate(`document.querySelectorAll('[data-visual-field]').length`) === item.visual.fields, 'Real effective-field count mismatch');
      assert(await evaluate(`document.querySelector('[data-review-visual-capture]').contentDocument === null`), 'Real capture sandbox is parent-accessible');
      if (item.visual.metadata > 0) assert(await evaluate(`(()=>{const panel=document.querySelector('[data-review-metadata]');return !!panel&&panel.getBoundingClientRect().height>0&&getComputedStyle(panel).visibility==='visible';})()`), 'Tool metadata is hidden by publisher styles');
      const tree = await call('Page.getFrameTree');
      const world = await call('Page.createIsolatedWorld', { frameId: tree.frameTree.childFrames[0].frame.id, worldName: 'real-review-validation' });
      const inner = async expression => (await call('Runtime.evaluate', { expression, contextId: world.executionContextId, returnByValue: true })).result.value;
      const colors = await evaluate(`[...document.querySelectorAll('[data-visual-field]')].map(node=>getComputedStyle(node).borderTopColor)`);
      const outlineColors = await inner(`[...document.querySelectorAll('[style*="outline:3px solid"]')].map(node=>getComputedStyle(node).outlineColor)`);
      assert(outlineColors.every(color=>colors.includes(color)), 'Real mapped colors differ');
      assert(await inner(`document.querySelectorAll('script,iframe,link,base,[href],[onclick],[onload]').length`) === 0, 'Active publisher elements remain');
      assert(await inner(`[...document.querySelectorAll('[style*="outline:3px solid"]')].every(node=>getComputedStyle(node).outlineWidth==='3px')`), 'Real outlines are not rendered');
      const visibility = await inner(`(()=>{const nodes=[...document.querySelectorAll('[style*="outline:3px solid"]')];return {visible:nodes.filter(node=>node.checkVisibility({checkOpacity:true,checkVisibilityCSS:true})&&node.getBoundingClientRect().width>0&&node.getBoundingClientRect().height>0).length,total:nodes.length};})()`);
      report.real_cases.push({ identity: item.identity, status: 'PASS_RENDERING', fields: item.visual.fields, outlined_elements: outlineColors.length, browser_visible_outlines: visibility.visible, hidden_by_saved_layout: visibility.total-visibility.visible,
        qualification: 'Structural outlines are not proof that saved publisher CSS exposes every matched input; metadata and input excerpts remain available.', metadata_matches: item.visual.metadata, milliseconds: Date.now()-started });
      await checkpoint();
      if (site.seedurl === 'dansedanse-ca' && item === site.sample[0]) {
        await evaluate(`document.querySelector('[data-review-visual-capture]').scrollIntoView({block:'start'})`);
        await inner(`document.querySelector('[style*="outline:3px solid"]')?.scrollIntoView({block:'center'})`);
        await screenshot('danse-default');
        const english = await evaluate(`[...document.querySelectorAll('nav[aria-label="Captured Event languages"] a')].find(link=>link.textContent.includes('en'))?.href`);
        assert(english, 'Real English counterpart link missing');
        await call('Page.navigate', { url: english });
        await wait(`document.body?.innerText.includes('Shown capture: en') && !!document.querySelector('[data-review-visual-capture]')`);
        const enTree = await call('Page.getFrameTree');
        const enWorld = await call('Page.createIsolatedWorld', { frameId: enTree.frameTree.childFrames[0].frame.id, worldName: 'real-review-en' });
        const shared = (await call('Runtime.evaluate', { expression: `document.querySelectorAll('[title*=" · Shared · Source"]').length`, contextId: enWorld.executionContextId, returnByValue: true })).result.value;
        assert(shared === 0, 'Shared real fields incorrectly mapped on English');
        await record('Danse Danse: optional English capture retains only its own language mappings');
      } else if (site.seedurl === 'placedesarts-com' && item === site.sample[0]) {
        await evaluate(`document.querySelector('[data-review-visual-capture]').scrollIntoView({block:'start'})`);
        await inner(`document.querySelector('[style*="outline:3px solid"]')?.scrollIntoView({block:'center'})`);
        await screenshot('pda-default');
      }
    }
    for (const width of [3840, 540]) {
      await call('Emulation.setDeviceMetricsOverride', { width, height: width === 3840 ? 2160 : 900, deviceScaleFactor: 1, mobile: false });
      assert(await evaluate(`document.documentElement.scrollWidth <= innerWidth + 2`), 'Real capture page overflow at width ' + width);
    }
    await call('Emulation.setDeviceMetricsOverride', { width: 1580, height: 1080, deviceScaleFactor: 1, mobile: false });
    await record(site.seedurl + ': real saved capture safety, matching colors and 4K/narrow layout');
  }
}
