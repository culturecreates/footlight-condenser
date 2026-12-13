// Actual browser workflow on a disposable fixture; blocks every external request.
// BROWSER_EXECUTABLE or QA_CHROMIUM_MODULE selects an already installed browser.
import { spawn } from 'node:child_process';
import { mkdtemp, readFile, writeFile, rm } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import path from 'node:path';
import { pathToFileURL } from 'node:url';

const fixture = JSON.parse(await readFile(process.env.EVENT_REVIEW_FIXTURE, 'utf8'));
const origin = process.env.EVENT_REVIEW_ORIGIN || 'http://127.0.0.1:4310';
if (!/^http:\/\/127\.0\.0\.1:\d+$/.test(origin)) throw Error('Local disposable acceptance only');
const module = process.env.QA_CHROMIUM_MODULE ? (await import(pathToFileURL(process.env.QA_CHROMIUM_MODULE))).default : null;
// Some serverless browser bundles disable web security by default. That would
// invalidate an iframe-origin test; never carry that flag into qualification.
const installedArgs = (module?.args || []).filter(argument => argument !== '--disable-web-security');
const profile = await mkdtemp(path.join(tmpdir(), 'event-review-browser-'));
const browser = spawn(module ? await module.executablePath() : process.env.BROWSER_EXECUTABLE || 'chromium',
  [...installedArgs, '--headless', '--no-sandbox', '--disable-gpu', '--disable-dev-shm-usage', '--disable-background-networking',
    '--no-first-run', '--remote-debugging-port=0', '--user-data-dir=' + profile, 'about:blank'], { stdio: 'ignore' });
let socket, serial = 0;
const pending = new Map();
const call = (method, params = {}) => new Promise((resolve, reject) => { const id = ++serial; pending.set(id, { resolve, reject }); socket.send(JSON.stringify({ id, method, params })); });
const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
const assert = (condition, message) => { if (!condition) throw Error(message); };
const timeout = setTimeout(() => { browser.kill('SIGTERM'); process.exitCode = 1; }, fixture.real_cases || fixture.above_fold_cases || fixture.simultaneous_cases ? 300000 : 90000);
const report = { source: fixture.source, source_tree: fixture.source_tree, working_tree_clean: fixture.working_tree_clean,
  fixture: fixture.fixture, started_at: new Date().toISOString(), web_security_enabled: true, checks: [], blocked_external: 0 };
