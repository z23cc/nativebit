import { createMirror } from "../../web/js/nb_aria_mirror.mjs";
import { createRenderer } from "../../web/js/nb_canvas_renderer.mjs";
import { connectFetchSse } from "./nb_fetch_sse.mjs";
import { createInput, startClipboardWrite } from "../../web/js/nb_input_ime.mjs";
import { createShaper } from "../../web/js/nb_text_shaper.mjs";
import { AX_VERSION } from "../../web/js/nb_wire.mjs";

const importFallbacks = {
  submit_frame_ext: 4,
  command_copy: 2,
  // A zero-line packed metrics header lets MoonBit abandon the frame cleanly.
  shape_read_metrics_u16: "\0".repeat(6),
  shape_caret_x: NaN,
  shape_utf16_for_x: -1,
  shape_glyph_utf16_for_x: -1,
};
const primitives = ["load", "mount", "dispatch", "flush", "drain", "dispose", "close"];
const abi = [
  "scope_child", "scope_dispose", "create_box", "create_text", "set_text", "set_style",
  "set_visible", "register_action", "mount_vlist", "vlist_set_rows_json",
  "vlist_set_synthetic_count", "vlist_set_selected", "open_form", "close_form", "bind_field",
  "bind_secret_field", "submit_form", "resolve_conflict", "resolve_frozen", "form_status_json",
  "bind_focus_scope", "bind_keymap",
];
// A module built before focus scopes and keymaps lacks these two. It still
// loads; a bundle that uses them fails its mount instead.
const optionalAbi = new Set(["bind_focus_scope", "bind_keymap"]);

/** Binds a fresh app.bundle.js instance to a Wasm instance. All strings cross
 *  via Wasm-GC's JS string builtins. mount() is separate so the browser can
 *  install its input and renderer before first publication.
 */
