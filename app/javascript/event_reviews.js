// Server-rendered, same-origin evidence; no publisher requests or hidden refresh.
export function selectedReviewCount(root) {
  return [...root.querySelectorAll('[data-review-target]')].filter(input => input.checked && !input.disabled).length;
}

export function initializeEventReviews(root = globalThis.document) {
  const workspace = root.querySelector('[data-event-review-workspace]');
  if (!workspace || workspace.dataset.reviewBound === 'true') return;
  workspace.dataset.reviewBound = 'true';
  const panel = workspace.querySelector('[data-review-inspector]');
  const content = workspace.querySelector('[data-review-inspector-content]');
  const counter = workspace.querySelector('[data-review-selected-count]');
  const submit = workspace.querySelector('[data-review-submit]');
  let activeLink;
  let request;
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
    activeLink = link;
    panel.hidden = false;
    content.textContent = 'Loading saved evidence…';
    try {
      const response = await fetch(link.href, { headers: { Accept: 'application/json' }, credentials: 'same-origin', signal: pending.signal });
      if (!response.ok) throw new Error('Evidence unavailable');
      const result = await response.json();
      if (request !== pending || String(result.statement_id) !== link.dataset.reviewEvidence) return;
      content.innerHTML = result.html; // Escaped Rails partial, never publisher HTML.
      const id = link.dataset.reviewEvidence;
      workspace.querySelector(`[data-review-token="${id}"]`).value = result.token;
      workspace.querySelector(`[data-review-target="${id}"]`).disabled = false;
      workspace.querySelector('[data-review-close]').focus({ preventScroll: true });
    } catch (error) {
      if (error.name !== 'AbortError') content.textContent = 'Saved evidence is unavailable. Selection was not enabled; no fetch or refresh was attempted.';
    }
  }));
  update();
}

if (typeof document !== 'undefined') document.addEventListener('DOMContentLoaded', () => initializeEventReviews());