const saveReport = async () => {
  if (process.env.EVENT_REVIEW_BROWSER_REPORT) await writeFile(process.env.EVENT_REVIEW_BROWSER_REPORT, JSON.stringify(report, null, 2));
};
const record = async message => { report.checks.push(message); await saveReport(); };
try {
  let port;
  for (let i = 0; i < 100; i++) { try { port = (await readFile(path.join(profile, 'DevToolsActivePort'), 'utf8')).split('\n')[0]; break; } catch { await delay(100); } }
  assert(port, 'Browser did not start');
  const pages = await (await fetch('http://127.0.0.1:' + port + '/json/list')).json();
  socket = new WebSocket(pages.find(page => page.type === 'page').webSocketDebuggerUrl);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  socket.onmessage = async event => {
    const message = JSON.parse(event.data);
    if (message.id && pending.has(message.id)) {
      const waiter = pending.get(message.id); pending.delete(message.id);
      message.error ? waiter.reject(Error(message.error.message)) : waiter.resolve(message.result);
    } else if (message.method === 'Fetch.requestPaused') {
      const request = message.params;
      if (request.request.url.startsWith(origin + '/') || request.request.url.startsWith('data:')) await call('Fetch.continueRequest', { requestId: request.requestId });
      else { report.blocked_external++; await call('Fetch.failRequest', { requestId: request.requestId, errorReason: 'BlockedByClient' }); }
    }
  };
  await call('Page.enable'); await call('Runtime.enable');
  report.browser = await call('Browser.getVersion');
  await call('Fetch.enable', { patterns: [{ urlPattern: '*', requestStage: 'Request' }] });
  await call('Emulation.setDeviceMetricsOverride', { width: 1580, height: 1080, deviceScaleFactor: 1, mobile: false });
  const evaluate = async expression => {
    const result = await call('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    if (result.exceptionDetails) throw Error(result.exceptionDetails.text);
    return result.result.value;
  };
  const wait = async expression => {
    let last;
    for (let i = 0; i < 150; i++) {
      try { if (await evaluate(expression)) return; } catch (error) { last = error.message; }
      await delay(100);
    }
    throw Error('Wait failed: ' + expression + (last ? ' — ' + last : ''));
  };
  if (fixture.simultaneous_cases) {
    const { simultaneousBrowserChecks } = await import('../content_review/simultaneous_browser_checks.mjs');
    await simultaneousBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record, report });
  } else if (fixture.above_fold_cases) {
    const { aboveFoldBrowserChecks } = await import('../content_review/above_fold_browser_checks.mjs');
    await aboveFoldBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record, report });
  } else if (fixture.multipage_case) {
    const { multipageBrowserChecks } = await import('../content_review/multipage_browser_checks.mjs');
    await multipageBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record });
  } else if (fixture.hybrid_cases) {
    const { hybridBrowserChecks } = await import('../content_review/r17_browser_checks.mjs');
    await hybridBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record, report });
  } else if (fixture.signal_case) {
    const { signalBrowserChecks } = await import('../content_review/r16_browser_checks.mjs');
    await signalBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record });
    if (process.env.EVENT_REVIEW_SCREENSHOT) {
      await call('Emulation.setDeviceMetricsOverride', { width: 1580, height: 1080, deviceScaleFactor: 1, mobile: false });
      const captured = await call('Page.captureScreenshot', { format: 'png' });
      await writeFile(process.env.EVENT_REVIEW_SCREENSHOT, Buffer.from(captured.data, 'base64'));
    }
  } else if (fixture.real_cases) {
    const { realBrowserChecks } = await import('../content_review/real_browser_checks.mjs');
    const screenshot = async name => {
      if (!process.env.EVENT_REVIEW_SCREENSHOT) return;
      const captured = await call('Page.captureScreenshot', { format: 'png' });
      await writeFile(process.env.EVENT_REVIEW_SCREENSHOT.replace(/\.png$/, '-' + name + '.png'), Buffer.from(captured.data, 'base64'));
    };
    await realBrowserChecks(fixture, { origin, call, evaluate, wait, assert, record, report, screenshot, checkpoint: saveReport });
  } else {
  const url = origin + `/websites/${fixture.website_id}/event_reviews?property_id=${fixture.date_property_id}`;
  await call('Page.navigate', { url });
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound === 'true'`);
  assert(await evaluate(`document.querySelectorAll('tr[data-review-identity]').length`) === 14, 'Logical Event grouping failed');
  assert(await evaluate(`document.querySelectorAll('[data-review-target]:not([disabled])').length`) === 0, 'Uninspected values selectable');
  assert(await evaluate(`!!document.querySelector('.table-density-switch')`), 'Shared density gear missing');
  await record('14 logical Events from 28 bilingual pages; selection disabled until comparison; shared density');
  const rejected = await evaluate(`(async()=>{const response=await fetch(location.pathname,{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:'verdict=inconclusive'});return response.status;})()`);
  assert(rejected === 422, 'Missing CSRF token was not rejected');
  await record('Browser POST without CSRF token rejected before assessment');
  await evaluate(`document.querySelector('[data-review-evidence="${fixture.targets[0]}"]').click()`);
  await wait(`!document.querySelector('[data-review-target="${fixture.targets[0]}"]').disabled`);
  assert(await evaluate(`document.querySelector('[data-review-inspector-content]').innerText.includes('Recorded final URL')`), 'Capture provenance missing');
  assert(await evaluate(`document.querySelectorAll('[data-review-inspector] iframe, [data-review-inspector] img, [data-review-inspector] script').length`) === 0, 'Publisher assets executed');
  await evaluate(`document.querySelector('[data-review-close]').click(); document.querySelector('[data-review-select-inspected]').click()`);
  assert(await evaluate(`document.querySelector('[data-review-selected-count]').textContent`) === '1 field values selected', 'Bulk scope included unseen values');
  await record('Inspector provenance and inert capture; explicit inspected-only field selection');
  await evaluate(`document.querySelector('[data-review-clear]').click(); document.querySelector('[data-review-evidence="${fixture.targets[0]}"]').click()`);
  await wait(`!document.querySelector('[data-review-next]').disabled`);
  const followingId = await evaluate(`(()=>{const ids=[...new Set([...document.querySelectorAll('[data-review-evidence]')].map(link=>link.dataset.reviewEvidence).filter(id=>document.querySelector('[data-review-target="'+id+'"]')))];const index=ids.indexOf(${JSON.stringify(String(fixture.targets[0]))});return ids[index+1];})()`);
  assert(followingId, 'No following field in the actual ordered population');
  await evaluate(`document.querySelector('[data-review-next]').click()`);
  await wait(`!document.querySelector('[data-review-target="${followingId}"]').disabled`);
  assert(await evaluate(`document.querySelector('[data-review-selected-count]').textContent`) === '0 field values selected', 'Next comparison silently selected or approved a value');
  await record('Next comparison opens the following field without selecting it or saving a finding');
  await evaluate(`document.querySelector('[data-review-evidence="${fixture.targets[4]}"]').click()`);
  await wait(`!document.querySelector('[data-review-target="${fixture.targets[4]}"]').disabled`);
  assert(await evaluate(`document.querySelector('[data-review-inspector-content]').innerText.includes('MALFORMED')`), 'Malformed publisher JSON hidden');
  await evaluate(`document.querySelector('[data-review-close]').click(); document.querySelector('[data-review-clear]').click(); document.querySelector('[data-review-target="${fixture.targets[4]}"]').click(); document.querySelector('#verdict').value='source_defect'; document.querySelector('#reviewer').value='Browser QA'; document.querySelector('input[name="diagnoses[]"][value="publisher_defect"]').checked=true; document.querySelector('#note').value='Publisher has no Dates and its JSON-LD is malformed; the extraction issue may be legitimate.'; document.querySelector('[data-review-submit]').click()`);
  await wait(`document.body?.innerText.includes('Saved 1 field assessments')`);
  await record('Actual CSRF-protected assessment POST and redirect; publisher defect remains separate from Statement review');
  await call('Page.navigate', { url: url + '&odd_only=1' });
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound === 'true'`);
  assert(await evaluate(`document.body.innerText.includes('Unusually many values: 12')`), 'Count outlier missing');
  assert(await evaluate(`document.querySelectorAll('tr[data-review-identity]').length < 14`), 'Outlier finishing filter failed');
  await record('Outlier finishing filter with sample explanation and count spike');
  if (process.env.EVENT_REVIEW_SCREENSHOT) {
    const image = await call('Page.captureScreenshot', { format: 'png' });
    await writeFile(process.env.EVENT_REVIEW_SCREENSHOT.replace(/\.png$/, '-grid.png'), Buffer.from(image.data, 'base64'));
  }
  await call('Page.navigate', { url: origin + `/websites/${fixture.website_id}/event_reviews/visual?webpage_id=${fixture.english_page_id}` });
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound === 'true' && !!document.querySelector('[data-review-visual-capture]')`);
  assert(await evaluate(`document.body.innerText.includes('Shown capture: fr')`), 'Default-language capture was not selected');
  assert(await evaluate(`document.querySelectorAll('[data-visual-field]').length >= 8`), 'Simultaneous bilingual/shared field cards missing');
  await wait(`document.querySelector('[data-review-visual-capture]').contentDocument === null`);
  const frameTree = await call('Page.getFrameTree');
  const world = await call('Page.createIsolatedWorld', { frameId: frameTree.frameTree.childFrames[0].frame.id, worldName: 'review-validation' });
  const inFrame = async expression => (await call('Runtime.evaluate', { expression, contextId: world.executionContextId, returnByValue: true })).result.value;
  assert(await inFrame(`document.querySelectorAll('[style*="outline:3px solid"]').length`) >= 5, 'All mappable fields were not outlined simultaneously');
  assert(await inFrame(`[...document.querySelectorAll('[style*="outline:3px solid"]')].every(node=>getComputedStyle(node).outlineWidth==='3px')`), 'Borders exist in markup but are not visibly rendered');
  const cardColors = await evaluate(`[...document.querySelectorAll('[data-visual-field]')].map(node=>getComputedStyle(node).borderTopColor)`);
  const borderColors = await inFrame(`[...document.querySelectorAll('[style*="outline:3px solid"]')].map(node=>getComputedStyle(node).outlineColor)`);
  assert(borderColors.every(color => cardColors.includes(color)), 'Captured element borders do not match extracted-value card colors');
  assert(await evaluate(`document.querySelector('details[data-review-metadata]:not([open]) > summary')?.textContent==='Metadata'`), 'Thin collapsed Metadata rectangle missing');
  assert(await evaluate(`document.querySelector('[data-review-metadata]').getBoundingClientRect().height <= 48`), 'Metadata dominates the publisher preview');
  await evaluate(`document.querySelector('a[href^="#event-review-metadata-"]').click()`);
  assert(await evaluate(`document.querySelector('[data-review-metadata]').open`), 'Metadata correspondence link did not disclose its evidence');
  assert(await inFrame(`document.querySelectorAll('script,iframe,link,base').length`) === 0, 'Unsafe publisher elements remain');
  await record('Simultaneous vivid field borders, bilingual value cards, default-language ownership and opaque sandbox; metadata is distinct');
  if (process.env.EVENT_REVIEW_SCREENSHOT) {
    const image = await call('Page.captureScreenshot', { format: 'png' });
    await writeFile(process.env.EVENT_REVIEW_SCREENSHOT, Buffer.from(image.data, 'base64'));
  }
  await call('Page.navigate', { url: origin + `/websites/${fixture.website_id}/event_reviews/visual?webpage_id=${fixture.english_page_id}&language_page=1` });
  await wait(`document.querySelector('[data-event-review-workspace]')?.dataset.reviewBound === 'true' && document.body.innerText.includes('Shown capture: en')`);
  const enTree = await call('Page.getFrameTree');
  const enWorld = await call('Page.createIsolatedWorld', { frameId: enTree.frameTree.childFrames[0].frame.id, worldName: 'review-validation-en' });
  const enCount = (await call('Runtime.evaluate', { expression: `document.querySelectorAll('[style*="outline:3px solid"]').length`, contextId: enWorld.executionContextId, returnByValue: true })).result.value;
  assert(enCount === 2, 'Shared fields were incorrectly highlighted on the non-default page');
  await record('Secondary-language capture highlights only that language’s Title/Description; shared fields remain default-owned');
  await call('Emulation.setDeviceMetricsOverride', { width: 540, height: 900, deviceScaleFactor: 1, mobile: false });
  report.narrow_layout = await evaluate(`({viewport:innerWidth,width:document.documentElement.scrollWidth,overflow:[...document.body.querySelectorAll('*')].map(node=>({tag:node.tagName,cls:node.className,right:node.getBoundingClientRect().right,width:node.getBoundingClientRect().width})).filter(node=>node.right>innerWidth+2).slice(0,20)})`);
  assert(await evaluate(`document.documentElement.scrollWidth <= innerWidth + 2`), 'Page-wide overflow at narrow width');
  await record('Narrow-width horizontal scrolling stays inside the comparison grid');
  }
  report.status = 'PASS';
  report.finished_at = new Date().toISOString();
  await saveReport();
  console.log(JSON.stringify(report));
} catch (error) {
  report.status = 'FAIL'; report.error = error.message; report.finished_at = new Date().toISOString();
  await saveReport();
  if (socket?.readyState === WebSocket.OPEN && process.env.EVENT_REVIEW_SCREENSHOT) {
    const image = await call('Page.captureScreenshot', { format: 'png' });
    await writeFile(process.env.EVENT_REVIEW_SCREENSHOT.replace(/\.png$/, '-failure.png'), Buffer.from(image.data, 'base64'));
  }
  throw error;
} finally {
  clearTimeout(timeout); socket?.close(); browser.kill('SIGTERM'); await delay(100); await rm(profile, { recursive: true, force: true });
}
