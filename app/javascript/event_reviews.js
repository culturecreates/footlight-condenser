// Server-rendered, same-origin evidence; no publisher requests or hidden refresh.
import { initializeVisualReview } from './event_review_visual_layout.js';
export function selectedReviewCount(root) {
  return [...root.querySelectorAll('[data-review-target]')].filter(input => input.checked && !input.disabled).length;
}

export function nextReviewLink(links, active) {
  const index = links.indexOf(active);
  return index >= 0 ? links[index + 1] || null : null;
}

export function markUnreadableReviewImages(workspace) {
  workspace.querySelectorAll('[data-review-photo]').forEach(image => {
    const failed = () => {
      image.hidden = true;
      const note = image.parentElement.querySelector('[data-review-photo-error]');
      if (note) note.hidden = false;
    };
    image.addEventListener('error', failed);
    if (image.complete && image.naturalWidth === 0) failed();
  });
}

export function initializeEventReviews(root = globalThis.document) {
  const workspace = root.querySelector('[data-event-review-workspace]');
  if (!workspace || workspace.dataset.reviewBound === 'true') return;
  workspace.dataset.reviewBound = 'true';
  workspace.querySelectorAll('a[href^="#event-review-metadata-"],a[href^="#event-review-field-"]').forEach(link => link.addEventListener('click', () => {
    let node = workspace.querySelector(link.getAttribute('href'));
    while (node && node !== workspace) { if (node.tagName === 'DETAILS') node.open = true; node = node.parentElement; }
  }));
  markUnreadableReviewImages(workspace);
  initializeVisualReview(workspace);
  workspace.querySelectorAll('[data-review-value-details]').forEach(details => details.addEventListener('toggle', () => {
    if (!details.open) return;
    details.querySelectorAll('[data-review-target]').forEach(target => { target.disabled = false; });
  }));
  const panel = workspace.querySelector('[data-review-inspector]');
  const content = workspace.querySelector('[data-review-inspector-content]');
  const counter = workspace.querySelector('[data-review-selected-count]');
  const submit = workspace.querySelector('[data-review-submit]');
  let activeLink;
  let request;
  const seen = new Set();
  const links = [...workspace.querySelectorAll('[data-review-evidence]')].filter(link => workspace.querySelector(`[data-review-target="${link.dataset.reviewEvidence}"]`) && !seen.has(link.dataset.reviewEvidence) && seen.add(link.dataset.reviewEvidence));
  const next = workspace.querySelector('[data-review-next]');
  next?.addEventListener('click', () => nextReviewLink(links, activeLink)?.click());
  // Save position, never selection or inspection tokens. Returning to a list
  // must not silently re-enable assessment of stale/unseen evidence.
  const positionKey = 'event-review-position:' + globalThis.location?.pathname + globalThis.location?.search;
  const grid = workspace.querySelector('.event-review-grid-scroll');
  try {
    const position = JSON.parse(globalThis.sessionStorage?.getItem(positionKey) || 'null');
    if (position) { globalThis.scrollTo?.(0, position.y); if (grid) grid.scrollLeft = position.x; }
  } catch { /* Storage may be unavailable; comparison remains usable. */ }
  globalThis.addEventListener?.('pagehide', () => {
    try { globalThis.sessionStorage?.setItem(positionKey, JSON.stringify({ y: globalThis.scrollY || 0, x: grid?.scrollLeft || 0 })); } catch { /* Optional convenience only. */ }
  });
  function update() {
    const count = selectedReviewCount(workspace);
    counter.textContent = `${count} field values selected`;
    submit.disabled = count === 0 || count > 50;
  }
  workspace.querySelectorAll('[data-review-target]').forEach(input => input.addEventListener('change', update));
  workspace.querySelector('[data-review-select-inspected]').addEventListener('click', () => {
    let selected = 0;
    workspace.querySelectorAll('[data-review-target]').forEach(input => { input.checked = !input.disabled && selected++ < 50; });
    update();
  });
  workspace.querySelector('[data-review-clear]').addEventListener('click', () => {
    workspace.querySelectorAll('[data-review-target]').forEach(input => { input.checked = false; });
    update();
  });
  function close() { request?.abort(); if (panel) panel.hidden = true; activeLink?.focus({ preventScroll: true }); }
  workspace.querySelector('[data-review-close]')?.addEventListener('click', close);
  workspace.addEventListener('keydown', event => { if (event.key === 'Escape' && panel && !panel.hidden) close(); });
  workspace.querySelectorAll('[data-review-evidence]').forEach(link => link.addEventListener('click', async event => {
    if (event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    event.preventDefault();
    request?.abort();
    const pending = new AbortController();
    request = pending;
    activeLink = links.find(candidate => candidate.dataset.reviewEvidence === link.dataset.reviewEvidence) || link;
    if (next) next.disabled = !nextReviewLink(links, activeLink);
    panel.hidden = false;
    content.textContent = 'Loading saved evidence…';
    try {
      const response = await fetch(link.href, { headers: { Accept: 'application/json' }, credentials: 'same-origin', signal: pending.signal });
      if (!response.ok) throw new Error('Evidence unavailable');
      const result = await response.json();
      if (request !== pending || String(result.statement_id) !== link.dataset.reviewEvidence) return;
      content.innerHTML = result.html; // Escaped Rails partial, never publisher HTML.
      const id = link.dataset.reviewEvidence;
      const token = workspace.querySelector(`[data-review-token="${id}"]`);
      const target = workspace.querySelector(`[data-review-target="${id}"]`);
      // Context values outside the current Property focus remain inspectable,
      // without silently expanding the assessable batch to another Property.
      if (token && target) { token.value = result.token; target.disabled = false; }
      workspace.querySelector('[data-review-close]').focus({ preventScroll: true });
    } catch (error) {
      if (error.name !== 'AbortError') content.textContent = 'Saved evidence is unavailable. Selection was not enabled; no fetch or refresh was attempted.';
    }
  }));
  update();
}

if (typeof document !== 'undefined') document.addEventListener('DOMContentLoaded', () => initializeEventReviews());
