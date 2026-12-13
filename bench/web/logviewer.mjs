import assert from "node:assert/strict";

const usage = "Usage: node bench/web/logviewer.mjs LOOPBACK_URL [--cycles 100]";
const viewport = { width: 1060, height: 720 };
const deviceScaleFactor = 1;

function argumentsFrom(args) {
  const [address, flag, count, ...rest] = args;
  const cycles = flag === undefined ? 0 : Number(count);
  const url = new URL(address);
  if (!["http:", "https:"].includes(url.protocol) || url.username || url.password ||
      !/^(localhost|127(?:\.\d{1,3}){3}|\[::1\])$/.test(url.hostname) ||
      (flag !== undefined && (flag !== "--cycles" || !/^\d+$/.test(count) ||
        !Number.isSafeInteger(cycles) || cycles < 1 || rest.length))) {
    throw new Error(usage);
  }
  return { url: url.href, cycles };
}

function pageCounters() {
  const host = window.__nbWebHost;
  return {
    raf: host.rafCount,
    accepted: host.acceptedFrames,
    liveNodes: host.stat(18),
    layouts: host.stat(19),
    submits: host.stat(20),
    jsHeapBytes: performance.memory?.usedJSHeapSize ?? "N/A",
  };
}

function counterDelta(before, after) {
  return Object.fromEntries(["raf", "accepted", "liveNodes", "layouts", "submits"]
    .map(key => [key, after[key] - before[key]]));
}

async function openLogviewer(page, url) {
  await page.bringToFront();
  await page.goto(url, { waitUntil: "domcontentloaded" });
  // Playwright's waitForFunction adds its own global input listeners to the
  // page. Keep the lifecycle probe independent by waiting in the page itself.
  await page.evaluate(async () => {
    const deadline = performance.now() + 15000;
    while (!window.__nbWebHost?.acceptedFrames) {
      const failure = document.querySelector("#failure:not([hidden])");
      if (failure) throw new Error(failure.textContent);
      if (performance.now() >= deadline) throw new Error("No first Accepted frame");
      await new Promise(resolve => setTimeout(resolve, 10));
    }
  });
}

async function settle(page) {
  await page.evaluate(async () => {
    const host = window.__nbWebHost;
    await document.fonts.ready;
    const deadline = performance.now() + 15000;
    do {
      const before = host.rafCount;
      await new Promise(requestAnimationFrame);
      await new Promise(requestAnimationFrame);
      if (!host.pendingFrame && host.rafCount === before) return;
    } while (performance.now() < deadline);
    throw new Error("Host did not settle");
  });
}

function watchFirstAccepted() {
  const instantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = function (module, imports, ...options) {
    const submit = imports?.host?.submit_frame_ext;
    if (submit) {
      WebAssembly.instantiate = instantiate;
      imports.host.submit_frame_ext = (...args) => {
        const result = submit(...args);
        if (result === 0 && window.__logviewerFirstAcceptedMs === undefined) {
          window.__logviewerFirstAcceptedMs = performance.now();
        }
        return result;
      };
    }
    return instantiate.call(this, module, imports, ...options);
  };
}

async function scrollLogviewer() {
  const warmup = 30;
  const samples = 120;
  const host = window.__nbWebHost;
  const canvas = document.querySelector("#app");
  const list = document.querySelector('#mirror [role="listbox"][aria-label="Log entries"]');
  const rect = list?.getBoundingClientRect();
  if (!rect?.width || !rect.height) throw new Error("Logviewer needs a visible listbox");
  const wheel = {
    clientX: rect.left + rect.width / 2,
    clientY: rect.top + rect.height / 2,
    deltaY: 20,
    deltaMode: 0,
    bubbles: true,
    cancelable: true,
  };
  const firstMirroredRow = () => Number(list.querySelector('[role="option"]')?.getAttribute("aria-posinset"));
  const firstRowBefore = firstMirroredRow();
  const originalRaf = window.requestAnimationFrame;
  const frame = () => new Promise(resolve => originalRaf.call(window, resolve));
  const intervalMs = [];
  const hostJsMs = [];
  const acceptedBefore = host.acceptedFrames;
  let collecting = false;
  window.requestAnimationFrame = callback => originalRaf.call(window, now => {
    const before = host.rafCount;
    const start = performance.now();
    callback(now);
    if (collecting && host.rafCount !== before) hostJsMs.push(performance.now() - start);
  });

  try {
    let previous = await frame();
    for (let index = 0; index < warmup + samples; index++) {
      if (document.hidden || !document.hasFocus()) throw new Error("Keep the benchmark browser in the foreground");
      collecting = index >= warmup;
      canvas.dispatchEvent(new WheelEvent("wheel", wheel));
      const now = await frame();
      if (collecting) intervalMs.push(now - previous);
      previous = now;
    }
  } finally {
    window.requestAnimationFrame = originalRaf;
  }
  const firstRowAfter = firstMirroredRow();
  if (!(firstRowBefore > 0 && firstRowAfter > firstRowBefore) ||
      host.acceptedFrames === acceptedBefore || !hostJsMs.length) {
    throw new Error("Wheel workload did not advance the visible log rows");
  }
  return { warmup, samples, firstRowBefore, firstRowAfter, intervalMs, hostJsMs, submitP95Ms: host.p95 };
}

