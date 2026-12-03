// Preserve operator disclosure state across Check pairing GET navigation.
// Keys are scoped to the website, not the browser history URL: density and
// date-order switches must not unexpectedly close the user's open sections.
// This controls only presentation; it never affects pairing evidence or data.
export function configurePairingSections(root = document, storage) {
  if (storage === undefined) {
    try { storage = window.sessionStorage; } catch (_error) { return; }
  }
  const panel = root.getElementById("website-check-pairing");
  if (!panel || panel.dataset.pairingSectionsBound === "true") return;
  panel.dataset.pairingSectionsBound = "true";
  const site = panel.dataset.pairingWebsiteId;
  if (!/^\d+$/.test(site || "")) return;
  const key = `footlight:pairing:open-sections:${site}`;
  const sections = [...panel.querySelectorAll("details[data-pairing-section]")];
  const read = () => {
    try {
      const value = JSON.parse(storage.getItem(key) || "null");
      return value && typeof value === "object" && !Array.isArray(value) ? value : null;
    } catch (_error) { return null; }
  };
  const write = (state) => {
    try { storage.setItem(key, JSON.stringify(state)); } catch (_error) { /* storage unavailable */ }
  };
  const saved = read();
  if (saved) sections.forEach((section) => {
    const id = section.dataset.pairingSection;
    if (typeof saved[id] === "boolean") section.open = saved[id];
  });
  sections.forEach((section) => section.addEventListener("toggle", () => {
    const next = read() || {};
    next[section.dataset.pairingSection] = section.open;
    write(next);
  }));
}

if (typeof document !== "undefined") {
  const initialize = () => configurePairingSections();
  document.addEventListener("DOMContentLoaded", initialize);
  document.addEventListener("turbo:load", initialize);
  if (document.readyState !== "loading") initialize();
}
