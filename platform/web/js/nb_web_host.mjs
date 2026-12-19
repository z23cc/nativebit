import { createRenderer } from "./nb_canvas_renderer.mjs";
import { createShaper } from "./nb_text_shaper.mjs";
import { createInput, startClipboardWrite } from "./nb_input_ime.mjs";
import { createMirror } from "./nb_aria_mirror.mjs";

const missingNbaxOptIn = version => `NBAX v${version} roles used without nbax_v${version} opt-in`;

// Arm before startApp, as with inspectFrames.
const actionInspections = new WeakMap();
export function inspectActions(canvas) {
  const state = {};
  actionInspections.set(canvas, state);
  return Object.freeze({
    read: () => state.session?.read() ?? null,
    updates: () => state.session?.updates() ?? null,
    layout: () => state.session?.layout() ?? null,
    invoke(id) {
      if (!state.session) throw new Error("Action invocation is unavailable");
      state.session.invoke(id);
    },
  });
}

function readUpdates(readJson) {
  const invalid = "Invalid nb_view_updates_json counters";
  let rows;
  try { rows = JSON.parse(readJson()); }
  catch (error) { throw new Error(invalid, { cause: error }); }
  if (!Array.isArray(rows)) throw new Error(invalid);
  const ids = new Set();
  return rows.map(row => {
    if (!row) throw new Error(invalid);
    const { id, builds, reuses, last } = row;
    if (typeof id !== "string" || !id.trim() || ids.has(id) ||
        ![builds, reuses].every(n => Number.isSafeInteger(n) && n >= 0) ||
        ![null, "cold", "inputsChanged", "reused"].includes(last)) throw new Error(invalid);
    ids.add(id);
    return { id, builds, reuses, last };
  });
}

function readActions(readJson) {
  const invalid = "Invalid nb_actions_json action catalog";
  let rows;
  try { rows = JSON.parse(readJson()); }
  catch (error) { throw new Error(invalid, { cause: error }); }
  if (!Array.isArray(rows)) throw new Error(invalid);
  const ids = new Set();
  return rows.map(row => {
    if (!row) throw new Error(invalid);
    const { id, title, context, shortcut, enabled } = row;
    if (![id, title, context, shortcut].every(value => typeof value === "string") ||
        !id.trim() || ids.has(id) || typeof enabled !== "boolean") throw new Error(invalid);
    ids.add(id);
    return { id, title, context, shortcut, enabled };
  });
}

/**
 * Load a NativeBit Web entry module (WEB_ABI.md §3) and drive it on `canvas`, mirroring
 * accessibility nodes into `mirror`. Resolves after the first Accepted frame with a handle
 * whose idempotent `dispose()` stops frames and listeners, releases the Wasm session,
 * input and mirror, and unmounts `debugGlobal`. A failed start cleans up before rejecting.
 *
 * Options: `forceTextarea` selects the textarea IME route; `initArgs` are appended to
 * `nb_wb_init`; `setup(context)` may return `{ beforeStep, debug }`, where `beforeStep`
 * runs before the first frame and every step and `debug` holds extra handle properties;
 * `debugGlobal` names a window property that exposes the handle until disposal.
 */
