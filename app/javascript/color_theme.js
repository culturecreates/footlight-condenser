(() => {
  const storageKey = "condenser.colorTheme";
  const themes = new Set(["light", "dark", "kolada"]);
  const root = document.documentElement;
  const MAX_DATA_LENGTH = 360000;
  const MAX_FILE_BYTES = 12 * 1024 * 1024;
  const rasterTypes = new Set(["image/jpeg", "image/png", "image/webp"]);
  let uploadVersion = 0;
  let sidebarUploadVersion = 0;
  const currentTheme = () => themes.has(root.dataset.theme) ? root.dataset.theme : "light";
  const wallpaperKey = theme => "condenser.wallpaper." + theme;
  const validCustom = value => typeof value === "string" && value.length <= MAX_DATA_LENGTH &&
    /^data:image\/jpeg;base64,[A-Za-z0-9+/]+={0,2}$/.test(value);
  const modeOf = value => value === "plain" ? "plain" : validCustom(value) ? "custom" : "default";
  const sessionWallpapers = new Map();
  const sessionSidebars = new Map();
  const sidebarKey = theme => "condenser.sidebarBackground." + theme;
  const validColor = value => typeof value === "string" && /^#[0-9a-f]{6}$/i.test(value);

  function sidebarFor(theme) {
    if (sessionSidebars.has(theme)) return sessionSidebars.get(theme);
    try { return window.localStorage.getItem(sidebarKey(theme)); } catch { return null; }
  }

  function applySidebar() {
    const value = sidebarFor(currentTheme());
    const mode = validColor(value) ? "color" : validCustom(value) ? "image" : "default";
    root.dataset.sidebarBackground = mode;
    if (mode === "color") root.style.setProperty("--operator-sidebar-color", value);
    else root.style.removeProperty("--operator-sidebar-color");
    if (mode === "image") root.style.setProperty("--operator-sidebar-image", 'url("' + value + '")');
    else root.style.removeProperty("--operator-sidebar-image");
    const color = document.querySelector("[data-sidebar-color]");
    if (color && mode === "color") color.value = value;
    document.querySelectorAll("[data-sidebar-choice]").forEach(button => {
      button.setAttribute("aria-pressed", String(button.dataset.sidebarChoice === mode));
    });
  }

  function sidebarStatus(message) {
    const el = document.querySelector("[data-sidebar-status]");
    if (el) el.textContent = message;
  }

  function saveSidebar(theme, value) {
    try {
      if (value === null) window.localStorage.removeItem(sidebarKey(theme));
      else window.localStorage.setItem(sidebarKey(theme), value);
      sessionSidebars.delete(theme);
      sidebarStatus("Sidebar background saved for " + theme + " in this browser.");
    } catch {
      sessionSidebars.set(theme, value);
      sidebarStatus("Sidebar background applied to this page only; browser storage is unavailable or full.");
    }
    applySidebar();
  }

  function wallpaperFor(theme) {
    if (sessionWallpapers.has(theme)) return sessionWallpapers.get(theme);
    try { return window.localStorage.getItem(wallpaperKey(theme)); } catch { return null; }
  }

  function applyWallpaper() {
    applySidebar();
    const value = wallpaperFor(currentTheme());
    root.dataset.wallpaper = modeOf(value);
    if (root.dataset.wallpaper === "custom") root.style.setProperty("--operator-wallpaper", 'url("' + value + '")');
    else root.style.removeProperty("--operator-wallpaper");
    const themeText = document.querySelector("[data-wallpaper-theme]");
    const current = document.querySelector("[data-wallpaper-current]");
    if (themeText) themeText.textContent = currentTheme() === "kolada" ? "Kolada" : currentTheme() === "dark" ? "Dark" : "Light";
    if (current) current.textContent = { plain: "Plain background", default: "Theme default", custom: "Custom image" }[root.dataset.wallpaper];
    document.querySelectorAll("[data-wallpaper-choice]").forEach(button => {
      button.setAttribute("aria-pressed", String(button.dataset.wallpaperChoice === root.dataset.wallpaper));
    });
  }

  function status(message) {
    const el = document.querySelector("[data-wallpaper-status]");
    if (el) el.textContent = message;
  }

  function saveWallpaper(theme, value) {
    try {
      if (value === null) window.localStorage.removeItem(wallpaperKey(theme));
      else window.localStorage.setItem(wallpaperKey(theme), value);
      sessionWallpapers.delete(theme);
      status("Background saved for " + theme + " in this browser.");
    } catch {
      sessionWallpapers.set(theme, value);
      status("Background applied to this page only; browser storage is unavailable or full.");
    }
    applyWallpaper();
  }

  async function encodeWallpaper(file) {
    if (!rasterTypes.has(file.type) || file.size > MAX_FILE_BYTES || file.size === 0)
      throw new Error("Choose a JPEG, PNG or WebP image up to 12 MB.");
    const bitmap = await window.createImageBitmap(file);
    try {
      const canvas = document.createElement("canvas");
      let scale = Math.min(1, 1920 / Math.max(bitmap.width, bitmap.height));
      for (let attempt = 0; attempt < 6; attempt++) {
        canvas.width = Math.max(1, Math.round(bitmap.width * scale));
        canvas.height = Math.max(1, Math.round(bitmap.height * scale));
        const ctx = canvas.getContext("2d", { alpha: false });
        ctx.fillStyle = "#ffffff";
        ctx.fillRect(0, 0, canvas.width, canvas.height);
        ctx.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
        const data = canvas.toDataURL("image/jpeg", 0.76);
        if (validCustom(data)) return data;
        scale *= 0.75;
      }
      throw new Error("Image could not be compressed within the browser storage limit.");
    } finally {
      bitmap.close();
    }
  }

  function updateControl() {
    const select = document.querySelector("[data-theme-select]");
    if (select) {
      select.value = currentTheme();
      select.hidden = false;
    }
    applyWallpaper();
    const sidebarInput = document.querySelector("[data-sidebar-file]");
    const sidebarColor = document.querySelector("[data-sidebar-color]");
    if (sidebarInput) {
      sidebarInput.disabled = false;
      if (sidebarColor) sidebarColor.disabled = false;
      document.querySelectorAll("[data-sidebar-choice]").forEach(button => { button.disabled = false; });
      sidebarStatus("Ready. Choose a color, an image or the theme default.");
    }
    const input = document.querySelector("[data-wallpaper-file]");
    if (input) {
      input.disabled = false;
      document.querySelectorAll("[data-wallpaper-choice]").forEach(button => { button.disabled = false; });
      status("Ready. Choose an image or a background option.");
    }
  }

  function restoreTheme() {
    try {
      const savedTheme = window.localStorage.getItem(storageKey);
      root.dataset.theme = themes.has(savedTheme) ? savedTheme : "light";
    } catch {
      // Storage can be unavailable. Keep the current theme.
    }
    applyWallpaper();
  }

  restoreTheme();
  document.addEventListener("change", async event => {
    const target = event.target;
    if (target.matches("[data-theme-select]")) {
      const theme = target.value;
      if (!themes.has(theme)) return;
      root.dataset.theme = theme;
      ++uploadVersion;
      ++sidebarUploadVersion;
      try { window.localStorage.setItem(storageKey, theme); } catch { /* current page still applies */ }
      applyWallpaper();
      status("");
      sidebarStatus("");
    } else if (target.matches("[data-sidebar-color]")) {
      if (!validColor(target.value)) return;
      ++sidebarUploadVersion;
      saveSidebar(currentTheme(), target.value);
    } else if (target.matches("[data-sidebar-file]")) {
      const file = target.files?.[0];
      if (!file) return;
      const theme = currentTheme(), version = ++sidebarUploadVersion;
      sidebarStatus("Preparing image locally…");
      try {
        const data = await encodeWallpaper(file);
        if (version === sidebarUploadVersion) saveSidebar(theme, data);
      } catch {
        if (version === sidebarUploadVersion) sidebarStatus("Unable to use this image. Choose a valid JPEG, PNG or WebP up to 12 MB.");
      } finally {
        if (version === sidebarUploadVersion) target.value = "";
      }
    } else if (target.matches("[data-wallpaper-file]")) {
      const file = target.files?.[0];
      if (!file) return;
      const theme = currentTheme(), version = ++uploadVersion;
      status("Preparing image locally…");
      try {
        const data = await encodeWallpaper(file);
        if (version === uploadVersion) saveWallpaper(theme, data);
      } catch {
        if (version === uploadVersion) status("Unable to use this image. Choose a valid JPEG, PNG or WebP up to 12 MB.");
      } finally {
        if (version === uploadVersion) target.value = "";
      }
    }
  });
  document.addEventListener("click", event => {
    const button = event.target.closest?.("[data-wallpaper-choice]");
    const choice = button?.dataset.wallpaperChoice;
    if (choice !== "default" && choice !== "plain") {
      if (event.target.closest?.("[data-sidebar-choice]")?.dataset.sidebarChoice === "default") {
        ++sidebarUploadVersion;
        const input = document.querySelector("[data-sidebar-file]");
        if (input) input.value = "";
        saveSidebar(currentTheme(), null);
      }
      return;
    }
    ++uploadVersion;
    const input = document.querySelector("[data-wallpaper-file]");
    if (input) input.value = "";
    saveWallpaper(currentTheme(), choice === "plain" ? "plain" : null);
  });
  document.addEventListener("DOMContentLoaded", updateControl);
  document.addEventListener("turbo:load", updateControl);
  window.addEventListener("pageshow", event => {
    if (!event.persisted) return;
    ++uploadVersion;
    ++sidebarUploadVersion;
    sessionWallpapers.clear();
    sessionSidebars.clear();
    restoreTheme();
    updateControl();
  });
  window.addEventListener("storage", event => {
    if (event.key === null || event.key === storageKey || event.key?.startsWith("condenser.wallpaper.") || event.key?.startsWith("condenser.sidebarBackground.")) {
      ++uploadVersion;
      ++sidebarUploadVersion;
      sessionWallpapers.clear();
      sessionSidebars.clear();
      restoreTheme();
      updateControl();
    }
  });
})();
