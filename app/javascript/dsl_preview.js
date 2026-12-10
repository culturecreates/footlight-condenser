// Presentation only. The production DSL currently uses literal semicolon
// boundaries. Never rewrite the textarea or treat highlighting as validation.
export function splitInstructions(text) {
  let offset = 0;
  return text.split(";").map((raw, index, parts) => {
    const start = offset;
    offset += raw.length + 1;
    return { raw, start, end: start + raw.length, separator: index < parts.length - 1 };
  });
}

export function describeInstruction(raw, kinds, rubyCount = 0) {
  const library = raw.match(/^(\s*)(\$\$[A-Z][A-Z0-9_]*\$\$|%%RL-URL%%)(\s*)$/);
  if (library) return { leading: library[1], prefix: library[2], body: library[3], kind: "library" };
  const match = raw.match(/^(\s*)([a-z_]+)=/);
  if (!match) return null;
  const name = match[2];
  let kind = Object.hasOwn(kinds, name) ? kinds[name] : "other";
  if (name === "ruby") kind = rubyCount % 2 ? "ruby-a" : "ruby-b";
  return { leading: match[1], prefix: name + "=", body: raw.slice(match[0].length), kind };
}

// Deliberately lightweight lexical coloring, not a Ruby/XPath parser.
// Match whole quoted literals first so their contents aren't recolored.
const COMMON = /\$\$[A-Z][A-Z0-9_]*\$\$|%%RL-URL%%|\$(?:array|url|json|e)\b|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|\b\d+(?:\.\d+)?\b/g;
const RUBY = /\$\$[A-Z][A-Z0-9_]*\$\$|%%RL-URL%%|\$(?:array|url|json|e)\b|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|#[^\n]*|\b(?:if|else|elsif|unless|end|do|then|def|begin|rescue|ensure|return|true|false|nil|and|or|not|class|module|case|when|while|until|next|break)\b|\b\d+(?:\.\d+)?\b|:[A-Za-z_]\w*|\.[A-Za-z_]\w*[!?]?/g;
const XPATH = /\$\$[A-Z][A-Z0-9_]*\$\$|%%RL-URL%%|\$(?:array|url|json|e)\b|"(?:\\[\s\S]|[^"\\])*"|'(?:\\[\s\S]|[^'\\])*'|@[\w:-]+|[\w:-]+(?=\s*\()|\b(?:and|or|mod|div)\b|\b\d+(?:\.\d+)?\b/g;

