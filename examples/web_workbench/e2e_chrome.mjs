import assert from "node:assert/strict";
import { spawn } from "node:child_process";
import { constants } from "node:fs";
import { access, mkdtemp, readFile, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { delimiter, join } from "node:path";
import { setTimeout as delay } from "node:timers/promises";

const [url] = process.argv.slice(2);
assert(url, "Usage: node examples/web_workbench/e2e_chrome.mjs <workbench-url>");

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

async function openSocket(endpoint) {
  const socket = new WebSocket(endpoint);
  try {
    await new Promise((resolve, reject) => {
      const complete = (error) => {
        clearTimeout(timer);
        if (error) reject(error);
        else resolve();
      };
      const timer = setTimeout(() => complete(new Error("CDP socket connection timed out")), 5000);
      socket.addEventListener("open", () => complete(), { once: true });
      socket.addEventListener("error", () => complete(new Error("CDP socket failed to connect")), { once: true });
      socket.addEventListener("close", () => complete(new Error("CDP socket closed during connect")), { once: true });
    });
  } catch (error) {
    socket.close();
    throw error;
  }
  return socket;
}

function cdp(socket) {
  let nextId = 0;
  const pending = new Map();
  socket.addEventListener("message", ({ data }) => {
    const response = JSON.parse(data);
    pending.get(response.id)?.(response);
  });
  return function call(method, params = {}) {
    assert.equal(socket.readyState, WebSocket.OPEN, `CDP disconnected before ${method}`);
    return new Promise((resolve, reject) => {
      const id = ++nextId;
      const timeout = setTimeout(() => {
        pending.delete(id);
        reject(new Error(`${method} timed out`));
      }, 10_000);
      pending.set(id, response => {
        pending.delete(id);
        clearTimeout(timeout);
        if (response.error) reject(new Error(`${method}: ${response.error.message}`));
        else resolve(response.result);
      });
      socket.send(JSON.stringify({ id, method, params }));
    });
  };
}

const editor = '#mirror [role="textbox"][aria-multiline="true"]';
const list = '#mirror [role="listbox"]';
const surfaceButton = '#mirror [role="button"][aria-label*="GPU表面"]';
const textarea = "textarea[data-nb-ime]";
const status = `(() => {
  const h = __nbWebHost;
  return {
    frames: h.stat(0), fontEpoch: h.stat(1), discards: h.stat(2),
    axRev: h.stat(3), axNodes: h.stat(4), marked: h.stat(5), palette: h.stat(7),
    scroll: h.stat(8), session: h.stat(12), caps: h.stat(13), primary: h.stat(14),
    raf: h.rafCount, copyCount: h.copyCount, axActions: h.axActionCount,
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

  async function key(key, code, windowsVirtualKeyCode, modifiers = 0) {
    const params = { key, code, windowsVirtualKeyCode, modifiers };
    await call("Input.dispatchKeyEvent", { type: "rawKeyDown", ...params });
    await call("Input.dispatchKeyEvent", { type: "keyUp", ...params });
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
    assert(has("textbox") && has("listbox") && has("option"), "workbench editor and virtual list exposed to Chrome AX");
  }

  async function toggleSurface() {
    const { axActions } = await read();
    await evaluate(`document.querySelector(${JSON.stringify(surfaceButton)}).click()`);
    await waitForState("ARIA Invoke enqueued", state => state.axActions > axActions);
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

  await viewport(1160, 760, 1);
  const initial = await load(false);
  await sampleCanvas(false);
  await assertAxTree();
  assert(await evaluate(`Boolean(document.querySelector(
    '#mirror [role="listbox"][aria-setsize="100000"], #mirror [role="listbox"] [role="option"][aria-setsize="100000"]'
  ))`), "ARIA identifies the 100,000-row virtual list");

  await toggleSurface();
  await eventually(() => evaluate("Boolean(__nbWebHost.surfaceRect)"), "Accepted SurfaceQuad");
  await sampleCanvas(true);
  await toggleSurface();
  await eventually(() => evaluate("!__nbWebHost.surfaceRect"), "Surface Demo closed");

  await checkResize(1280, 820, 1);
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

  const expectedPrimary = await evaluate('/Mac|iPhone|iPad|iPod/.test(navigator.platform) ? 8 : 2');
  assert.equal(initial.primary, expectedPrimary, "platform primary modifier");
  const cdpPrimary = expectedPrimary === 8 ? 4 : 2;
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
}

const binary = await chromeExecutable();
const profile = await mkdtemp(join(tmpdir(), "nativebit-workbench-chrome-"));
const chrome = spawn(binary, [
  "--headless", "--remote-debugging-address=127.0.0.1", "--remote-debugging-port=0",
  `--user-data-dir=${profile}`, "--no-first-run", "--no-default-browser-check",
  ...(process.platform === "linux" ? ["--no-sandbox"] : []), "about:blank",
], { stdio: ["ignore", "ignore", "pipe"] });
let stderr = "";
chrome.stderr.on("data", chunk => { stderr = (stderr + chunk).slice(-8000); });
const closed = new Promise(resolve => {
  chrome.once("exit", resolve);
  chrome.once("error", error => { stderr += error.message; resolve(); });
});

let socket;
try {
  const port = await eventually(async () => {
    assert.equal(chrome.exitCode, null, "Chrome exited before opening its debugging port");
    const file = await readFile(join(profile, "DevToolsActivePort"), "utf8")
      .catch(error => { if (error.code !== "ENOENT") throw error; });
    return file?.split("\n")[0];
  }, "Chrome debugging port");
  const targets = await (await fetch(`http://127.0.0.1:${port}/json/list`, {
    signal: AbortSignal.timeout(3000),
  })).json();
  const page = targets.find(target => target.type === "page");
  assert(page, "Chrome opened no page target");
  socket = await openSocket(page.webSocketDebuggerUrl);
  await exercise(cdp(socket));
  console.log("WEB_WORKBENCH_E2E_PASS");
} catch (error) {
  if (stderr) console.error(stderr);
  throw error;
} finally {
  socket?.close();
  chrome.kill();
  const force = setTimeout(() => chrome.kill("SIGKILL"), 3000);
  await closed;
  clearTimeout(force);
  await rm(profile, { force: true, recursive: true, maxRetries: 3 });
}
