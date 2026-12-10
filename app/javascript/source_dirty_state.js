// The named Source fields are the authoritative save payload. Neither a
// diagnostic POST nor a view switch changes the saved baseline.
export function sourceSaveSnapshot(entries) {
  return JSON.stringify([...entries].filter(([name]) => name.startsWith("source[")));
}

export function setupSourceDirtyState(form, browser = form.ownerDocument.defaultView, read = () => sourceSaveSnapshot(new FormData(form))) {
  const status = form.querySelector("[data-source-dirty-status]");
  const toolbarSave = form.querySelector("[data-source-toolbar-save]");
  if (!status || !toolbarSave) return null;
  const baseline = read();
  const initial = form.dataset.sourceSaveState;
  const document = form.ownerDocument;
  const title = document.title;
  let submitting = false, listening = false;

  function dirty() {
    return initial === "failed" || read() !== baseline;
  }
  function beforeUnload(event) {
    if (submitting || !dirty()) return;
    event.preventDefault();
    event.returnValue = "";
  }
  function refresh() {
    const changed = dirty();
    const warn = changed && !submitting;
    if (warn !== listening) {
      if (warn) browser.addEventListener("beforeunload", beforeUnload);
      else browser.removeEventListener("beforeunload", beforeUnload);
      listening = warn;
    }
    form.classList.toggle("source-dirty", changed);
    status.dataset.dirty = String(changed);
    const message = submitting ? "Saving…" : changed ? "Unsaved changes" : initial === "new" ? "New Source" : "Saved";
    if (status.textContent !== message) status.textContent = message;
    document.title = changed ? "* " + title : title;
  }
  for (const event of ["input", "change"]) form.addEventListener(event, () => {
    submitting = false;
    refresh();
  });
  // Native local form submission is the only intentional navigation that
  // bypasses the warning. Listen after document-level Rails UJS handlers.
  browser.addEventListener("submit", event => {
    if (event.target !== form || event.defaultPrevented ||
        (form.target && form.target !== "_self") ||
        (event.submitter?.formTarget && event.submitter.formTarget !== "_self")) return;
    submitting = true;
    refresh();
  });
  // Back/forward cache can restore the old document after a save navigation;
  // do not mark its in-memory draft saved based on the submit event alone.
  browser.addEventListener("pageshow", () => { submitting = false; refresh(); });
  status.hidden = false;
  toolbarSave.hidden = false;
  refresh();
  return { dirty, refresh };
}

if (typeof document !== "undefined") {
  document.addEventListener("DOMContentLoaded", () => {
    document.querySelectorAll("form[data-source-save-state]").forEach(form => setupSourceDirtyState(form));
  });
}
