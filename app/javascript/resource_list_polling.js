// Passive ResourceList job polling: query only status JSON while pending,
// replace the result fragment once it finishes. Never invokes the POST test action.
const active = new WeakMap();
const PENDING = new Set(["queued", "running"]);

export function resourceListReportUrl(statusUrl) {
  return statusUrl.replace(/\.json(?=\?|$)/, "");
}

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
  let failures = 0;

  const schedule = () => {
    if (!stopped && timer == null && !doc.hidden) timer = setTimer(check, Math.min(30000, interval * 2 ** Math.min(failures, 4)));
  };

  const check = async () => {
    timer = null;
    if (!panel.isConnected) { stop(); return; }
    if (stopped || inFlight || doc.hidden) return;
    inFlight = true;
    try {
      const response = await fetcher(panel.dataset.statusUrl, {
        headers: { Accept: "application/json" }, credentials: "same-origin", cache: "no-store"
      });
      if (stopped || !panel.isConnected) return;
      if ([401, 403, 404].includes(response.status)) { stop(); return; }
      if (!response.ok) throw new Error("Status unavailable");
      const data = await response.json();
      if (stopped || !panel.isConnected) return;
      failures = 0;
      // Ignore a delayed status from an older run, but render a newer run.
      const previousId = Number(panel.dataset.runId || 0);
      const nextId = Number(data.run_id || 0);
      if (!Number.isSafeInteger(nextId) || nextId < previousId) return;
      if (nextId > previousId || !PENDING.has(data.status)) {
        const html = await fetcher(resourceListReportUrl(panel.dataset.statusUrl), {
          headers: { Accept: "text/html" }, credentials: "same-origin", cache: "no-store"
        });
        if (!html.ok) throw new Error("Report unavailable");
        const markup = await html.text();
        if (stopped || !panel.isConnected) return;
        const parsed = new DOMParser().parseFromString(markup, "text/html");
        const updated = parsed.getElementById("resource-list-test-run");
        if (!updated) throw new Error("Missing report fragment");
        panel.replaceWith(updated);
        stop();
        if (PENDING.has(updated.dataset.runStatus)) configureResourceListPolling(doc, options);
      }
    } catch (_error) {
      // Network interruptions do not alter the report or launch extra jobs.
      failures++;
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
