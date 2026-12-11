const boundDetails = new WeakSet();
const boundPreferences = new WeakSet();
const boundSelections = new WeakSet();
const boundFilters = new WeakSet();

export function configureWebsiteDetails(root = document) {
  root.querySelectorAll("button[data-website-details]").forEach((button) => {
    const row = root.getElementById(button.getAttribute("aria-controls"));
    if (!row || boundDetails.has(button)) return;
    boundDetails.add(button);
    button.hidden = false;
    const closedLabel = button.dataset.closedLabel || "Details";
    const openLabel = button.dataset.openLabel || "Close details";
    button.addEventListener("click", () => {
      row.hidden = !row.hidden;
      button.setAttribute("aria-expanded", String(!row.hidden));
      button.textContent = row.hidden ? closedLabel : openLabel;
    });
  });
}

export function revealWebsiteGroup(root, hash) {
  if (!/^#website-list-(unscheduled|resource_lists|entities|templates|tests|progress|intervention|p2|p3|no_action|no-action)$/.test(hash)) return;
  const group = root.getElementById(hash.slice(1));
  if (group?.matches("details.website-index-category")) group.open = true;
}

export function configureWebsitePreferences(root = document) {
  root.querySelectorAll("input[data-auto-submit-preference]").forEach((input) => {
    if (boundPreferences.has(input) || !input.form) return;
    boundPreferences.add(input);
    input.addEventListener("change", () => input.form.requestSubmit());
  });
}

export function configureWebsiteFilters(root = document) {
  root.querySelectorAll("select[data-website-filter-auto-submit]").forEach((input) => {
    if (boundFilters.has(input) || !input.form) return;
    boundFilters.add(input);
    input.addEventListener("change", () => input.form.requestSubmit());
  });
}

export function configureTransitionSelection(root = document) {
  const form = root.getElementById("website-transition-batch");
  if (!form || boundSelections.has(form)) return;
  boundSelections.add(form);
  const inputs = [...root.querySelectorAll("input[data-transition-site]")];
  const panel = root.getElementById("website-transition-panel");
  const panelCount = panel?.querySelector("[data-transition-panel-count]");
  const master = form.querySelector("[data-transition-master]");
  const count = form.querySelector("[data-transition-selection-count]");
  const submit = form.querySelector("[data-transition-submit]");
  const audit = form.querySelector("[data-transition-audit]");
  form.querySelector("[data-transition-master-label]").hidden = false;
  const update = () => {
    const checked = inputs.filter((input) => input.checked);
    const selected = checked.length;
    count.textContent = `${selected} of ${inputs.length} matching event sites selected`;
    if (panelCount) panelCount.textContent = selected ? `· ${selected} of ${inputs.length} selected` : `· ${inputs.length} eligible sites`;
    if (panel && selected > 0) panel.open = true;
    master.checked = inputs.length > 0 && selected === inputs.length;
    master.indeterminate = selected > 0 && selected < inputs.length;
    master.disabled = inputs.length === 0;
    submit.disabled = selected === 0;
    if (audit) audit.disabled = selected === 0 || checked.some((input) => input.dataset.transitionMode !== "active");
  };
  master.addEventListener("change", () => { inputs.forEach((input) => { input.checked = master.checked; }); update(); });
  inputs.forEach((input) => input.addEventListener("change", update));
  update();
}

if (typeof document !== "undefined") {
  const initialize = () => {
    configureWebsiteDetails();
    configureWebsitePreferences();
    configureWebsiteFilters();
    configureTransitionSelection();
    revealWebsiteGroup(document, window.location.hash);
  };
  document.addEventListener("DOMContentLoaded", initialize);
  document.addEventListener("turbo:load", initialize);
  window.addEventListener("hashchange", () => revealWebsiteGroup(document, window.location.hash));
  if (document.readyState !== "loading") initialize();
}
