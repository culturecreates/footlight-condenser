import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";
import { runInNewContext } from "node:vm";

const script = readFileSync(new URL("../../app/javascript/color_theme.js", import.meta.url), "utf8");
const storageKey = "condenser.colorTheme";

function loadPage(preferences = new Map(), blockedStorage = false) {
  const styles = new Map();
  const root = { dataset: {}, style: { setProperty: (key, value) => styles.set(key, value), removeProperty: key => styles.delete(key) } };
  const status = { textContent: "" };
  const sidebarStatus = { textContent: "" };
  const sidebarColor = { matches: selector => selector === "[data-sidebar-color]", value: "#e2e8f0", disabled: true };
  const sidebarFile = { matches: selector => selector === "[data-sidebar-file]", value: "", disabled: true };
  const fileInput = { matches: selector => selector === "[data-wallpaper-file]", value: "", disabled: true };
  const select = {
    hidden: true,
    value: "light",
    matches: (selector) => selector === "[data-theme-select]"
  };
  const listeners = new Map();
  const document = {
    documentElement: root,
    querySelector: selector => ({ "[data-theme-select]": select, "[data-wallpaper-status]": status, "[data-wallpaper-file]": fileInput, "[data-sidebar-status]": sidebarStatus, "[data-sidebar-color]": sidebarColor, "[data-sidebar-file]": sidebarFile }[selector] || null),
    querySelectorAll: () => [],
    createElement: () => ({ getContext: () => ({ fillRect() {}, drawImage() {} }), toDataURL: () => "data:image/jpeg;base64,AAAA" }),
    addEventListener: (name, callback) => listeners.set(name, callback)
  };
  const window = {
    addEventListener: (name, callback) => listeners.set(name, callback),
    createImageBitmap: async () => ({width: 3000, height: 2000, close() {}}),
    get localStorage() {
      if (blockedStorage) throw new Error("Storage is unavailable");
      return {
        getItem: (key) => preferences.get(key),
        setItem: (key, value) => preferences.set(key, value),
        removeItem: key => preferences.delete(key)
      };
    }
  };
  runInNewContext(script, { document, window });

  return {
    root,
    styles,
    status,
    fileInput,
    select,
    sidebarStatus,
    sidebarColor,
    sidebarFile,
    chooseSidebarColor: value => { sidebarColor.value = value; return listeners.get("change")({target:sidebarColor}); },
    chooseSidebarDefault: () => listeners.get("click")({target:{closest:selector=>selector === "[data-sidebar-choice]" ? {dataset:{sidebarChoice:"default"}} : null}}),
    uploadSidebar: file => { sidebarFile.files = [file]; return listeners.get("change")({target:sidebarFile}); },
    chooseWallpaper: choice => listeners.get("click")({target:{closest:()=>({dataset:{wallpaperChoice:choice}})}}),
    upload: file => { fileInput.files = [file]; return listeners.get("change")({target:fileInput}); },
    ready: () => listeners.get("DOMContentLoaded")(),
    chooseTheme: (value) => {
      select.value = value;
      listeners.get("change")({ target: select });
    },
    restoreFromHistory: () => listeners.get("pageshow")({ persisted: true })
  };
}

test("Kolada persists across navigation and reflects changes when returning through browser history", () => {
  const preferences = new Map();
  const page = loadPage(preferences);
  page.ready();
  assert.equal(page.root.dataset.theme, "light");
  assert.equal(page.select.hidden, false);
  assert.equal(page.select.value, "light");

  page.chooseTheme("kolada");
  assert.equal(page.root.dataset.theme, "kolada");
  assert.equal(preferences.get(storageKey), "kolada");

  const nextPage = loadPage(preferences);
  assert.equal(nextPage.root.dataset.theme, "kolada");
  nextPage.ready();
  assert.equal(nextPage.select.value, "kolada");
  nextPage.chooseTheme("light");
  assert.equal(nextPage.root.dataset.theme, "light");
  assert.equal(preferences.get(storageKey), "light");
  page.restoreFromHistory();
  assert.equal(page.root.dataset.theme, "light");
  assert.equal(page.select.value, "light");
});

test("existing Light and Dark preferences still work and unknown saved values fall back to Light", () => {
  for (const [value, expected] of [["light", "light"], ["dark", "dark"], ["invalid", "light"]]) {
    const page = loadPage(new Map([[storageKey, value]]));
    assert.equal(page.root.dataset.theme, expected);
    page.ready();
    assert.equal(page.select.value, expected);
  }
});

test("the appearance selector works on the current page when browser storage is unavailable", () => {
  const page = loadPage(new Map(), true);
  page.ready();
  page.chooseTheme("kolada");
  assert.equal(page.root.dataset.theme, "kolada");
});

