// Passive ResourceList job polling: query only status JSON while pending,
// replace the result fragment once it finishes. Never invokes the POST test action.
const active = new WeakMap();
const PENDING = new Set(["queued", "running"]);

export function configureResourceListPolling(root = document, options = {}) {
  const panel = root.getElementById("resource-list-test-run");
  if (!panel || active.has(panel) || !PENDING.has(panel.dataset.runStatus)) return;
  const doc = panel.ownerDocument || root;
  const fetcher = options.fetcher || ((...args) => window.fetch(...args));
  const setTimer = options.setTimer || ((fn, ms) => setTimeout(fn, ms));
  const clearTimer = options.clearTimer || ((timer) => clearTimeout(timer));
  const interval = options.interval || 3000;
  let stopped = false;
  let timer = null;
  let inFlight = false;

  const schedule = () => {
    if (!stopped && timer == null && !doc.hidden) timer = setTimer(check, interval);
  };

  const check = async () => {
    timer = null;
    if (stopped || inFlight || doc.hidden || !panel.isConnected) return;
    inFlight = true;
    try {
      const response = await fetcher(panel.dataset.statusUrl, {
        headers: { Accept: "application/json" }, credentials: "same-origin", cache: "no-store"
      });
      if (!response.ok) throw new Error("Status unavailable");
      const data = await response.json();
      // Ignore a delayed status from an older run, but render a newer run.
      const previousId = Number(panel.dataset.runId || 0);
      const nextId = Number(data.run_id || 0);
      if (!Number.isSafeInteger(nextId) || nextId < previousId) return;
      if (nextId > previousId || !PENDING.has(data.status)) {
        const html = await fetcher(panel.dataset.statusUrl.replace(/\.json(?:\?|$)/, "$1"), {
          headers: { Accept: "text/html" }, credentials: "same-origin", cache: "no-store"
        });
        if (!html.ok) throw new Error("Report unavailable");
        const markup = await html.text();
        const parsed = new DOMParser().parseFromString(markup, "text/html");
        const updated = parsed.getElementById("resource-list-test-run");
        if (!updated) throw new Error("Missing report fragment");
        panel.replaceWith(updated);
        stop();
        if (PENDING.has(updated.dataset.runStatus)) configureResourceListPolling(doc, options);
      }
    } catch (_error) {
      // Network interruptions do not alter the report or launch extra jobs.
    } finally {
      inFlight = false;
      schedule();
    }
  };
  const onVisibility = () => {
    if (doc.hidden) {
      if (timer != null) clearTimer(timer);
      timer = null;
    } else if (!stopped) schedule();
  };
  const stop = () => {
    stopped = true;
    if (timer != null) clearTimer(timer);
    timer = null;
    doc.removeEventListener("visibilitychange", onVisibility);
    active.delete(panel);
  };
  active.set(panel, stop);
  doc.addEventListener("visibilitychange", onVisibility);
  schedule();
  return stop;
}

if (typeof document !== "undefined") {
  const initialize = () => configureResourceListPolling();
  document.addEventListener("DOMContentLoaded", initialize);
  document.addEventListener("turbo:load", initialize);
  if (document.readyState !== "loading") initialize();
}
