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
  for (const [slot, step] of steps.entries()) {
    const d = step.description;
    if (!d) fragment.append(step.raw);
    else {
      const span = document.createElement("span");
      span.className = "dsl-instruction dsl-instruction--" + d.kind;
      span.dataset.sourceSlot = String(slot);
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

// Slots refer to the literal semicolon segments used by the shared expander;
// empty segments are retained in the numbering, even though not executed.
export function sourceSlotAt(text, caret) {
  const index = splitInstructions(text).findIndex(step => caret <= step.end);
  return index < 0 ? null : index;
}

// Block editing uses exactly the same literal semicolon contract as the
// interpreter. No normalization on mode switches, and no second saved format.
export function editInstructionSlots(text, slot, action, value = "") {
  let parts = text.split(";");
  if (!Number.isInteger(slot) || slot < 0 || slot >= parts.length) return { text, slot: 0 };
  let next = slot;
  if (action === "edit") {
    const inserted = value.split(";");
    parts = parts.slice(0, slot).concat(inserted, parts.slice(slot + 1));
    next += inserted.length - 1;
  } else if (action === "insert") {
    if (parts.length === 1 && parts[0] === "") parts[0] = value;
    else { parts.splice(slot + 1, 0, "\n" + value); next++; }
  } else if (action === "duplicate") {
    parts.splice(slot + 1, 0, parts[slot]); next++;
  } else if (action === "remove") {
    parts.splice(slot, 1); next = Math.min(slot, Math.max(0, parts.length - 1));
  } else if (action === "move" && Number.isInteger(value) && value >= 0 && value < parts.length) {
    const [part] = parts.splice(slot, 1);
    parts.splice(value, 0, part); next = value;
  }
  return { text: parts.join(";"), slot: next };
}

// Move the actual rendered receipt groups (not copies) into the owning row.
// Comment anchors preserve their original order and disclosure state.
export function createResultPairing(document, result, list) {
  let moved = [];
  function restore() {
    for (const { anchor, group } of moved) {
      if (anchor.parentNode) anchor.replaceWith(group);
      else group.remove();
    }
    moved = [];
  }
  function pair() {
    restore();
    const receipt = result.querySelector("[data-source-test-response]");
    const main = receipt?.querySelector("[data-source-test-main-flow]");
    if (!main) return !result.firstElementChild;
    const cells = new Map([...list.querySelectorAll("[data-block-result-slot]")].map(cell => [cell.dataset.blockResultSlot, cell]));
    for (const group of main.querySelectorAll(":scope > [data-result-slot]")) {
      const cell = cells.get(group.dataset.resultSlot);
      if (!cell) continue;
      const anchor = document.createComment("paired result");
      group.before(anchor);
      group.style.removeProperty("margin-top");
      group.classList.remove("is-linked");
      for (const button of group.querySelectorAll("[data-jump-slot]")) button.disabled = false;
      cell.append(group);
      moved.push({ anchor, group });
    }
    // Dependencies, errors, distinct unmapped final states and scope notices
    // remain in the supplemental result pane rather than being hidden.
    return main.children.length === 0 && [...receipt.children].every(child => child === main);
  }
  return { pair, restore };
}

export function setupBlockEditor(workspace, editor, result, onModeChange) {
  const panel = workspace.querySelector("[data-dsl-blocks]");
  const controls = workspace.querySelector("[data-dsl-mode-controls]");
  if (!panel || !controls || !result) return null;
  const document = editor.ownerDocument;
  const list = panel.querySelector("[data-block-list]");
  const template = panel.querySelector("[data-block-template]");
  const undo = panel.querySelector("[data-block-undo]");
  const modes = [...controls.querySelectorAll("[data-dsl-mode]")];
  const kinds = JSON.parse(workspace.dataset.dslEditorKinds);
  const pairing = createResultPairing(document, result, list);
  let active = false, valid = false, selected = 0, internal = false, dragSlot = null;
  const history = [];

  function syncResults() {
    pairing.restore();
    const paired = active && (valid ? pairing.pair() : !result.firstElementChild);
    workspace.classList.toggle("source-block-results-paired", paired);
  }
  function select(slot) {
    selected = slot;
    for (const node of list.querySelectorAll("[data-source-slot]")) {
      node.classList.toggle("is-selected", Number(node.dataset.sourceSlot) === slot);
    }
    const part = splitInstructions(editor.value)[slot];
    if (part) editor.setSelectionRange(part.start, part.start);
  }
  function focusSlot(slot) {
    select(slot);
    const input = list.querySelector('[data-source-slot="' + slot + '"] textarea');
    if (input) input.focus({ preventScroll: true });
  }
  function write(text, slot) {
    internal = true;
    try {
      editor.value = text;
      selected = slot;
      const part = splitInstructions(text)[slot];
      if (part) editor.setSelectionRange(part.start, part.start);
      editor.dispatchEvent(new Event("input", { bubbles: true }));
    } finally { internal = false; }
  }
  function apply(action, slot, value, rebuild = true) {
    const next = editInstructionSlots(editor.value, slot, action, value);
    if (next.text === editor.value) return;
    history.push({ text: editor.value, slot: selected });
    if (history.length > 50) history.shift();
    undo.disabled = false;
    write(next.text, next.slot);
    if (rebuild) { renderBlocks(); focusSlot(selected); }
    else { select(selected); refreshHeaders(); }
  }
  function actionButton(label, title, callback, disabled = false) {
    const button = document.createElement("button");
    button.type = "button"; button.textContent = label; button.title = title;
    button.setAttribute("aria-label", title); button.className = "source-block-action";
    button.disabled = disabled; button.addEventListener("click", callback);
    return button;
  }
  function refreshHeaders() {
    let rubyCount = 0;
    const parts = splitInstructions(editor.value);
    for (const block of list.querySelectorAll("[data-source-slot]")) {
      const slot = Number(block.dataset.sourceSlot);
      const part = parts[slot];
      if (!part) continue;
      if (/^\s*ruby=/.test(part.raw)) rubyCount++;
      const info = describeInstruction(part.raw, kinds, rubyCount);
      block.className = "source-code-block source-code-block--" + (info?.kind || "other") + (slot === selected ? " is-selected" : "");
      block.querySelector(".source-block-title").textContent = (slot + 1) + " · " + (info?.prefix || (part.raw.trim() ? "Instruction" : "Empty slot"));
    }
  }
  function renderBlocks() {
    pairing.restore();
    const fragment = document.createDocumentFragment();
    const parts = splitInstructions(editor.value);
    // Keep empty segments as explicit editable slots. Never discard or
    // renumber raw delimiters just because they have no executed step.
    for (const [slot, part] of parts.entries()) {
      const block = document.createElement("section");
      block.className = "source-code-block";
      block.dataset.sourceSlot = String(slot);
      const code = document.createElement("div"); code.className = "source-block-code";
      const head = document.createElement("div"); head.className = "source-block-header";
      const grip = actionButton("⠿", "Drag instruction " + (slot + 1), () => select(slot));
      grip.draggable = true;
      grip.addEventListener("dragstart", event => { dragSlot = slot; event.dataTransfer.effectAllowed = "move"; event.dataTransfer.setData("text/plain", String(slot)); });
      grip.addEventListener("dragend", () => { dragSlot = null; });
      block.addEventListener("dragover", event => { if (dragSlot !== null) { event.preventDefault(); event.dataTransfer.dropEffect = "move"; } });
      block.addEventListener("drop", event => { if (dragSlot !== null) { event.preventDefault(); const from = dragSlot; dragSlot = null; apply("move", from, slot); } });
      const label = document.createElement("span"); label.className = "source-block-title";
      head.append(grip, label,
        actionButton("↑", "Move instruction " + (slot + 1) + " up", () => apply("move", slot, slot - 1), slot === 0),
        actionButton("↓", "Move instruction " + (slot + 1) + " down", () => apply("move", slot, slot + 1), slot === parts.length - 1),
        actionButton("⧉", "Duplicate instruction " + (slot + 1), () => apply("duplicate", slot)),
        actionButton("×", "Remove instruction " + (slot + 1), () => apply("remove", slot)));
      const input = document.createElement("textarea");
      input.className = "source-block-input"; input.value = part.raw;
      input.rows = Math.min(20, Math.max(2, part.raw.split("\n").length + 1));
      input.spellcheck = false; input.setAttribute("wrap", "off");
      input.setAttribute("aria-label", "DSL instruction " + (slot + 1));
      input.addEventListener("focus", () => select(slot));
      input.addEventListener("input", () => {
        const structural = input.value.includes(";");
        apply("edit", slot, input.value, structural);
        if (!structural) input.rows = Math.min(20, Math.max(2, input.value.split("\n").length + 1));
      });
      code.append(head, input);
      const cell = document.createElement("div");
      cell.className = "source-block-result"; cell.dataset.blockResultSlot = String(slot);
      cell.setAttribute("aria-label", "Results for instruction " + (slot + 1));
      block.append(code, cell); fragment.append(block);
    }
    list.replaceChildren(fragment);
    refreshHeaders(); select(selected); syncResults();
    workspace.dispatchEvent(new Event("source-block-layout"));
  }
  function setMode(next) {
    if (next === active) return;
    if (!next) pairing.restore();
    active = next;
    if (active) selected = sourceSlotAt(editor.value, editor.selectionStart) ?? 0;
    panel.hidden = !active;
    workspace.classList.toggle("source-block-mode", active);
    for (const mode of modes) mode.setAttribute("aria-pressed", String((mode.dataset.dslMode === "blocks") === active));
    if (active) renderBlocks();
    else syncResults();
    onModeChange();
    workspace.dispatchEvent(new Event("source-block-layout"));
  }
  for (const mode of modes) mode.addEventListener("click", () => setMode(mode.dataset.dslMode === "blocks"));
  panel.querySelector("[data-block-add]").addEventListener("click", () => apply("insert", selected, template.value));
  undo.addEventListener("click", () => {
    const previous = history.pop();
    if (!previous) return;
    undo.disabled = history.length === 0;
    write(previous.text, previous.slot); renderBlocks(); focusSlot(selected);
  });
  list.addEventListener("click", event => {
    const jump = event.target.closest("[data-jump-slot]");
    if (valid && jump) focusSlot(Number(jump.dataset.jumpSlot));
  });
  editor.addEventListener("input", () => {
    if (internal) return;
    history.length = 0; undo.disabled = true;
    if (active) {
      selected = Math.min(selected, splitInstructions(editor.value).length - 1);
      renderBlocks();
    }
  });
  controls.hidden = false;
  return { active: () => active, setEnabled(value) { valid = Boolean(value); syncResults(); } };
}

// Space output blocks towards the end of their source instruction. Earlier
// expanded results have priority; never overlap or reorder execution records.
export function alignmentGap(sourceEnd, outputTop, visibleTop, visibleBottom) {
  if (sourceEnd < visibleTop || sourceEnd > visibleBottom) return 0;
  return Math.max(0, Math.round(sourceEnd - outputTop));
}

export function setupResultAlignment(workspace, editor, output, result) {
  const document = editor.ownerDocument;
  const ns = "http://www.w3.org/2000/svg";
  const svg = document.createElementNS(ns, "svg");
  svg.setAttribute("class", "source-result-connectors");
  svg.setAttribute("aria-hidden", "true");
  workspace.append(svg);
  let enabled = false, frame = null;

  function update() {
    frame = null;
    const groups = [...result.querySelectorAll("[data-result-slot]")];
    for (const group of groups) group.style.removeProperty("margin-top");
    svg.replaceChildren();
    if (!enabled || !workspace.isConnected || output.parentElement.hidden ||
        !document.defaultView.matchMedia("(min-width: 1050px)").matches) return;
    const editorBox = editor.getBoundingClientRect();
    const resultBox = result.getBoundingClientRect();
    const workspaceBox = workspace.getBoundingClientRect();
    if (editorBox.width <= 0 || resultBox.width <= 0 || resultBox.height <= 0) return;
    const sources = new Map([...output.querySelectorAll("[data-source-slot]")].map(node => [node.dataset.sourceSlot, node]));
    const anchors = [];
    for (const group of groups) {
      const source = sources.get(group.dataset.resultSlot);
      if (!source) continue;
      const rects = [...source.getClientRects()].filter(rect => rect.width > 0 && rect.height > 0);
      if (!rects.length) continue;
      const last = rects.at(-1);
      const y = last.top + last.height / 2;
      // The final result has its own linked block. Other blocks target the
      // actual output disclosure, not the duplicated instruction heading.
      const target = group.querySelector(".cached-test-visible-value pre") ||
        group.querySelector(":scope > .cached-test-state > summary") ||
        group.querySelector(".cached-test-linked-line") || group;
      const targetBox = target.getBoundingClientRect();
      const targetY = targetBox.top + Math.min(targetBox.height / 2, 10);
      const gap = alignmentGap(y, targetY, editorBox.top, editorBox.bottom);
      // Limit added spacing to the visible result viewport. Off-screen or
      // expanded outputs remain accessible in the normal scrolling flow.
      if (gap && targetY >= resultBox.top && y <= resultBox.bottom) {
        const margin = parseFloat(document.defaultView.getComputedStyle(group).marginTop) || 0;
        group.style.marginTop = (margin + gap) + "px";
      }
      anchors.push({ source, target, y, slot: group.dataset.resultSlot });
    }
    // Render in the gutter, never over the editor text. Clip both endpoints
    // to their actual viewports; scrolling does not imply a new association.
    const x1 = editorBox.right - workspaceBox.left;
    const x2 = resultBox.left - workspaceBox.left;
    if (x2 <= x1) return;
    svg.setAttribute("viewBox", "0 0 " + workspace.clientWidth + " " + workspace.clientHeight);
    for (const { source, target, y } of anchors) {
      const box = target.getBoundingClientRect();
      const targetY = box.top + Math.min(box.height / 2, 10);
      if (y < editorBox.top || y > editorBox.bottom || targetY < resultBox.top || targetY > resultBox.bottom) continue;
      const path = document.createElementNS(ns, "path");
      const a = y - workspaceBox.top, b = targetY - workspaceBox.top;
      const middle = (x1 + x2) / 2;
      path.setAttribute("d", "M" + x1 + " " + a + " C" + middle + " " + a + " " + middle + " " + b + " " + x2 + " " + b);
      path.setAttribute("class", source.classList.contains("is-linked") ? "is-linked" : "");
      svg.append(path);
      const tip = document.createElementNS(ns, "path");
      tip.setAttribute("d", "M" + (x2 - 4) + " " + (b - 3) + " L" + x2 + " " + b + " L" + (x2 - 4) + " " + (b + 3));
      tip.setAttribute("class", source.classList.contains("is-linked") ? "is-linked" : "");
      svg.append(tip);
    }
  }
  function schedule() {
    if (frame === null) frame = document.defaultView.requestAnimationFrame(update);
  }
  editor.addEventListener("scroll", schedule);
  result.addEventListener("scroll", schedule);
  result.addEventListener("toggle", schedule, true);
  document.defaultView.addEventListener("resize", schedule);
  if (typeof ResizeObserver !== "undefined") {
    const observer = new ResizeObserver(schedule);
    observer.observe(editor);
    observer.observe(result);
  }
  return { schedule, setEnabled(value) { enabled = value; schedule(); } };
}

export function setupSourceLinks(editor, output, result, alignment = null) {
  let enabled = false;
  let hoverSlot = null;
  let lastSlot = null;
  function refresh(scroll = false) {
    const slot = enabled ? (hoverSlot ?? sourceSlotAt(editor.value, editor.selectionStart)) : null;
    for (const node of output.querySelectorAll("[data-source-slot]")) {
      node.classList.toggle("is-linked", slot !== null && Number(node.dataset.sourceSlot) === slot);
    }
    let first = null;
    for (const node of result.querySelectorAll("[data-result-slot]")) {
      const linked = slot !== null && Number(node.dataset.resultSlot) === slot;
      node.classList.toggle("is-linked", linked);
      if (linked && !first) first = node;
    }
    if (scroll && first && lastSlot !== slot) {
      const bounds = result.getBoundingClientRect(), item = first.getBoundingClientRect();
      if (item.top < bounds.top || item.bottom > bounds.bottom) {
        result.scrollTop += item.top - bounds.top;
      }
    }
    lastSlot = slot;
    alignment?.schedule();
  }
  function setEnabled(value) {
    enabled = Boolean(value);
    alignment?.setEnabled(enabled);
    hoverSlot = null;
    for (const button of result.querySelectorAll("[data-jump-slot]")) button.disabled = !enabled;
    refresh();
  }
  for (const event of ["click", "keyup", "select"]) editor.addEventListener(event, () => refresh(true));
  result.addEventListener("pointerover", event => {
    if (!enabled) return;
    const row = event.target.closest("[data-result-slot]");
    hoverSlot = row ? Number(row.dataset.resultSlot) : null;
    refresh();
  });
  result.addEventListener("pointerleave", () => { hoverSlot = null; refresh(); });
  result.addEventListener("click", event => {
    const button = event.target.closest("[data-jump-slot]");
    if (!enabled || !button) return;
    const step = splitInstructions(editor.value)[Number(button.dataset.jumpSlot)];
    if (!step) return;
    hoverSlot = null;
    editor.focus({ preventScroll: true });
    editor.setSelectionRange(step.start, step.end);
    // Native text selection may not scroll to its range consistently. Use the
    // matching overlay span to bring the instruction into the editor viewport.
    const node = output.querySelector('[data-source-slot="' + button.dataset.jumpSlot + '"]');
    if (node) {
      const box = editor.getBoundingClientRect(), code = node.getBoundingClientRect();
      if (code.top < box.top || code.bottom > box.bottom) editor.scrollTop += code.top - box.top;
    }
    refresh();
  });
  return { refresh, setEnabled };
}

// Use the existing CSRF-protected diagnostic endpoint, never the Source
// save form. Retain evidence tokens per sample and keep the textarea intact.
export function setupInlineSourceTest(workspace, editor, settle, request = fetch, links = null) {
  const panel = workspace.querySelector("[data-inline-source-test]");
  if (!panel) return;
  const sample = panel.querySelector("[data-diagnostic-sample]");
  const status = panel.querySelector("[data-diagnostic-status]");
  const result = panel.querySelector("[data-diagnostic-result]");
  const overview = panel.querySelector("[data-diagnostic-overview]");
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
    const stale = lastRun.draft !== editor.value || lastRun.sample !== sample.value;
    links?.setEnabled(!stale && lastRun.linked);
    status.textContent = stale ?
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
    links?.setEnabled(false);
    result.replaceChildren();
    overview?.replaceChildren();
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
      const summary = receipt.querySelector?.(".cached-test-overview");
      if (overview && summary) overview.replaceChildren(summary);
      result.replaceChildren(receipt);
      result.scrollTop = 0;
      lastRun = { draft, sample: selected, linked: response.ok, message: response.ok ? "" : "Test unavailable; see details below." };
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
  let links;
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
        links?.refresh();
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
  const result = workspace.querySelector("[data-diagnostic-result]");
  if (result) {
    const alignment = setupResultAlignment(workspace, editor, output, result);
    links = setupSourceLinks(editor, output, result, alignment);
  }
  let blocks, traceValid = false;
  function syncMode() {
    blocks?.setEnabled(traceValid);
    links?.setEnabled(traceValid && !blocks?.active());
  }
  blocks = setupBlockEditor(workspace, editor, result, () => { update(true); syncMode(); });
  const diagnosticLinks = { setEnabled(value) { traceValid = Boolean(value); syncMode(); } };
  setupInlineSourceTest(workspace, editor, () => update(true), fetch, diagnosticLinks);
  if (typeof ResizeObserver !== "undefined") new ResizeObserver(syncScroll).observe(editor);
  update(true);
  button.hidden = false;
}

if (typeof document !== "undefined") {
  document.addEventListener("DOMContentLoaded", () => {
    document.querySelectorAll("[data-dsl-editor]").forEach(setupDslEditor);
  });
}