function p95(samples) {
  const sorted = samples.toSorted((left, right) => left - right);
  return sorted[Math.ceil(sorted.length * 0.95) - 1];
}

function installLifecycleProbe() {
  const listeners = [];
  const { addEventListener, removeEventListener } = EventTarget.prototype;
  const capture = options => typeof options === "boolean" ? options : Boolean(options?.capture);
  function listenerIndex(target, type, callback, options) {
    return listeners.findIndex(entry => entry.target === target && entry.type === type &&
      entry.callback === callback && entry.capture === capture(options));
  }
  EventTarget.prototype.addEventListener = function (type, callback, options) {
    addEventListener.call(this, type, callback, options);
    if (callback && listenerIndex(this, type, callback, options) === -1) {
      listeners.push({ target: this, type, callback, capture: capture(options) });
    }
  };
  EventTarget.prototype.removeEventListener = function (type, callback, options) {
    removeEventListener.call(this, type, callback, options);
    const index = listenerIndex(this, type, callback, options);
    if (index !== -1) listeners.splice(index, 1);
  };

  const observedTargets = new Map();
  const NativeResizeObserver = window.ResizeObserver;
  window.ResizeObserver = class extends NativeResizeObserver {
    observe(target, options) {
      super.observe(target, options);
      if (!observedTargets.has(this)) observedTargets.set(this, new Set());
      observedTargets.get(this).add(target);
    }
    unobserve(target) {
      super.unobserve(target);
      const targets = observedTargets.get(this);
      targets?.delete(target);
      if (targets?.size === 0) observedTargets.delete(this);
    }
    disconnect() {
      super.disconnect();
      observedTargets.delete(this);
    }
  };

  const ownedResources = { shapes: new Set(), icons: new Set() };
  const instantiate = WebAssembly.instantiate;
  WebAssembly.instantiate = function (module, imports, ...options) {
    for (const [resource, allocate, release] of [
      ["shapes", "shape_paragraph", "release_shape"],
      ["icons", "register_r8_icon", "release_icon"],
    ]) {
      const host = imports?.host;
      if (!host?.[allocate]) continue;
      const create = host[allocate], drop = host[release];
      const handles = ownedResources[resource];
      host[allocate] = (...args) => {
        const id = create(...args);
        if (id) handles.add(id >>> 0);
        return id;
      };
      host[release] = (id, ...args) => {
        const result = drop(id, ...args);
        handles.delete(id >>> 0);
        return result;
      };
    }
    return instantiate.call(this, module, imports, ...options);
  };
  window.__logviewerLifecycle = () => ({
    listeners: listeners.length,
    resizeObservers: observedTargets.size,
    shapes: ownedResources.shapes.size,
    icons: ownedResources.icons.size,
  });
}