export async function instantiateTsxApp(bytes, {
  app, templatesJson, imports, now = () => performance.now(), wake = () => {},
}) {
  const queue = [], streams = new Set();
  const platform = { ...imports, monotonic_ms: now };
  const host = Object.create(null);
  const appHost = Object.create(null);
  let exports, bundle = app, closed = false, busy = false, failures = [];
  let fatalImport = false, recoverableError = false;
  // A JS exception must leave Wasm via a return value so it can reopen its
  // reentrancy and frame gates before the caller sees the original exception.
  const guarded = (fn, fallback, recoverable = false) => (...args) => {
    try { return fn(...args); }
    catch (error) {
      failures.push(error);
      fatalImport ||= !recoverable;
      return fallback;
    }
  };
  function checkImports() {
    if (!failures.length) return;
    const [first, ...rest] = failures;
    failures = [];
    recoverableError = !fatalImport;
    fatalImport = false;
    throw rest.length ? new AggregateError([first, ...rest], "TSX host callbacks failed") : first;
  }
  for (const [name, fn] of Object.entries(platform)) {
    if (typeof fn !== "function") throw new TypeError("Invalid host import: " + name);
    const fallback = Object.hasOwn(importFallbacks, name) ? importFallbacks[name] : 0;
    const invoke = guarded(fn, fallback);
    // Once an import has failed, preserve cleanup and skip presentation and
    // shape queries that may reference the fallback shape ID.
    const skipAfterFailure = name === "submit_frame_ext" || name === "publish_ax_snapshot" ||
      name.startsWith("shape_");
    host[name] = skipAfterFailure
      ? (...args) => fatalImport ? fallback : invoke(...args)
      : invoke;
  }
  for (const name of primitives) {
    if (typeof app?.[name] !== "function") throw new TypeError("Missing bundle primitive: " + name);
    host["nb_app_" + name] = guarded((...args) => bundle[name](...args), -3, name === "flush");
  }
  host.nb_app_load = guarded(meta => bundle.load(appHost, meta), -3);
  host.nb_app_drain = guarded(budget => {
    try {
      const started = host.monotonic_ms();
      // A task enqueued during this drain waits for the next pass.
      const count = Math.min(queue.length, 64);
      for (let i = 0; i < count && !closed &&
          (!i || host.monotonic_ms() - started < (budget || 4)); i++) {
        queue.shift()(appHost);
      }
      return closed ? 0 : bundle.drain(budget);
    } finally {
      if (queue.length) requestWork();
    }
  }, -3, true);

  const module = bytes instanceof WebAssembly.Module ? bytes : await WebAssembly.compile(bytes, {
    builtins: ["js-string"], importedStringConstants: "_",
  });
  exports = (await WebAssembly.instantiate(module, { host })).exports;
  for (const entry of abi) {
    const name = "nb_rt_" + entry;
    if (typeof exports[name] !== "function") {
      if (!optionalAbi.has(entry)) throw new TypeError("Missing Wasm export: " + name);
      // The call fails the mount, and the caller learns which export is missing.
      appHost[name] = () => {
        failures.push(new TypeError("Missing Wasm export: " + name));
        return -3;
      };
      continue;
    }
    appHost[name] = exports[name];
  }
  Object.freeze(appHost);

  function requestWork() {
    if (closed) return;
    exports.nb_tsx_request_work();
    wake();
  }

  function enqueue(job) {
    if (closed) return false;
    queue.push(job);
    requestWork();
    return true;
  }

  function connectSse(url, options = {}) {
    if (closed) throw new Error("TSX session closed");
    let cancelled = false;
    const deferred = callback => callback && ((...args) => enqueue(host => {
      if (!cancelled) callback(...args, host);
    }));
    const client = connectFetchSse(url, {
      ...options,
      onEvent: deferred(options.onEvent),
      onOpen: deferred(options.onOpen),
      onError: deferred(options.onError),
      onAuthFailure: deferred(options.onAuthFailure),
    });
    const stream = {
      done: client.done,
      get lastEventId() { return client.lastEventId; },
      close() {
        cancelled = true;
        client.close();
      },
    };
    streams.add(stream);
    const remove = () => streams.delete(stream);
    stream.done.then(remove, remove);
    return stream;
  }

  function releaseBundle() {
    try {
      exports.nb_tsx_dispose();
      checkImports();
    } finally {
      bundle = null;
    }
  }

  // A DOM focus transfer can run synchronously inside a Wasm callback.
  let pendingFocus;
  function enter(operation) {
    if (closed) return -1;
    if (busy) return -6;
    busy = true;
    recoverableError = false;
    try {
      const result = operation();
      checkImports();
      return result;
    } finally {
      try {
        while (!closed && pendingFocus !== undefined) {
          const focused = pendingFocus;
          pendingFocus = undefined;
          exports.nb_tsx_push_window_focus?.(focused);
          if (focused) exports.nb_tsx_sync_input?.();
          checkImports();
          wake();
        }
      } finally {
        busy = false;
        if (closed) releaseBundle();
      }
    }
  }

  return {
    exports, enqueue, connectSse,
    mount: (primaryMod = 2) => enter(() => exports.nb_tsx_mount(templatesJson, primaryMod)),
    syncInput: typeof exports.nb_tsx_sync_input === "function"
      ? () => busy && pendingFocus !== undefined ? 1 : enter(() => exports.nb_tsx_sync_input()) : undefined,
    dispatchActivation: typeof exports.nb_tsx_dispatch_activation === "function"
      ? () => enter(() => exports.nb_tsx_dispatch_activation()) : undefined,
    finishCopy: typeof exports.nb_tsx_finish_copy === "function"
      ? (id, code, generation) => enter(() => exports.nb_tsx_finish_copy(id, code, generation)) : undefined,
    step: (width, height, scale = 1) => enter(() => exports.nb_tsx_step(width, height, scale)),
    push(name, ...args) {
      if (busy && name === "push_window_focus") {
        pendingFocus = args[0];
        return;
      }
      return enter(() => {
        const fn = exports["nb_tsx_" + name];
        if (!fn && name === "push_window_focus") return;
        if (typeof fn !== "function" || (!name.startsWith("push_") && name !== "font_ready")) {
          throw new TypeError("Unknown TSX input: " + name);
        }
        const result = fn(...args);
        wake();
        return result;
      });
    },
    stat: kind => exports.nb_tsx_stat(kind),
    get appJsCalls() { return exports.nb_tsx_stat(5); },
    get bundleCalls() { return exports.nb_tsx_stat(10); },
    get recoverableError() { return recoverableError; },
    dispose() {
      if (closed) return;
      closed = true;
      queue.length = 0;
      for (const stream of streams) stream.close();
      streams.clear();
      if (!busy) releaseBundle();
    },
  };
}

/** Mounts a TSX bundle on a browser canvas. Supply the bundle's default export
 *  as app and the matching row_templates.ir.json as templatesJson.
 *
 *  Frames are scheduled only on demand: input, wake(), or a step that asks for
 *  another. beforeStep runs ahead of every step, so the page can feed the
 *  module what arrived since the last one; returning true asks for one more
 *  frame. afterStep runs once a step is through, so the page can act on what
 *  it left (send its requests, arm a timer) without another frame. Their
 *  exceptions go to onError. rafCount counts the frames scheduled.
 */
