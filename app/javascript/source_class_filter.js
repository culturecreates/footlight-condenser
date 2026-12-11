const boundClassFilters = new WeakSet();

// Clone the original options rather than hiding them: native select menus do
// not consistently honor CSS/hidden on options across browsers.
export function filterSourceProperties(propertySelect, catalog, className) {
  const selected = propertySelect.value;
  const any = propertySelect.options[0].cloneNode(true);
  const groups = [...catalog.children].filter((group) => !className || group.dataset.rdfsClass === className);
  propertySelect.replaceChildren(any, ...groups.map((group) => group.cloneNode(true)));
  propertySelect.value = [...propertySelect.options].some((option) => option.value === selected) ? selected : "";
}

export function configureSourceClassFilters(root = document) {
  root.querySelectorAll("form.source-advanced-filters-form").forEach((form) => {
    if (boundClassFilters.has(form)) return;
    const classSelect = form.querySelector("[data-source-class-filter]");
    const propertySelect = form.querySelector("[data-source-property-filter]");
    const catalog = form.querySelector("template[data-source-property-catalog]")?.content.querySelector("select");
    if (!classSelect || !propertySelect || !catalog) return;
    boundClassFilters.add(form);
    classSelect.addEventListener("change", () => filterSourceProperties(propertySelect, catalog, classSelect.value));
  });
}

if (typeof document !== "undefined") {
  const initialize = () => configureSourceClassFilters();
  document.addEventListener("DOMContentLoaded", initialize);
  document.addEventListener("turbo:load", initialize);
  if (document.readyState !== "loading") initialize();
}
