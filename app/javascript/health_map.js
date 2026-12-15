// Enhance server-rendered SVG links. Selection never executes an operation.
export function selectHealthMapNode(root, id) {
  const panels = [...root.querySelectorAll("[data-map-detail]")];
  if (!panels.some(panel => panel.dataset.mapDetail === id)) return false;
  panels.forEach(panel => { panel.hidden = panel.dataset.mapDetail !== id; });
  root.querySelectorAll("[data-map-node]").forEach(node => {
    const selected = node.dataset.mapNode === id;
    node.dataset.selected = String(selected);
    if (selected) node.setAttribute("aria-current", "true");
    else node.removeAttribute("aria-current");
  });
  root.querySelectorAll("[data-map-connector]").forEach(edge => { edge.dataset.selected = String(edge.dataset.mapConnector === id); });
  return true;
}
function initializeHealthMaps() {
  document.querySelectorAll("[data-health-map]").forEach(root => {
    const initial = root.querySelector('[data-map-default="true"]');
    if (initial) selectHealthMapNode(root, initial.dataset.mapDetail);
  });
}
if (typeof document !== "undefined") {
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", initializeHealthMaps);
  else initializeHealthMaps();
  document.addEventListener("turbo:load", initializeHealthMaps);
  document.addEventListener("click", event => {
    const node = event.target.closest?.("[data-map-node]");
    if (!node || event.ctrlKey || event.metaKey || event.shiftKey || event.altKey) return;
    if (selectHealthMapNode(node.closest("[data-health-map]"), node.dataset.mapNode)) event.preventDefault();
  });
  document.addEventListener("dblclick", event => {
    const node = event.target.closest?.("[data-map-expand]");
    if (!node) return;
    event.preventDefault();
    window.location.assign(node.dataset.mapExpand);
  });
}