export async function startTsxApp(canvas, mirror, wasmURL, {
  app, templatesJson, forceTextarea = false, onError, beforeStep, afterStep,
} = {}) {
  const view = canvas.ownerDocument.defaultView;
  const response = await view.fetch(wasmURL);
  if (!response.ok) throw new Error("Wasm download failed (" + response.status + ")");
  const bytes = await response.arrayBuffer();
  const now = () => view.performance.now();
  const reportError = onError ?? (error => view.reportError(error));
  const fonts = canvas.ownerDocument.fonts;
  const shaper = createShaper(), renderer = createRenderer(canvas, shaper);
  let session, input, ax, observer, resolution, lastSize;
  let pending = 0, rafCount = 0, disposed = false, stepping = false;
  const push = (name, ...args) => {
    if (disposed || !session) return;
    if (name === "nb_wb_push_scroll") args[7] = now();
    if (name === "nb_wb_push_ax_action") args.splice(1, 1);
    // A key push returns its tier, so the input layer can claim a keymap hit.
    const result = session.push(name.slice("nb_wb_".length), ...args);
    if ((name === "nb_wb_push_pointer" && args[2] === 2) ||
        (name === "nb_wb_push_ax_action" && args[0] === 1) ||
        (name === "nb_wb_push_key" && args[2] === 0)) {
      const rc = session.dispatchActivation?.();
      if (rc < 0) reportError(Object.assign(new Error("TSX activation refused (" + rc + ")"), { code: rc }));
    }
    return result;
  };
  function wake() {
    if (disposed || pending) return;
    rafCount++;
    pending = view.requestAnimationFrame(step);
  }
  function size() {
    const { width, height } = canvas.getBoundingClientRect();
    return [Math.max(1, width), Math.max(1, height), view.devicePixelRatio || 1];
  }
  function resize() {
    if (size().some((value, index) => value !== lastSize[index])) wake();
  }
  // A page hook's exception is the page's: it is reported and never read as
  // a session failure. A hook may dispose the app.
  function hook(fn) {
    try {
      return fn() === true;
    } catch (error) {
      reportError(error);
      return false;
    }
  }
  function step() {
    pending = 0;
    if (disposed) return;
    lastSize = size();
    const more = beforeStep ? hook(beforeStep) : false;
    if (disposed) return;
    stepping = true;
    try {
      const demand = session.step(...lastSize);
      if (demand < 0) reportError(Object.assign(new Error("TSX step refused (" + demand + ")"), { code: demand }));
      if (demand >= 0 && session.stat(3) !== 1) input.frameSettled();
      if (demand > 0 || more) wake();
    } catch (error) {
      if (!session.recoverableError) {
        dispose();
        throw error;
      }
      reportError(error);
    } finally {
      stepping = false;
      if (disposed) release();
    }
    if (!disposed && afterStep) hook(afterStep);
  }

  function watchScale() {
    resolution = view.matchMedia(`(resolution: ${view.devicePixelRatio}dppx)`);
    resolution.addEventListener("change", scaleChanged, { once: true });
  }
  function scaleChanged() {
    watchScale();
    wake();
  }
  const loaded = new WeakSet(Array.from(fonts).filter(face => face.status === "loaded"));
  async function fontLoading() {
    await fonts.ready;
    if (disposed) return;
    let family;
    for (const face of fonts) {
      if (face.status !== "loaded" || loaded.has(face) || face.family.startsWith("nb-app-face-")) continue;
      loaded.add(face);
      family ??= face.family;
    }
    if (family) {
      shaper.setFontFamily(session.stat(1) + 1, family);
      session.push("font_ready");
    }
  }
  function release() {
    renderer.dispose();
    input?.dispose();
    ax?.dispose();
  }
  function dispose() {
    if (disposed) return;
    disposed = true;
    view.cancelAnimationFrame(pending);
    observer?.disconnect();
    resolution?.removeEventListener("change", scaleChanged);
    fonts.removeEventListener("loading", fontLoading);
    try {
      session?.dispose();
    } finally {
      if (!stepping) release();
    }
  }

  try {
    input = createInput(canvas, push, { mirror, forceTextarea, pasteWhileImeInactive: true, scriptKeymap: true });
    ax = createMirror(mirror, input);
    ax.negotiate(AX_VERSION);
    session = await instantiateTsxApp(bytes, {
      app, templatesJson, now, wake,
      imports: {
        ...shaper.imports, ...renderer.imports, ...input.imports,
        publish_ax_snapshot: ax.publish_ax_snapshot, ax_stage_value: ax.ax_stage_value,
        command_copy(id, _, text, generation) {
          if (disposed || !session?.finishCopy) return 2;
          return startClipboardWrite(view.navigator, text, code => {
            if (disposed) return;
            session.finishCopy(id, code, generation);
            wake();
          });
        },
      },
    });
    input.setFocusSync(session.syncInput);
    const platform = view.navigator.userAgentData?.platform || view.navigator.platform;
    const rc = session.mount(/Mac|iPhone|iPad|iPod/i.test(platform) ? 8 : 2);
    if (rc) throw new Error("TSX mount failed (" + rc + ")");
    if (pending) view.cancelAnimationFrame(pending);
    step();
    observer = new view.ResizeObserver(resize);
    observer.observe(canvas);
    watchScale();
    fonts.addEventListener("loading", fontLoading);

    return {
      exports: session.exports, stat: session.stat, enqueue: session.enqueue,
      connectSse: session.connectSse, registerSurface: renderer.registerSurface, wake, dispose,
      get appJsCalls() { return session.appJsCalls; },
      get bundleCalls() { return session.bundleCalls; },
      get rafCount() { return rafCount; },
    };
  } catch (error) {
    dispose();
    throw error;
  }
}