export async function startApp(canvas, mirror, wasmURL, {
  forceTextarea = false, initArgs = [], setup, debugGlobal,
} = {}) {
  const view = canvas.ownerDocument.defaultView;
  const actionInspection = actionInspections.get(canvas);
  let actionSession;
  if (debugGlobal && Object.getOwnPropertyDescriptor(view, debugGlobal)?.configurable === false) {
    throw new TypeError("Cannot redefine property: " + debugGlobal);
  }
  const response = await view.fetch(wasmURL);
  if (!response.ok) throw new Error("Wasm download failed (" + response.status + ")");
  const module = await WebAssembly.compile(await response.arrayBuffer(), {
    builtins: ["js-string"], importedStringConstants: "_",
  });
  let signal = false, wasm, pending = 0, rafCount = 0, copyCount = 0, axActionCount = 0, accepted = 0;
  let commandCopyCount = 0;
  let disposed = false, stepping = false, observer = null, scaleQuery = null, mirrorHost = null, hooks = {};
  const push = (name, ...args) => {
    if (disposed) return;
    // A Signal key push returns its tier, so the input layer can claim a keymap hit.
    const result = wasm[name](...args);
    if (name === "nb_wb_push_ax_action") axActionCount++;
    wake();
    return result;
  };
  const fonts = canvas.ownerDocument.fonts;
  const shaper = createShaper(), renderer = createRenderer(canvas, shaper);
  const input = createInput(canvas, push, { forceTextarea });

  function size() {
    const rect = canvas.getBoundingClientRect();
    return [Math.max(1, rect.width), Math.max(1, rect.height), view.devicePixelRatio || 1];
  }
  let lastSize = size();
  function wake() {
    if (!pending && !disposed) pending = view.requestAnimationFrame(step);
  }
  function step(now) {
    pending = 0;
    if (disposed) return;
    rafCount++;
    lastSize = size();
    hooks.beforeStep?.();
    if (disposed) return;
    stepping = true;
    try {
      const demand = wasm.nb_wb_step(now, ...lastSize);
      // The -2/-3/-4 NBAX refusal is the Elm step contract only. A Signal
      // entry returns its ABI codes there (-2 write gate, -3 invalid arg,
      // -4 secret boundary, ...), which must not read as a version error.
      if (!signal && demand <= -2 && demand >= -4) {
        handle.dispose();
        throw new Error(missingNbaxOptIn(-demand));
      }
      if (demand < 0) {
        if (signal) {
          handle.dispose();
          throw new Error("Signal step refused (" + demand + ")");
        }
        throw new Error("reentrant NativeBit step");
      }
      // A Signal Retry keeps the frame in flight, and with it any focus change.
      if (!signal || wasm.nb_wb_input_settled() === 1) input.frameSettled();
      if (demand) wake();
    } finally {
      stepping = false;
      if (disposed) release();
    }
  }
  const resize = () => {
    if (size().some((v, i) => v !== lastSize[i])) wake();
  };
  function onScale() {
    watchScale();
    resize();
  }
  function watchScale() {
    scaleQuery = view.matchMedia(`(resolution: ${view.devicePixelRatio}dppx)`);
    scaleQuery.addEventListener("change", onScale, { once: true });
  }
  // Retain the FontFaceSet. WebKit can resolve ready without firing loadingdone.
  const loaded = new WeakSet(Array.from(fonts).filter(face => face.status === "loaded"));
  async function onFontsLoading() {
    await fonts.ready;
    if (disposed) return;
    let family;
    for (const face of fonts) {
      if (face.status !== "loaded" || loaded.has(face)) continue;
      loaded.add(face);
      family ??= face.family;
    }
    if (family) {
      shaper.setFontFamily(wasm.nb_wb_debug_stat(1) + 1, family);
      push("nb_wb_font_ready");
    }
  }

  function release() {
    if (actionSession && actionInspection.session === actionSession) delete actionInspection.session;
    try {
      wasm?.nb_wb_dispose?.();
    } finally {
      input.dispose();
      mirrorHost?.dispose();
      if (debugGlobal && Object.getOwnPropertyDescriptor(view, debugGlobal)?.value === handle) {
        delete view[debugGlobal];
      }
    }
  }

  const handle = {
    get exports() { return wasm; },
    get disposed() { return disposed; },
    stat: kind => wasm.nb_wb_debug_stat(kind),
    get rafCount() { return rafCount; },
    get pendingFrame() { return Boolean(pending); },
    get acceptedFrames() { return accepted; },
    get copyCount() { return copyCount; },
    get commandCopyCount() { return commandCopyCount; },
    get axActionCount() { return axActionCount; },
    get p95() { return renderer.p95(); },
    pixel(x, y) {
      return Array.from(canvas.getContext("2d").getImageData(x, y, 1, 1).data);
    },
    dispose() {
      if (disposed) return;
      disposed = true;
      if (pending) view.cancelAnimationFrame(pending);
      pending = 0;
      observer?.disconnect();
      scaleQuery?.removeEventListener("change", onScale);
      fonts.removeEventListener("loading", onFontsLoading);
      // A synchronous focus listener can unmount while Wasm is still publishing the frame.
      if (!stepping) release();
    },
  };

  try {
    mirrorHost = createMirror(mirror, input.push);
    hooks = setup?.({
      canvas, renderer, shaper, input, wake,
      get exports() { return wasm; },
      get acceptedFrames() { return accepted; },
    }) ?? {};
    if (hooks.debug) Object.defineProperties(handle, Object.getOwnPropertyDescriptors(hooks.debug));
    const host = {
      ...shaper.imports, ...renderer.imports, ...input.imports,
      monotonic_ms: () => view.performance.now(),
      publish_ax_snapshot: mirrorHost.publish_ax_snapshot,
      ax_stage_value: mirrorHost.ax_stage_value,
      clipboard_write(text) {
        copyCount++;
        input.imports.clipboard_write(text);
      },
      // Returns -1 and later calls nb_wb_finish_copy exactly once, or a final code now:
      // 2 (Unavailable) without writeText or the export, 1/2 if writeText throws.
      command_copy(lo, hi, text, generation) {
        commandCopyCount++;
        const finish = wasm?.nb_wb_finish_copy;
        if (disposed || !finish) return 2;
        return startClipboardWrite(view.navigator, text, code => {
          if (disposed) return;
          finish(lo, hi, code, generation);
          wake();
        });
      },
      submit_frame_ext(...args) {
        const result = renderer.imports.submit_frame_ext(...args);
        if (result === 0) accepted++;
        return result;
      },
    };
    wasm = (await WebAssembly.instantiate(module, { host })).exports;
    // A Signal entry (`@web_signal.SignalWebEntry`) exports nb_wb_input_settled. It negotiates
    // NBAX v5, resolves keymaps in Wasm and pastes into a focused secret field.
    signal = typeof wasm.nb_wb_input_settled === "function";
    if (signal) input.configure({ pasteWhileImeInactive: true, scriptKeymap: true });
    if (typeof wasm.nb_wb_sync_input === "function") {
      input.setFocusSync(() => wasm.nb_wb_sync_input(view.performance.now()));
    }
    // Index 4 is NBAX: a v2 entry gets NB_SHELLCAP_NBAX_V2 (1 << 11) at init, a v3 entry
    // also NB_SHELLCAP_NBAX_V3 (1 << 12), and a v4 entry also NB_SHELLCAP_NBAX_V4 (1 << 13).
    // A Signal entry speaks only v5 and gets NB_SHELLCAP_NBAX_V5 (1 << 14) on top; an Elm
    // entry never speaks v5.
    let nbax = 1;
    for (let i = 0; i < 6; i++) {
      const version = wasm.nb_wb_protocol_version(i);
      const supported = i !== 4 ? version === 1 : signal ? version === 5 : version >= 1 && version <= 4;
      if (!supported) throw new Error("unsupported protocol " + i);
      if (i === 4) nbax = version;
    }
    mirrorHost.negotiate(nbax);
    hooks.beforeStep?.();
    const platform = view.navigator.userAgentData?.platform || view.navigator.platform;
    const apple = /Mac|iPhone|iPad|iPod/i.test(platform);
    const touch = view.navigator.maxTouchPoints > 0;
    const mobile = /Android|iPhone|iPad|iPod/.test(view.navigator.userAgent) || (apple && touch);
    const caps = (view.matchMedia("(any-hover:hover)").matches ? 16 : 0) |
      (touch ? 32 : 0) | (mobile ? 64 : 0) | (nbax >= 2 ? 2048 : 0) |
      (nbax >= 3 ? 4096 : 0) | (nbax >= 4 ? 8192 : 0) | (nbax === 5 ? 16384 : 0);
    const result = wasm.nb_wb_init(...lastSize, apple ? 8 : 2, caps, ...initArgs);
    if (result === 4 && wasm.nb_wb_debug_stat?.(15) === 1) {
      const required = wasm.nb_wb_debug_stat(17) === 1 ? 4 : wasm.nb_wb_debug_stat(16) === 1 ? 3 : 2;
      throw new Error(missingNbaxOptIn(required));
    }
    if (result !== 0) throw new Error("initial submit returned " + result);
    observer = new view.ResizeObserver(resize);
    observer.observe(canvas);
    watchScale();
    fonts.addEventListener("loading", onFontsLoading);
    Object.freeze(handle);
    if (debugGlobal) Object.defineProperty(view, debugGlobal, { value: handle, configurable: true });
    if (wasm.nb_wb_needs_frame()) wake();
    if (actionInspection && !disposed) {
      const hasActions = typeof wasm.nb_actions_json === "function";
      const read = () => hasActions ? readActions(wasm.nb_actions_json) : null;
      actionSession = {
        read,
        layout() {
          const stat = wasm.nb_wb_debug_stat;
          if (stat?.(23) !== 1) return null;
          return { passes: stat(19) >>> 0, computed: stat(21) >>> 0, reused: stat(22) >>> 0 };
        },
        updates: () => typeof wasm.nb_view_updates_json === "function" ? readUpdates(wasm.nb_view_updates_json) : null,
        invoke(id) {
          if (!hasActions || typeof wasm.nb_invoke_action !== "function") throw new Error("Action invocation is unavailable");
          const label = JSON.stringify(id);
          const row = read().find(action => action.id === id);
          if (!row) throw new Error(`Unknown action ${label}`);
          if (!row.enabled) throw new Error(`Action ${label} is disabled`);
          if (wasm.nb_invoke_action(id) !== 1) throw new Error(`App rejected action ${label}`);
          wake();
        },
      };
      actionInspection.session = actionSession;
    }
    return handle;
  } catch (error) {
    handle.dispose();
    throw error;
  }
}
