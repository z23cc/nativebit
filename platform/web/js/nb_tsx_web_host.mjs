import { createMirror } from "./nb_aria_mirror.mjs";
import { createRenderer } from "./nb_canvas_renderer.mjs";
import { connectFetchSse } from "./nb_fetch_sse.mjs";
import { createInput } from "./nb_input_ime.mjs";
import { createShaper } from "./nb_text_shaper.mjs";

const primitives = ["load", "mount", "dispatch", "flush", "drain", "dispose", "close"];
const abi = [
  "scope_child", "scope_dispose", "create_box", "create_text", "set_text", "set_style",
  "set_visible", "register_action", "mount_vlist", "vlist_set_rows_json",
  "vlist_set_synthetic_count", "vlist_set_selected", "open_form", "close_form", "bind_field",
  "bind_secret_field", "submit_form", "resolve_conflict", "resolve_frozen", "form_status_json",
];

/** Binds a fresh app.bundle.js instance to a Wasm instance. All strings cross
 *  via Wasm-GC's JS string builtins. mount() is separate so the browser can
 *  install its input and renderer before first publication.
 */
export async function instantiateTsxApp(bytes, {
  app, templatesJson, imports, now = () => performance.now(), wake = () => {},
}) {
  const queue = [], streams = new Set();
  const host = { ...imports, monotonic_ms: now };
  const appHost = Object.create(null);
  let exports, bundle = app, closed = false, busy = false, failures = [];
  // A JS exception must leave Wasm via a return value so it can reopen its
  // reentrancy and frame gates before the caller sees the original exception.
  const guarded = (fn, fallback) => (...args) => {
    try { return fn(...args); }
    catch (error) { failures.push(error); return fallback; }
  };
  function checkImports() {
    if (!failures.length) return;
    const [first, ...rest] = failures;
    failures = [];
    throw rest.length ? new AggregateError([first, ...rest], "TSX host callbacks failed") : first;
  }
  if (host.publish_ax_snapshot) host.publish_ax_snapshot = guarded(host.publish_ax_snapshot);
  if (host.submit_frame_ext) host.submit_frame_ext = guarded(host.submit_frame_ext, 4);
  for (const name of primitives) {
    if (typeof app?.[name] !== "function") throw new TypeError("Missing bundle primitive: " + name);
    host["nb_app_" + name] = guarded((...args) => bundle[name](...args), -3);
  }
  host.nb_app_load = guarded(meta => bundle.load(appHost, meta), -3);
  host.nb_app_drain = guarded(budget => {
    const started = now();
    // A task enqueued during this drain waits for the next pass.
    const count = Math.min(queue.length, 64);
    for (let i = 0; i < count && !closed && (!i || now() - started < (budget || 4)); i++) {
      queue.shift()(appHost);
    }
    if (closed) return 0;
    if (queue.length) requestWork();
    return bundle.drain(budget);
  }, -3);

  const module = bytes instanceof WebAssembly.Module ? bytes : await WebAssembly.compile(bytes, {
    builtins: ["js-string"], importedStringConstants: "_",
  });
  exports = (await WebAssembly.instantiate(module, { host })).exports;
  for (const entry of abi) {
    const name = "nb_rt_" + entry;
    if (typeof exports[name] !== "function") throw new TypeError("Missing Wasm export: " + name);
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

  function enter(operation) {
    if (closed) return -1;
    if (busy) return -6;
    busy = true;
    try {
      const result = operation();
      checkImports();
      return result;
    } finally {
      busy = false;
      if (closed) releaseBundle();
    }
  }

  return {
    exports, enqueue, connectSse,
    mount: (primaryMod = 2) => enter(() => exports.nb_tsx_mount(templatesJson, primaryMod)),
    step: (width, height, scale = 1) => enter(() => exports.nb_tsx_step(width, height, scale)),
    push(name, ...args) {
      return enter(() => {
        const fn = exports["nb_tsx_" + name];
        if (typeof fn !== "function" || (!name.startsWith("push_") && name !== "font_ready")) {
          throw new TypeError("Unknown TSX input: " + name);
        }
        const result = fn(...args);
        if (name === "push_ime_commit" || name === "push_paste" ||
            (name === "push_key" && (result === 2 || result === 3 || result === 8)) ||
            (name === "push_ax_action" && args[0] === 3)) requestWork();
        wake();
        return result;
      });
    },
    stat: kind => exports.nb_tsx_stat(kind),
    get appJsCalls() { return exports.nb_tsx_stat(5); },
    get bundleCalls() { return exports.nb_tsx_stat(10); },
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
 */
export async function startTsxApp(canvas, mirror, wasmURL, {
  app, templatesJson, forceTextarea = false,
} = {}) {
  const view = canvas.ownerDocument.defaultView;
  const response = await view.fetch(wasmURL);
  if (!response.ok) throw new Error("Wasm download failed (" + response.status + ")");
  const bytes = await response.arrayBuffer();
  const now = () => view.performance.now();
  const fonts = canvas.ownerDocument.fonts;
  const shaper = createShaper(), renderer = createRenderer(canvas, shaper);
  let session, input, ax, observer, resolution, pending = 0, disposed = false, stepping = false;
  const push = (name, ...args) => {
    if (disposed || !session) return;
    if (name === "nb_wb_push_scroll") args[7] = now();
    if (name === "nb_wb_push_ax_action") args.splice(1, 1);
    session.push(name.slice("nb_wb_".length), ...args);
  };
  function wake() {
    if (!disposed && !pending) pending = view.requestAnimationFrame(step);
  }
  function step() {
    pending = 0;
    if (disposed) return;
    const { width, height } = canvas.getBoundingClientRect();
    stepping = true;
    try {
      const demand = session.step(Math.max(1, width), Math.max(1, height), view.devicePixelRatio || 1);
      if (demand < 0) throw new Error("TSX step failed (" + demand + ")");
      if (demand) wake();
    } catch (error) {
      dispose();
      throw error;
    } finally {
      stepping = false;
      if (disposed) release();
    }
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
      if (face.status !== "loaded" || loaded.has(face)) continue;
      loaded.add(face);
      family ??= face.family;
    }
    if (family) {
      shaper.setFontFamily(session.stat(1) + 1, family);
      session.push("font_ready");
    }
  }
  function release() {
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
    input = createInput(canvas, push, { forceTextarea });
    ax = createMirror(mirror, push);
    ax.negotiate(5);
    session = await instantiateTsxApp(bytes, {
      app, templatesJson, now, wake,
      imports: {
        ...shaper.imports, ...renderer.imports, ...input.imports,
        publish_ax_snapshot: ax.publish_ax_snapshot, ax_stage_value: ax.ax_stage_value,
      },
    });
    const platform = view.navigator.userAgentData?.platform || view.navigator.platform;
    const rc = session.mount(/Mac|iPhone|iPad|iPod/i.test(platform) ? 8 : 2);
    if (rc) throw new Error("TSX mount failed (" + rc + ")");
    step();
    observer = new view.ResizeObserver(wake);
    observer.observe(canvas);
    watchScale();
    fonts.addEventListener("loading", fontLoading);

    return {
      exports: session.exports, stat: session.stat, enqueue: session.enqueue,
      connectSse: session.connectSse, registerSurface: renderer.registerSurface, dispose,
      get appJsCalls() { return session.appJsCalls; },
      get bundleCalls() { return session.bundleCalls; },
    };
  } catch (error) {
    dispose();
    throw error;
  }
}