export function tokenizeBody(body, prefix) {
  const ruby = ["ruby=", "assert_ruby=", "json=", "accumulate="].includes(prefix);
  const xpath = prefix.includes("xpath") || prefix === "css=";
  const pattern = ruby ? RUBY : xpath ? XPATH : COMMON;
  const tokens = [];
  let offset = 0;
  for (const match of body.matchAll(pattern)) {
    if (match.index > offset) tokens.push({ text: body.slice(offset, match.index) });
    const text = match[0];
    const kind = /^[\"']/.test(text) ? "string" : text.startsWith("#") ? "comment" :
      text.startsWith("$") || text.startsWith("%%") ? "variable" : /^\d/.test(text) ? "number" :
      text.startsWith("@") || text.startsWith(".") || text.startsWith(":") ? "name" : "keyword";
    tokens.push({ text, kind });
    offset = match.index + text.length;
  }
  if (offset < body.length) tokens.push({ text: body.slice(offset) });
  return tokens;
}

export function createColorizer(kinds, tokenize = tokenizeBody) {
  // Exact instruction text is the cache key. Never reuse token offsets
  // against modified text; keep only entries present in the current draft.
  let cache = new Map();
  return {
    update(text, caret, settle = false) {
      const steps = splitInstructions(text);
      const active = steps.findIndex(step => caret <= step.end);
      const next = new Map();
      let rubyCount = 0;
      const output = steps.map((step, index) => {
        if (/^\s*ruby=/.test(step.raw)) rubyCount += 1;
        const description = describeInstruction(step.raw, kinds, rubyCount);
        let tokens = cache.get(step.raw) || next.get(step.raw);
        if (description && !tokens && (settle || index !== active)) {
          try { tokens = tokenize(description.body, description.prefix); } catch { /* keep basic colors */ }
        }
        if (tokens) next.set(step.raw, tokens);
        return { ...step, description, tokens };
      });
      cache = next;
      return output;
    }
  };
}

function render(output, steps) {
  const document = output.ownerDocument;
  const fragment = document.createDocumentFragment();
  for (const step of steps) {
    const d = step.description;
    if (!d) fragment.append(step.raw);
    else {
      const span = document.createElement("span");
      span.className = "dsl-instruction dsl-instruction--" + d.kind;
      const prefix = document.createElement("span");
      prefix.className = "dsl-instruction-prefix";
      prefix.textContent = d.prefix;
      span.append(d.leading, prefix);
      if (step.tokens) {
        for (const token of step.tokens) {
          if (!token.kind) span.append(token.text);
          else {
            const part = document.createElement("span");
            part.className = "dsl-token--" + token.kind;
            part.textContent = token.text;
            span.append(part);
          }
        }
      } else span.append(d.body);
      fragment.append(span);
    }
    if (step.separator) fragment.append(";");
  }
  output.replaceChildren(fragment);
}

// Use the existing CSRF-protected diagnostic endpoint, never the Source
// save form. Retain evidence tokens per sample and keep the textarea intact.
export function setupInlineSourceTest(workspace, editor, settle, request = fetch) {
  const panel = workspace.querySelector("[data-inline-source-test]");
  if (!panel) return;
  const sample = panel.querySelector("[data-diagnostic-sample]");
  const status = panel.querySelector("[data-diagnostic-status]");
  const result = panel.querySelector("[data-diagnostic-result]");
  const buttons = [...panel.querySelectorAll("[data-diagnostic-mode]")];
  const snapshots = new Map();
  let busy = false;
  let lastRun = null;

  function refreshButtons() {
    const pinned = snapshots.get(sample.value) || {};
    for (const button of buttons) {
      const mode = button.dataset.diagnosticMode;
      if (mode === "repeat_cached") button.hidden = !pinned.cached;
      if (mode === "repeat_fresh") button.hidden = !pinned.fresh;
      button.disabled = busy || !sample.value;
    }
    sample.disabled = busy || !sample.value;
  }
  function markStale() {
    if (busy || !lastRun) return;
    status.textContent = lastRun.draft !== editor.value || lastRun.sample !== sample.value ?
      "Displayed trace is from a previous draft or webpage. Run again to verify current input." : lastRun.message;
  }
  sample.addEventListener("change", () => { refreshButtons(); markStale(); });
  editor.addEventListener("input", markStale);

  async function run(mode) {
    if (busy || !sample.value) return;
    settle();
    const document = editor.ownerDocument;
    const selected = sample.value;
    const draft = editor.value;
    const pinned = snapshots.get(selected) || {};
    const fields = new URLSearchParams({ inline: "1", webpage_id: selected, draft_algorithm: draft, document_mode: mode });
    if (pinned.cached) fields.set("cached_snapshot_token", pinned.cached);
    if (pinned.fresh) fields.set("fresh_snapshot_token", pinned.fresh);
    const csrf = document.querySelector('meta[name="csrf-token"]');
    busy = true;
    lastRun = null;
    result.replaceChildren();
    result.setAttribute("aria-busy", "true");
    status.textContent = mode === "fresh" ? "Fetching and testing current DSL…" : "Testing current DSL…";
    refreshButtons();
    try {
      const response = await request(panel.dataset.inlineSourceTest, {
        method: "POST", credentials: "same-origin", redirect: "error",
        headers: { "Content-Type": "application/x-www-form-urlencoded", "X-CSRF-Token": csrf?.content || "" },
        body: fields
      });
      if (!response.ok && response.status !== 422) throw new Error("HTTP " + response.status);
      const html = new DOMParser().parseFromString(await response.text(), "text/html");
      const receipt = html.querySelector("[data-source-test-response]");
      if (!receipt) throw new Error("Unexpected diagnostic response");
      snapshots.set(selected, { cached: receipt.dataset.cachedToken, fresh: receipt.dataset.freshToken });
      result.replaceChildren(receipt);
      result.scrollTop = 0;
      lastRun = { draft, sample: selected, message: response.ok ? "Test finished." : "Test unavailable; see details below." };
    } catch {
      status.textContent = "Diagnostic request failed. Draft preserved; no save was requested.";
    } finally {
      busy = false;
      result.removeAttribute("aria-busy");
      refreshButtons();
      markStale();
    }
  }
  for (const button of buttons) button.addEventListener("click", () => run(button.dataset.diagnosticMode));
  refreshButtons();
  panel.hidden = false;
}

export function setupDslEditor(workspace) {
  const editor = workspace.querySelector(".source-algorithm-editor");
  const panel = workspace.querySelector("[data-dsl-editor-layer]");
  const output = workspace.querySelector("[data-dsl-editor-output]");
  const button = workspace.querySelector("[data-dsl-tokenize]");
  const colorizer = createColorizer(JSON.parse(workspace.dataset.dslEditorKinds));
  const shell = editor.parentElement;
  let composing = false;
  let lastValue, lastCaret;
  function syncScroll() {
    panel.style.width = editor.clientWidth + "px";
    panel.style.height = editor.clientHeight + "px";
    output.style.transform = "translate(" + -editor.scrollLeft + "px, " + -editor.scrollTop + "px)";
  }
  function update(settle = false) {
    if (composing) return;
    const caret = editor.selectionStart;
    if (settle || lastValue !== editor.value || lastCaret !== caret) {
      try {
        render(output, colorizer.update(editor.value, caret, settle));
        lastValue = editor.value;
        lastCaret = caret;
        panel.hidden = false;
        shell.classList.add("dsl-editor-active");
      } catch {
        panel.hidden = true;
        shell.classList.remove("dsl-editor-active");
      }
    }
    syncScroll();
  }
  for (const event of ["input", "click", "keyup", "select"]) editor.addEventListener(event, () => update());
  editor.addEventListener("blur", () => update(true));
  editor.addEventListener("scroll", syncScroll);
  editor.addEventListener("compositionstart", () => {
    composing = true;
    shell.classList.remove("dsl-editor-active");
    panel.hidden = true;
  });
  editor.addEventListener("compositionend", () => {
    composing = false;
    lastValue = undefined;
    update();
  });
  button.addEventListener("click", () => update(true));
  setupInlineSourceTest(workspace, editor, () => update(true));
  if (typeof ResizeObserver !== "undefined") new ResizeObserver(syncScroll).observe(editor);
  update(true);
  button.hidden = false;
}

if (typeof document !== "undefined") {
  document.addEventListener("DOMContentLoaded", () => {
    document.querySelectorAll("[data-dsl-editor]").forEach(setupDslEditor);
  });
}
