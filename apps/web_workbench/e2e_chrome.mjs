import { countClipboardWrites, pasteDuringFocusChange } from "../../bench/web/paste.mjs";
import assert from "node:assert/strict";
import { constants } from "node:fs";
import { access } from "node:fs/promises";
import { delimiter, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";
import { withChromePage } from "../../scripts/chrome_page.mjs";

const [url] = process.argv.slice(2);
assert(url, "Usage: node apps/web_workbench/e2e_chrome.mjs <workbench-url>");

async function chromeExecutable() {
  if (process.env.CHROME_PATH) return process.env.CHROME_PATH;
  const candidates = [
    ...(process.platform === "darwin"
      ? ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"]
      : []),
    ...(process.env.PATH ?? "").split(delimiter).filter(Boolean).flatMap(dir =>
      ["google-chrome", "google-chrome-stable", "chromium", "chromium-browser"].map(name => join(dir, name))),
  ];
  for (const path of candidates) {
    if (await access(path, constants.X_OK).then(() => true, () => false)) return path;
  }
  throw new Error("Chrome was not found. Set CHROME_PATH to its executable.");
}

async function eventually(read, name) {
  const deadline = Date.now() + 12_000;
  while (Date.now() < deadline) {
    const value = await read();
    if (value) return value;
    await delay(40);
  }
  throw new Error(`Timed out waiting for ${name}`);
}

const editor = '#mirror [role="textbox"][aria-multiline="true"]';
const search = '#mirror [role="textbox"][aria-multiline="false"]';
const list = '#mirror [role="listbox"]';
const surfaceButton = '#mirror [role="button"][aria-label*="GPU表面"]';
const textarea = "textarea[data-nb-ime]";

function trackSurfacePaints() {
  const probe = globalThis.__e2eSurface = { paints: 0, presented: [] };
  const labels = new WeakMap();
  let compositedLabel = null;
  for (const context of [CanvasRenderingContext2D.prototype, OffscreenCanvasRenderingContext2D.prototype]) {
    const { fillText, drawImage } = context;
    context.fillText = function (text, ...args) {
      fillText.call(this, text, ...args);
      if (!this.canvas.isConnected && /^Frame \d+$/.test(text)) {
        labels.set(this.canvas, text);
        probe.paints++;
      }
    };
    context.drawImage = function (source, ...args) {
      drawImage.call(this, source, ...args);
      if (labels.has(source)) compositedLabel = labels.get(source);
      if (this.canvas.id === "workbench") {
        // Capture the label at presentation so a later paint cannot satisfy an earlier frame.
        probe.presented.push(compositedLabel);
        compositedLabel = null;
      }
    };
  }
}

const status = `(() => {
  const h = __nbWebHost;
  return {
    frames: h.stat(0), fontEpoch: h.stat(1), discards: h.stat(2),
    axRev: h.stat(3), axNodes: h.stat(4), marked: h.stat(5), palette: h.stat(7),
    scroll: h.stat(8), session: h.stat(12), caps: h.stat(13), primary: h.stat(14),
    raf: h.rafCount, copyCount: h.copyCount, axActions: h.axActionCount,
    surface: Boolean(h.surfaceRect), surfacePaints: __e2eSurface.paints,
  };
})()`;

async function exercise(call) {
  async function evaluate(expression) {
    const response = await call("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true });
    if (response.exceptionDetails) {
      throw new Error(response.exceptionDetails.exception?.description ?? response.exceptionDetails.text);
    }
    return response.result.value;
  }

  const read = () => evaluate(status);
  async function waitForState(description, predicate) {
    let lastState;
    try {
      return await eventually(async () => {
        lastState = await read();
        return predicate(lastState) && lastState;
      }, description);
    } catch (error) {
      throw new Error(`${error.message}. Last host state: ${JSON.stringify(lastState)}`, { cause: error });
    }
  }

  async function viewport(width, height, deviceScaleFactor) {
    await call("Emulation.setDeviceMetricsOverride", { width, height, deviceScaleFactor, mobile: false });
  }

  async function load(fallback) {
    const target = new URL(url);
    if (fallback) target.searchParams.set("forceTextarea", "1");
    else target.searchParams.delete("forceTextarea");
    const navigation = await call("Page.navigate", { url: target.href });
    assert.equal(navigation.errorText, undefined, "workbench navigation failed");
    await eventually(() => evaluate(`(() => {
      const failure = document.querySelector("#failure");
      if (failure && !failure.hidden) throw new Error(failure.textContent);
      return Boolean(globalThis.__nbWebHost?.stat(0) &&
        document.querySelector(${JSON.stringify(editor)}));
    })()`), "first Accepted and mounted ARIA editor");
    const state = await read();
    assert(state.axRev > 0 && state.axNodes > 0, "first Accepted publishes a non-empty accessibility snapshot");
    assert.equal(state.caps & 0x600, 0, "Web shell caps exclude synchronous clipboard and reliable AX detection");
    assert.equal(state.discards, 0);
    return state;
  }

  async function key(key, code, windowsVirtualKeyCode, modifiers = 0, commands = []) {
    const params = { key, code, windowsVirtualKeyCode, modifiers };
    await call("Input.dispatchKeyEvent", { type: "rawKeyDown", ...params, commands });
    await call("Input.dispatchKeyEvent", { type: "keyUp", ...params });
  }

  // On a Mac the menu turns these keys into commands, and DevTools has to name them.
  async function editKey(letter, command) {
    const mac = await evaluate("__nbWebHost.stat(14) === 8");
    await key(letter, "Key" + letter.toUpperCase(), letter.toUpperCase().charCodeAt(0),
      mac ? 4 : 2, mac ? [command] : []);
  }

  async function point(selector) {
    const center = await evaluate(`(() => {
      const node = document.querySelector(${JSON.stringify(selector)});
      if (!node) return null;
      const r = node.getBoundingClientRect();
      const left = Math.max(0, r.left), right = Math.min(innerWidth, r.right);
      const top = Math.max(0, r.top), bottom = Math.min(innerHeight, r.bottom);
      return right > left && bottom > top ? { x: (left + right) / 2, y: (top + bottom) / 2 } : null;
    })()`);
    assert(center, `No visible bounds for ${selector}`);
    return center;
  }

  async function click(selector) {
    const at = await point(selector);
    await call("Input.dispatchMouseEvent", { type: "mousePressed", button: "left", clickCount: 1, ...at });
    await call("Input.dispatchMouseEvent", { type: "mouseReleased", button: "left", clickCount: 1, ...at });
  }

  async function scrollList(deltaY) {
    const at = await point(list);
    await call("Input.dispatchMouseEvent", { type: "mouseWheel", deltaX: 0, deltaY, ...at });
  }

  async function scrollFrame() {
    const before = await read();
    await scrollList(120);
    return waitForState("Accepted after list input",
      state => state.frames > before.frames && state.scroll !== before.scroll);
  }

  async function sampleCanvas(surface) {
    const result = await evaluate(`(() => {
      const canvas = document.getElementById("workbench");
      const css = canvas.getBoundingClientRect();
      const r = ${surface} ? __nbWebHost.surfaceRect : { x: 0, y: 0, w: css.width, h: css.height };
      if (!r) return null;
      const sx = canvas.width / css.width, sy = canvas.height / css.height;
      const x = Math.max(0, Math.ceil((r.x + r.w * 0.1) * sx));
      const y = Math.max(0, Math.ceil((r.y + r.h * 0.1) * sy));
      const w = Math.min(Math.floor(r.w * sx * 0.8), canvas.width - x);
      const h = Math.min(Math.floor(r.h * sy * 0.8), canvas.height - y);
      if (w <= 0 || h <= 0) return null;
      const { data } = canvas.getContext("2d").getImageData(x, y, w, h);
      const colors = new Set();
      for (let i = 0; i < data.length && colors.size < 2; i += 4) {
        if (data[i + 3] > 0) colors.add((data[i] << 16) | (data[i + 1] << 8) | data[i + 2]);
      }
      return colors.size;
    })()`);
    assert.equal(result, 2, surface ? "external SurfaceQuad must render varied opaque pixels" :
      "first Canvas2D frame must contain visible pixels of multiple colors");
  }

  async function canvasSize() {
    return evaluate(`(() => {
      const canvas = document.getElementById("workbench"), rect = canvas.getBoundingClientRect();
      return [rect.width, rect.height, canvas.width, canvas.height, devicePixelRatio];
    })()`);
  }

  async function checkResize(width, height, scale) {
    const { frames } = await read();
    await viewport(width, height, scale);
    const expected = [width, height, width * scale, height * scale, scale];
    await eventually(async () => {
      const dims = await canvasSize();
      return dims.every((value, i) => value === expected[i]) && (await read()).frames > frames;
    }, `Accepted after resize/DPR update to ${width}x${height}@${scale}`);
    await sampleCanvas(false);
  }

  async function assertAxTree() {
    const { nodes } = await call("Accessibility.getFullAXTree");
    const has = (role, name) => nodes.some(node => !node.ignored &&
      node.role?.value === role && (!name || node.name?.value?.includes(name)));
    assert(has("button", "GPU表面"), "Surface Demo button exposed to Chrome AX");
    assert(has("textbox", "多行中文 IME 编辑器") && has("textbox", "单行输入"), "named editor and search field in Chrome AX");
    assert(has("listbox") && has("option"), "virtual list exposed to Chrome AX");
  }

  async function toggleSurface() {
    const before = await evaluate(`(() => {
      const before = ${status};
      document.querySelector(${JSON.stringify(surfaceButton)}).click();
      return before;
    })()`);
    await waitForState("ARIA Invoke enqueued", state => state.axActions > before.axActions);
    return before;
  }

  async function assertSurfaceFrame(frame) {
    const label = await evaluate(`__e2eSurface.presented[${frame - 1}]`);
    assert.equal(label, `Frame ${frame}`, "the Accepted frame must composite the freshly painted SurfaceQuad");
  }

  async function loadFont(family, localNames) {
    const loaded = await evaluate(`(async () => {
      const family = ${JSON.stringify(family)};
      const source = ${JSON.stringify(localNames)}.map(name => 'local("' + name + '")').join(", ");
      const face = new FontFace(family, source);
      const loaded = new Promise(resolve => {
        const onDone = event => {
          if (!event.fontfaces.includes(face)) return;
          document.fonts.removeEventListener("loadingdone", onDone);
          resolve(face.status === "loaded");
        };
        document.fonts.addEventListener("loadingdone", onDone);
      });
      document.fonts.add(face);
      await document.fonts.load('18px "' + family + '"');
      return loaded;
    })()`);
    assert.equal(loaded, true, `${family} must appear in FontFaceSet.loadingdone`);
  }

  async function editorValue() {
    return evaluate(`document.querySelector(${JSON.stringify(editor)})?.textContent`);
  }

  async function focusEditor(fallback) {
    await click(editor);
    await waitForState("editable IME session", state => state.session > 0);
    const mode = await evaluate(`(() => {
      const canvas = document.getElementById("workbench");
      const fallback = document.querySelectorAll(${JSON.stringify(textarea)});
      return [Boolean(canvas.editContext), fallback.length,
        document.activeElement === canvas ? "canvas" :
          document.activeElement === fallback[0] ? "textarea" : "other"];
    })()`);
    assert.deepEqual(mode, fallback ? [false, 1, "textarea"] : [true, 0, "canvas"]);
  }

  async function checkComposition(fallback, text) {
    await focusEditor(fallback);
    const before = await read();
    const original = await editorValue();
    assert.equal(before.discards, 0);
    assert(original && !original.includes(text), "commit text must be absent before composition");
    await call("Input.imeSetComposition", { text: "ni", selectionStart: 2, selectionEnd: 2 });
    await waitForState("marked text committed to the input model", state => state.marked === 1);
    await scrollList(260);
    const during = await waitForState("virtual list scroll during composition", state => state.scroll !== before.scroll);
    assert.deepEqual([during.marked, during.discards, during.session], [1, 0, before.session]);

    await loadFont("WorkbenchDeferredEpoch", ["Times New Roman", "Liberation Serif", "DejaVu Serif", "Noto Serif"]);
    await scrollList(80);
    const deferred = await waitForState("a scrolled frame after font loading while composing",
      state => state.frames > during.frames && state.scroll !== during.scroll);
    assert.deepEqual([deferred.fontEpoch, deferred.marked, deferred.discards], [before.fontEpoch, 1, 0]);

    await call("Input.insertText", { text });
    const after = await waitForState("unmarked IME commit and deferred font epoch",
      state => state.marked === 0 && state.fontEpoch >= before.fontEpoch + 1);
    assert.deepEqual([after.fontEpoch, after.discards, after.session], [before.fontEpoch + 1, 0, before.session]);
    await eventually(async () => {
      const value = await editorValue();
      return value?.includes(text) && value.length === original.length + text.length;
    }, "one committed insertion in Accepted ARIA value");
    await delay(120);
    assert.equal((await read()).fontEpoch, before.fontEpoch + 1, "font epoch advances exactly once");
  }

  async function checkPasteAcrossFocus() {
    const before = await read();
    const at = await point(search);
    const marker = "late-paste";
    const values = () => evaluate(`[${JSON.stringify(editor)}, ${JSON.stringify(search)}]
      .map(selector => document.querySelector(selector).textContent)`);
    const initial = await values();
    await evaluate(`(${pasteDuringFocusChange})(${JSON.stringify({ ...at, marker })})`);
    await waitForState("search field focused after editor paste",
      state => state.frames > before.frames && state.session !== before.session);
    const [editorText, searchText] = await values();
    assert.equal(searchText, initial[1], "a delayed paste must stay out of the next field");
    assert.equal(editorText, initial[0], "inactive editor must ignore a delayed paste");
    // Real keys and the real clipboard: Chrome decides where these events go.
    await call("Input.insertText", { text: marker });
    await evaluate(`(${countClipboardWrites})()`);
    const becomes = (text, writes, name) => eventually(async () =>
      (await values())[1] === text && await evaluate("__clipboardWrites") === writes, name);
    await eventually(async () => (await values())[1].includes(marker), "text in the current field");
    const [, whole] = await values();
    assert.equal(whole.length, initial[1].length + marker.length);
    await editKey("a", "selectAll");
    await editKey("x", "cut");
    await becomes("", 1, "primary+X cuts the field");
    await editKey("v", "paste");
    await becomes(whole, 1, "primary+V pastes what was cut");
    await editKey("a", "selectAll");
    await editKey("c", "copy");
    await becomes(whole, 2, "primary+C copies the field");
    await key("ArrowRight", "ArrowRight", 39);
    await editKey("v", "paste");
    await becomes(whole + whole, 2, "primary+V pastes what was copied");
    assert.equal((await values())[0], initial[0], "the clipboard keys stay out of the other field");
  }

  async function checkPasteAcrossWorkbenchRestart() {
    const beforeFocus = await read();
    await focusEditor(true);
    await waitForState("editor session before restart", state => state.session !== beforeFocus.session);

    const retired = await evaluate(`(async () => {
      const canvas = document.querySelector("#workbench");
      const mirror = document.querySelector("#mirror");
      const target = document.activeElement;
      const clipboard = navigator.clipboard;
      const readText = Object.getOwnPropertyDescriptor(clipboard, "readText");
      const pending = Promise.withResolvers();
      let reads = 0;
      try {
        Object.defineProperty(clipboard, "readText", {
          configurable: true, value: () => { reads++; return pending.promise; },
        });
        // Made up: a real paste carries its text, and only one without text is read late.
        target.dispatchEvent(new ClipboardEvent("paste", { cancelable: true }));
      } finally {
        if (readText) Object.defineProperty(clipboard, "readText", readText);
        else delete clipboard.readText;
      }

      target.blur();
      const blurred = document.activeElement !== target;
      const old = __nbWebHost;
      old.dispose();
      old.dispose();
      const cleaned = old.disposed && !Object.hasOwn(window, "__nbWebHost") &&
        mirror.childElementCount === 0 && !target.isConnected;

      const { startWorkbench } = await import("./app.mjs");
      const wasm = new URL("./web_workbench.wasm", location.href);
      const current = await startWorkbench(canvas, mirror, wasm, { forceTextarea: true });
      window.__e2eFinishRetiredPaste = pending.resolve;
      return { reads, blurred, cleaned, restarted: current !== old && __nbWebHost === current };
    })()`);
    assert.deepEqual(retired, { reads: 1, blurred: true, cleaned: true, restarted: true });

    await focusEditor(true);
    const values = () => evaluate(`[${JSON.stringify(editor)}, ${JSON.stringify(search)}]
      .map(selector => document.querySelector(selector).textContent)`);
    const freshValues = await values();
    const marker = "retired-workbench-paste";
    assert(freshValues.every(value => !value.includes(marker)));
    await evaluate(`(async () => {
      window.__e2eFinishRetiredPaste(${JSON.stringify(marker)});
      delete window.__e2eFinishRetiredPaste;
      await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)));
    })()`);
    assert.deepEqual(await values(), freshValues, "a stale paste cannot edit either field in the remounted workbench");

    const beforeAction = await toggleSurface();
    const afterAction = await waitForState("Accepted SurfaceQuad after restart",
      state => state.frames > beforeAction.frames && state.surface);
    assert.equal(afterAction.axActions, beforeAction.axActions + 1, "one click queues one ARIA action after restart");
  }

  await call("Page.enable");
  await call("Page.addScriptToEvaluateOnNewDocument", { source: `(${trackSurfacePaints})()` });
  await viewport(1160, 760, 1);
  const initial = await load(false);
  await sampleCanvas(false);
  await assertAxTree();
  assert(await evaluate(`Boolean(document.querySelector(
    '#mirror [role="listbox"][aria-setsize="100000"], #mirror [role="listbox"] [role="option"][aria-setsize="100000"]'
  ))`), "ARIA identifies the 100,000-row virtual list");

  const hidden = await scrollFrame();
  assert.equal(hidden.surface, false, "Surface Demo starts closed");
  assert.equal(hidden.surfacePaints, 0, "closed Surface Demo must not paint during startup or list input");

  const opening = await toggleSurface();
  await waitForState("Accepted SurfaceQuad", state => state.frames > opening.frames && state.surface);
  await assertSurfaceFrame(opening.frames + 1);
  await sampleCanvas(true);

  const visible = await scrollFrame();
  await assertSurfaceFrame(visible.frames);

  const closing = await toggleSurface();
  const closed = await waitForState("Surface Demo closed", state => state.frames > closing.frames && !state.surface);
  assert.equal(closed.surfacePaints, closing.surfacePaints, "closing Surface Demo must not paint its canvas");

  await checkResize(1280, 820, 1);
  assert.equal((await read()).surfacePaints, closing.surfacePaints, "closed Surface Demo must not paint after resize");
  await checkResize(1280, 820, 2);
  const beforeScroll = await read();
  const wheelPoint = await point(list);
  // CDP mouseWheel sends pixel deltas. A line-mode event exercises the engine's discrete-wheel inertia.
  await evaluate(`document.getElementById("workbench").dispatchEvent(new WheelEvent("wheel", {
    clientX: ${wheelPoint.x}, clientY: ${wheelPoint.y}, deltaY: 3,
    deltaMode: WheelEvent.DOM_DELTA_LINE, bubbles: true, cancelable: true,
  }))`);
  await waitForState("virtual list moved beyond the wheel delta by inertia",
    state => state.scroll > beforeScroll.scroll + 960);
  const idle = await eventually(async () => {
    const start = await read();
    await delay(120);
    const end = await read();
    return start.raf === end.raf && start.frames === end.frames && start.scroll === end.scroll && end;
  }, "scroll and animation convergence");
  await delay(350);
  const quiet = await read();
  assert.deepEqual([quiet.raf, quiet.frames, quiet.scroll], [idle.raf, idle.frames, idle.scroll],
    "350 ms of idle must schedule zero rAFs and submit zero frames");

  const beforeFont = await read();
  await loadFont("WorkbenchInitialEpoch", ["Arial", "Liberation Sans", "DejaVu Sans", "Noto Sans"]);
  const bumped = await waitForState("Accepted frame with newly loaded font",
    state => state.fontEpoch > beforeFont.fontEpoch && state.frames > beforeFont.frames);
  assert.equal(bumped.fontEpoch, beforeFont.fontEpoch + 1);

  await checkComposition(false, "你好");
  await checkPasteAcrossFocus();

  const expectedPrimary = await evaluate('/Mac|iPhone|iPad|iPod/.test(navigator.platform) ? 8 : 2');
  assert.equal(initial.primary, expectedPrimary, "platform primary modifier");
  const cdpPrimary = expectedPrimary === 8 ? 4 : 2;
  const paletteKey = expectedPrimary === 8 ? "⌘K" : "Ctrl+K";
  assert(await evaluate(`Boolean(document.querySelector('#mirror [role="button"][aria-label="${paletteKey}"]'))`),
    "command palette button shows the host shortcut");
  await focusEditor(false);
  await key("k", "KeyK", 75, cdpPrimary);
  await waitForState("command palette opened by primary+K", state => state.palette === 1);
  await key("Escape", "Escape", 27);
  await waitForState("command palette closed by Escape", state => state.palette === 0);

  await focusEditor(false);
  const copy = await read();
  await key("a", "KeyA", 65, cdpPrimary);
  await key("c", "KeyC", 67, cdpPrimary);
  await waitForState("copy callback from primary+C", state => state.copyCount > copy.copyCount);
  assert.match(await evaluate("__nbWebHost.clipboard()"), /NativeBit Phase 2/, "copy returns selected editor text");

  const p95 = await evaluate("__nbWebHost.p95");
  assert(Number.isFinite(p95) && p95 >= 0, "Canvas2D frame p95 should be available");
  console.log(`Canvas2D frame p95: ${p95.toFixed(2)} ms`);

  await load(true);
  await checkComposition(true, "您好");
  await checkPasteAcrossFocus();
  await checkPasteAcrossWorkbenchRestart();
}

await withChromePage(await chromeExecutable(), exercise);
console.log("WEB_WORKBENCH_E2E_PASS");