async function checkCycles(count) {
  const canvas = document.querySelector("#app");
  const mirror = document.querySelector("#mirror");
  const { startApp } = await import(new URL("./js/nb_web_host.mjs", document.baseURI).href);
  const wasmURL = new URL("./web.wasm", document.baseURI);
  let host = window.__nbWebHost;
  const mounted = window.__logviewerLifecycle();
  if (!mounted.listeners || !mounted.resizeObservers || !mounted.shapes) {
    throw new Error("Lifecycle probe did not observe the mounted host");
  }
  let released;
  for (let cycle = 0; cycle <= count; cycle++) {
    const rafBefore = host.rafCount;
    const acceptedBefore = host.acceptedFrames;
    host.dispose();
    await new Promise(requestAnimationFrame);
    released = {
      ...window.__logviewerLifecycle(),
      liveNodes: host.stat(18),
      mirrorChildren: mirror.childElementCount,
      textareas: document.querySelectorAll("textarea[data-nb-ime]").length,
      editContext: Number(Boolean(canvas.editContext)),
      debugHandle: Number(Object.hasOwn(window, "__nbWebHost")),
      pendingFrame: Number(host.pendingFrame),
      rafDelta: host.rafCount - rafBefore,
      acceptedDelta: host.acceptedFrames - acceptedBefore,
    };
    if (!host.disposed || Object.values(released).some(Boolean)) {
      throw new Error(`Disposal ${cycle} left resources: ${JSON.stringify(released)}`);
    }
    if (cycle === count) break;
    const next = await startApp(canvas, mirror, wasmURL, { debugGlobal: "__nbWebHost" });
    if (next === host || next !== window.__nbWebHost || next.acceptedFrames < 1 ||
        next.stat(18) < 1 || !mirror.childElementCount ||
        Number(Boolean(canvas.editContext)) + document.querySelectorAll("textarea[data-nb-ime]").length !== 1) {
      throw new Error(`Remount ${cycle + 1} failed to recreate the Logviewer host`);
    }
    host = next;
  }
  return { count, mounted, released };
}

async function run(browser, url, cycles, result) {
  const page = await browser.newPage({ viewport, deviceScaleFactor });
  page.setDefaultTimeout(15000);
  await page.addInitScript(watchFirstAccepted);
  await openLogviewer(page, url);
  const firstAcceptedMs = await page.evaluate(() => window.__logviewerFirstAcceptedMs);
  assert(Number.isFinite(firstAcceptedMs), "Missing first Accepted timestamp");
  result.firstAcceptedMs = firstAcceptedMs;

  await settle(page);
  const before = await page.evaluate(pageCounters);
  result.counters = { beforeIdle: before };
  assert(before.liveNodes > 0 && before.layouts > 0 && before.submits >= before.accepted,
    "Logviewer must provide stats 18, 19, and 20");
  const idleStart = performance.now();
  await new Promise(resolve => setTimeout(resolve, 10000));
  const after = await page.evaluate(pageCounters);
  const idle = { elapsedMs: performance.now() - idleStart, delta: counterDelta(before, after) };
  result.counters.afterIdle = after;
  result.idle = idle;
  assert.deepEqual([idle.delta.raf, idle.delta.submits, idle.delta.accepted], [0, 0, 0],
    "Idle Logviewer scheduled or submitted frames");

  const scroll = await page.evaluate(scrollLogviewer);
  const afterScroll = await page.evaluate(pageCounters);
  result.counters.afterScroll = afterScroll;
  result.scroll = {
    ...scroll,
    intervalP95Ms: p95(scroll.intervalMs),
    hostJsP95Ms: p95(scroll.hostJsMs),
    delta: counterDelta(after, afterScroll),
  };
  await page.close();

  result.lifecycle = { count: 0 };
  if (cycles) {
    const lifecyclePage = await browser.newPage({ viewport, deviceScaleFactor });
    lifecyclePage.setDefaultTimeout(15000);
    await lifecyclePage.addInitScript(installLifecycleProbe);
    await openLogviewer(lifecyclePage, url);
    await settle(lifecyclePage);
    result.lifecycle = await lifecyclePage.evaluate(checkCycles, cycles);
    await lifecyclePage.close();
  }
}

if (process.argv[2] === "--help") {
  console.log(usage);
} else {
  let options;
  try {
    options = argumentsFrom(process.argv.slice(2));
  } catch {
    console.error(usage);
    process.exitCode = 2;
  }
  if (options) {
    const { chromium, webkit } = await import("playwright");
    const { url, cycles } = options;
    const runs = [];
    for (const engine of [chromium, webkit]) {
      const result = { engine: engine.name() };
      runs.push(result);
      let browser;
      try {
        browser = await engine.launch({ headless: false });
        result.version = browser.version();
        await run(browser, url, cycles, result);
        result.ok = true;
      } catch (error) {
        Object.assign(result, { ok: false, error: error.message });
        process.exitCode = 1;
      } finally {
        await browser?.close();
      }
    }
    console.log(JSON.stringify({ url, viewport, deviceScaleFactor, runs }));
  }
}
