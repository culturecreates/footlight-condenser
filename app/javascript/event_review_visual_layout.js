// Layout preferences only: never store values, selections, tokens or evidence.
const preferenceKey = 'event-review-visual-layout:v1';
export function reviewPaneShare(value, width) {
  const min = Math.max(28, 600 / width * 100), max = Math.min(65, (width - 480) / width * 100);
  return Math.min(max, Math.max(min, Number.isFinite(value) ? value : width >= 2500 ? 35 : 42));
}
export function reviewContentBudget(height) {
  const extra = Math.max(0, height - 800);
  return { lines: Math.min(14, 2 + Math.floor(extra / 90)), photo: Math.min(300, 65 + Math.floor(extra / 4)), tall: height >= 1200 };
}
export function initializeVisualReview(workspace) {
  const layout = workspace.querySelector('[data-review-visual-layout]');
  if (!layout) return;
  const divider = layout.querySelector('[data-review-divider]'), frame = layout.querySelector('[data-review-visual-capture]');
  const toggle = layout.querySelector('[data-review-layout-toggle]');
  const original = layout.querySelector('[data-review-original-layout]').content.textContent, compact = frame.srcdoc;
  let share, compactMode = true, dragging = false;
  frame.addEventListener('load', () => { layout.dataset.captureReady = 'true'; });
  try {
    const saved = JSON.parse(localStorage.getItem(preferenceKey) || 'null');
    if (typeof saved?.share === 'number' && Number.isFinite(saved.share)) share = saved.share;
    if (typeof saved?.compact === 'boolean') compactMode = saved.compact;
  } catch { /* Optional preference; never affects saved evidence. */ }
  const save = () => { try { localStorage.setItem(preferenceKey, JSON.stringify({ share, compact: compactMode })); } catch { /* Optional. */ } };
  const mode = () => {
    layout.dataset.captureReady = 'false';
    frame.srcdoc = compactMode ? compact : original;
    toggle.textContent = compactMode ? 'Show original layout' : 'Use compact preview';
    toggle.setAttribute('aria-pressed', String(compactMode));
    toggle.title = compactMode ? 'Compact preview active; return to the original inert layout immediately' : 'Original inert publisher layout active; collapse non-informative sections';
    layout.dataset.previewMode = compactMode ? 'compact' : 'original';
  };
  const resize = () => {
    const bounds = layout.getBoundingClientRect(), desktop = innerWidth > 1100;
    share = reviewPaneShare(share, Math.max(1101, bounds.width));
    layout.style.setProperty('--review-left-pane', `${share}%`);
    const height = Math.max(500, innerHeight - bounds.top - 16);
    layout.style.setProperty('--review-pane-height', `${height}px`);
    const budget = reviewContentBudget(desktop ? height : 800);
    layout.style.setProperty('--review-description-lines', budget.lines);
    layout.style.setProperty('--review-photo-height', `${budget.photo}px`);
    layout.dataset.tall = String(budget.tall);
    divider.setAttribute('aria-valuenow', String(Math.round(share)));
    divider.setAttribute('aria-valuemin', String(Math.round(reviewPaneShare(0,Math.max(1101,bounds.width)))));
    divider.setAttribute('aria-valuemax', String(Math.round(reviewPaneShare(100,Math.max(1101,bounds.width)))));
    divider.setAttribute('aria-valuetext', `${Math.round(share)} percent extracted content`);
    // Reserve the ten complete principal previews before spending space on
    // optional description lines. Details remain independently scrollable.
    const primary = layout.querySelector('.event-review-primary-content');
    const pane = layout.querySelector('.event-review-field-stack');
    if (desktop && !primary.querySelector('[data-review-value-details][open]')) {
      let lines = budget.lines;
      while (lines > 1 && primary.getBoundingClientRect().bottom > pane.getBoundingClientRect().bottom - 2) {
        layout.style.setProperty('--review-description-lines', --lines);
      }
    }
  };
  divider.addEventListener('pointerdown', event => { dragging = true; divider.setPointerCapture(event.pointerId); layout.classList.add('is-resizing'); event.preventDefault(); });
  divider.addEventListener('pointermove', event => {
    if (!dragging) return;
    const bounds = layout.getBoundingClientRect();share = (event.clientX - bounds.left) / bounds.width * 100;resize();
  });
  const end = () => { if (!dragging) return; dragging = false; layout.classList.remove('is-resizing'); save(); };
  divider.addEventListener('pointerup', end);divider.addEventListener('lostpointercapture', end);
  divider.addEventListener('keydown', event => {
    const moves = { ArrowLeft: -2, ArrowRight: 2, Home: -100, End: 100 };
    if (!(event.key in moves)) return;
    share += moves[event.key];resize();save();event.preventDefault();
  });
  layout.querySelector('[data-review-reset-panes]').addEventListener('click', () => { share = undefined; resize(); save(); });
  toggle.addEventListener('click', () => { compactMode = !compactMode; mode(); save(); });
  globalThis.addEventListener('resize', resize);
  if (globalThis.ResizeObserver) new ResizeObserver(resize).observe(layout);
  globalThis.document?.fonts?.ready.then(resize);
  resize();mode();
}
