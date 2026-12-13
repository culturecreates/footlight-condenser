// Saved real Danse grid only; no assessment or technical operation is submitted.
export async function signalBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record }) {
  const url = origin + `/websites/${fixture.website_id}/event_reviews?cohort=all`;
  await call('Page.navigate', { url });
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'`);
  assert(await evaluate(`document.querySelectorAll('tr[data-review-identity]').length`)===8, 'Danse identity population changed');
  assert(await evaluate(`!document.body.innerText.includes('attention signals')`), 'Combined attention score returned');
  assert(await evaluate(`document.querySelector('[data-review-signal-summary]').innerText.includes('Statistical anomalies: 1 Events')`), 'Statistical population differs from saved-data verification');
  assert(await evaluate(`document.querySelector('[data-review-signal-summary]').innerText.includes('Operational: 0 Events')`), 'Unexpected canonical publication defect');
  assert(await evaluate(`!document.querySelector('.event-review-source-observations').open && document.querySelector('.event-review-source-observations summary').innerText.includes('19')`), 'Optional Source observations dominate normal review');
  assert(await evaluate(`document.querySelectorAll('thead th').length`)===5, 'Overview repeats Title as a second column');
  assert(await evaluate(`document.querySelectorAll('th[scope=row] strong').length`)===8, 'Identical translated titles not collapsed');
  assert(await evaluate(`document.querySelectorAll('[data-review-target]:not([disabled])').length`)===0, 'Uninspected evidence became selectable');
  await record('Eight Danse identities: independent signal categories, one anomaly, optional Source observations collapsed and titles deduplicated');
  const dateLink = await evaluate(`document.querySelector('tbody td a[data-review-evidence]').dataset.reviewEvidence`);
  await evaluate(`document.querySelector('tbody td a[data-review-evidence]').click()`);
  await wait(`!document.querySelector('[data-review-target="${dateLink}"]').disabled`);
  assert(await evaluate(`document.querySelector('[data-review-inspector-content]').innerText.includes('Captured publisher evidence')`), 'Value did not directly open evidence');
  await evaluate(`document.querySelector('[data-review-close]').click(); document.querySelector('[data-review-select-inspected]').click()`);
  assert(await evaluate(`document.querySelector('[data-review-selected-count]').textContent`)==='1 field values selected', 'Direct inspection expanded batch scope');
  await record('Direct saved-value inspection enables exactly that field; all other field and language targets remain unselected');
  const propertyId = await evaluate(`[...document.querySelector('select[name=property_id]').options].find(option=>option.text.includes(' · Dates ')).value`);
  await call('Page.navigate', { url: url + '&property_id=' + propertyId });
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound==='true'`);
  await evaluate(`document.querySelector('th[scope=row] a[data-review-evidence]').click()`);
  await wait(`document.querySelector('[data-review-inspector-content]').innerText.includes('Selected saved value')`);
  assert(await evaluate(`document.querySelectorAll('[data-review-target]:not([disabled])').length`)===0, 'Title context expanded Dates batch scope');
  assert(await evaluate(`document.querySelector('[data-review-next]').disabled`), 'Next escaped the current assessable Property');
  await record('Contextual Title remains inspectable in Dates focus without acquiring a Title assessment token or escaping batch scope');
  await evaluate(`document.querySelector('[data-review-close]').click()`);
  for (const width of [1580,3840,540]) {
    await call('Emulation.setDeviceMetricsOverride',{width,height:1080,deviceScaleFactor:1,mobile:false});
    assert(await evaluate(`document.documentElement.scrollWidth<=innerWidth+2`), 'Grid produces page-wide overflow at width '+width);
  }
  await record('Real grid retains bounded horizontal scrolling at desktop, 4K and narrow widths');
}