test("wallpaper preferences are independent for each theme, removable, and restored on navigation", async () => {
  const preferences = new Map();
  const page = loadPage(preferences);
  assert.equal(page.root.dataset.wallpaper, "default");
  page.chooseWallpaper("plain");
  assert.equal(page.root.dataset.wallpaper, "plain");
  page.chooseTheme("dark");
  assert.equal(page.root.dataset.wallpaper, "default");
  await page.upload({type:"image/png",size:500});
  assert.equal(page.root.dataset.wallpaper, "custom");
  assert.equal(page.styles.get("--operator-wallpaper"), 'url("data:image/jpeg;base64,AAAA")');
  page.chooseTheme("light");
  assert.equal(page.root.dataset.wallpaper, "plain");
  assert.equal(page.styles.has("--operator-wallpaper"), false);
  const next = loadPage(preferences);
  next.chooseTheme("dark");
  assert.equal(next.root.dataset.wallpaper, "custom");
  next.chooseWallpaper("default");
  assert.equal(next.root.dataset.wallpaper, "default");
  assert.equal(preferences.has("condenser.wallpaper.dark"), false);
});

test("unsafe saved image and rejected upload cannot replace the active background", async () => {
  const preferences = new Map([["condenser.wallpaper.light", 'https://example.com/unsafe.jpg']]);
  const page = loadPage(preferences);
  assert.equal(page.root.dataset.wallpaper, "default");
  await page.upload({type:"image/svg+xml",size:500});
  assert.match(page.status.textContent, /Unable to use/);
  assert.equal(page.root.dataset.wallpaper, "default");
  assert.equal(page.styles.has("--operator-wallpaper"), false);
  page.chooseWallpaper("plain");
  await page.upload({type:"image/jpeg",size:13*1024*1024});
  assert.equal(page.root.dataset.wallpaper, "plain");
});

test("blocked storage permits a temporary wallpaper without claiming persistence", () => {
  const page = loadPage(new Map(), true);
  page.chooseWallpaper("plain");
  assert.equal(page.root.dataset.wallpaper, "plain");
  assert.match(page.status.textContent, /this page only/);
});

test("appearance controls announce readiness when the current JavaScript initializes", () => {
  const page = loadPage();
  assert.equal(page.fileInput.disabled, true);
  page.ready();
  assert.equal(page.fileInput.disabled, false);
  assert.match(page.status.textContent, /Ready/);
});

test("sidebar backgrounds are independent of page wallpaper and persist per theme", async () => {
  const preferences = new Map();
  const page = loadPage(preferences);
  page.ready();
  assert.equal(page.sidebarColor.disabled, false);
  assert.equal(page.sidebarFile.disabled, false);
  page.chooseWallpaper("plain");
  page.chooseSidebarColor("#334455");
  assert.equal(page.root.dataset.sidebarBackground, "color");
  assert.equal(page.styles.get("--operator-sidebar-color"), "#334455");
  assert.equal(page.root.dataset.wallpaper, "plain");
  page.chooseTheme("dark");
  assert.equal(page.root.dataset.sidebarBackground, "default");
  await page.uploadSidebar({type:"image/png",size:500});
  assert.equal(page.root.dataset.sidebarBackground, "image");
  assert.equal(page.root.dataset.wallpaper, "default");
  assert.equal(page.styles.get("--operator-sidebar-image"), 'url("data:image/jpeg;base64,AAAA")');
  const next = loadPage(preferences);
  assert.equal(next.root.dataset.sidebarBackground, "image");
  next.chooseTheme("light");
  assert.equal(next.styles.get("--operator-sidebar-color"), "#334455");
  assert.equal(next.root.dataset.wallpaper, "plain");
  next.chooseSidebarDefault();
  assert.equal(next.root.dataset.sidebarBackground, "default");
  assert.equal(next.root.dataset.wallpaper, "plain");
  assert.equal(preferences.has("condenser.sidebarBackground.light"), false);
});

test("sidebar rejects untrusted saved URLs and reports unavailable storage", async () => {
  const page = loadPage(new Map([["condenser.sidebarBackground.light", "https://example.com/unsafe.jpg"]]));
  assert.equal(page.root.dataset.sidebarBackground, "default");
  await page.uploadSidebar({type:"image/svg+xml",size:100});
  assert.match(page.sidebarStatus.textContent, /Unable to use/);
  assert.equal(page.root.dataset.sidebarBackground, "default");
  const blocked = loadPage(new Map(), true);
  blocked.chooseSidebarColor("#123456");
  assert.equal(blocked.root.dataset.sidebarBackground, "color");
  assert.match(blocked.sidebarStatus.textContent, /this page only/);
});
