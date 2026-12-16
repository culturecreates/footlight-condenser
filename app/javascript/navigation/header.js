document.addEventListener("DOMContentLoaded", () => {
  const header = document.querySelector("[data-condenser-header]");
  if (!header) return;
  const toggle = header.querySelector("[data-sidebar-toggle]");
  const root = document.documentElement;
  const key = "condenser.sidebarCollapsed";
  function applyCollapsed(collapsed) {
    root.dataset.sidebarCollapsed = String(collapsed);
    if (toggle) {
      toggle.setAttribute("aria-expanded", String(!collapsed));
      toggle.setAttribute("aria-label", collapsed ? "Expand sidebar" : "Collapse sidebar");
      toggle.title = collapsed ? "Expand sidebar" : "Collapse sidebar";
    }
  }
  function restoreCollapsed() {
    try { applyCollapsed(window.localStorage.getItem(key) === "true"); }
    catch { applyCollapsed(root.dataset.sidebarCollapsed === "true"); }
  }
  restoreCollapsed();
  if (toggle) {
    toggle.hidden = false;
    toggle.addEventListener("click", () => {
      const collapsed = root.dataset.sidebarCollapsed !== "true";
      applyCollapsed(collapsed);
      try { window.localStorage.setItem(key, String(collapsed)); } catch { /* current page still applies */ }
    });
  }
  window.addEventListener("pageshow", event => { if (event.persisted) restoreCollapsed(); });
  window.addEventListener("storage", event => { if (event.key === key || event.key === null) restoreCollapsed(); });

  document.addEventListener("click", (event) => {
    const openMenu = header.querySelector("[data-header-menu][open]");
    if (openMenu && !openMenu.contains(event.target)) openMenu.open = false;
  });

  header.addEventListener("keydown", (event) => {
    if (event.key !== "Escape") return;

    const openMenu = header.querySelector("[data-header-menu][open]");
    if (!openMenu) return;

    openMenu.open = false;
    openMenu.querySelector("summary").focus();
    event.preventDefault();
  });
});
