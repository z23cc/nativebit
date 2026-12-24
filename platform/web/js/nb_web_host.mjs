import { createRenderer } from "./nb_canvas_renderer.mjs";
import { createShaper } from "./nb_text_shaper.mjs";
import { createInput, startClipboardWrite } from "./nb_input_ime.mjs";
import { createMirror } from "./nb_aria_mirror.mjs";
import { AX_VERSION, packBytesU16, unpackU16Bytes } from "./nb_wire.mjs";

// Optional so an app with only text fields can leave the reader out of its bundle.
export function pastePng(get, push, view, handle, canvas) {
  const nav = view.navigator, held = new Map(), downloads = new Map();
  let serial = 0;
  const remember = file => {
    const key = "paste:" + (++serial);
    held.set(key, file);
    return key;
  };
  handle.takePasteFile = key => {
    const f = held.get(key);
    if (f?.save) return;
    held.delete(key);
    return f;
  };
  const mime = "image/png", limit = 64 * 1024 * 1024;
  const richText = types => types?.includes("text/plain") && types.includes("text/html");
  const paste = (clipboard, live, fallback) => {
    if (!get()?.nb_wb_takes_png?.() || richText(clipboard?.types)) return false;
    const files = Array.from(clipboard?.files ?? []);
    const file = files.find(f => f.type === mime);
    if (!file && files.length && get()?.nb_wb_push_files) {
      if (files.length + held.size > 4096) return true;
      const rows = files.map(f => [f.name, f.type, f.size, remember(f)]);
      push("nb_wb_push_files", JSON.stringify(rows));
      return true;
    }
    if (!file && (clipboard?.types?.length || !nav?.clipboard?.read)) return false;
    async function read() {
      let blob = file;
      if (!blob) {
        const items = await nav.clipboard.read();
        if (!live()) return;
        if (items.some(i => richText(i.types))) return fallback();
        const item = items.find(i => i.types.includes(mime));
        if (!item) return fallback();
        blob = await item.getType(mime);
      }
      if (!live() || !blob.size || blob.size > limit) return;
      const bytes = new Uint8Array(await blob.arrayBuffer());
      if (live() && bytes.length === blob.size) push("nb_wb_push_png", packBytesU16(bytes), bytes.length);
    }
    read().catch(() => {});
    return true;
  };
  let active;
  const cancel = () => { active?.stop?.(); active = null; };
  const events = ["dragenter", "dragover", "dragleave", "drop"];
  const drag = e => {
    const dt = e.dataTransfer;
    if (!get()?.nb_wb_file_drag || !dt) return;
    const r = canvas.getBoundingClientRect();
    const visit = (types, data) => push("nb_wb_file_drag", e.clientX-r.left, e.clientY-r.top, types, data);
    if (!dt.types.includes("Files")) {
      if (!dt.types.includes("text/plain") && !dt.types.includes("text/uri-list")) return;
      const value = e.type === "drop" ? dt.getData("URL") || dt.getData("text/plain") : "";
      const ok = visit(e.type === "dragleave" || (e.type === "drop" && !value) ? "" : "text/plain", value);
      if (ok) e.preventDefault();
      dt.dropEffect = ok ? "copy" : "none";
      return;
    }
    e.preventDefault();
    const drop = e.type === "drop";
    const files = drop ? Array.from(dt.files) : Array.from(dt.items).filter(i => i.kind === "file");
    const exit = e.type === "dragleave" || files.length + held.size > 4096;
    const keys = drop && !exit ? files.map(remember) : [];
    const types = exit ? "" : files.flatMap(f => [drop ? f.name : "", f.type]).join("\0") || (drop ? "" : "\0");
    const ok = visit(types, keys.join("\0"));
    dt.dropEffect = ok ? "copy" : "none";
    if (!ok) keys.forEach(k => held.delete(k));
  };
  events.forEach(name => canvas?.addEventListener(name, drag));
  paste.dispose = () => {
    events.forEach(name => canvas?.removeEventListener(name, drag));
    cancel(); held.clear();
    for (const [url,timer] of downloads) { view.clearTimeout(timer); URL.revokeObjectURL(url); }
    downloads.clear();
  };
  function inputFiles(req, ext) {
    return new Promise((resolve, reject) => {
      const input = view.document.createElement("input");
      input.type = "file";
      input.hidden = true;
      view.document.body.append(input);
      input.multiple = req.mode === 2;
      if (req.mode === 4) input.webkitdirectory = true;
      else input.accept = ext.join(",");
      const events = ["focus", "pointerdown", "keydown"];
      // Older pickers omit cancel. Focus can precede change by a task.
      let timer;
      const back = () => { timer ??= view.setTimeout(finish, 250); };
      const finish = () => {
        view.clearTimeout(timer);
        for (const e of events) view.removeEventListener(e, back);
        input.onchange = input.oncancel = null;
        input.remove();
        resolve(Array.from(input.files));
      };
      req.stop = input.oncancel = input.onchange = finish;
      for (const e of events) view.addEventListener(e, back);
      try { input.click(); }
      catch (e) { reject(e); finish(); }
    });
  }
  async function choose(req, name, filter) {
    const {mode} = req;
    const ext = filter ? filter.split("\0").map(x => "." + x.replace(/^\./, "").toLowerCase()) : [];
    const options = ext.length ? {types: [{accept: {"application/octet-stream": ext}}], excludeAcceptAllOption: true} : {};
    if (mode === 3) {
      const save = view.showSaveFilePicker ? await view.showSaveFilePicker({...options, suggestedName: name}) : true;
      return [{save, name: save.name || name || "download", size: 0, type: ""}];
    }
    const files = [];
    async function visit(handle) {
      if (active !== req) return;
      if (handle.kind === "directory") {
        for await (const child of handle.values()) {
          if (active !== req) break;
          await visit(child);
        }
      } else if (!ext.length || ext.some(e => handle.name.toLowerCase().endsWith(e))) {
        if (files.length >= 4096) throw Error("Too many files");
        files.push(handle.getFile ? await handle.getFile() : handle);
      }
    }
    const handles = mode === 4 && view.showDirectoryPicker ? [await view.showDirectoryPicker()]
      : mode !== 4 && view.showOpenFilePicker ? await view.showOpenFilePicker({...options, multiple: mode === 2})
      : await inputFiles(req, ext);
    for (const h of handles) await visit(h);
    if (handles.length && !files.length && mode !== 4) throw Error("File type not allowed");
    return mode === 1 ? files.slice(0, 1) : files;
  }
  paste.imports = {
    file_info(key) {
      const f = held.get(key);
      return f ? JSON.stringify([f.name, f.type, f.size]) : "";
    },
    pick_file(session, id, mode, name, filter) {
      if (!mode) {
        if (active?.session === session && (!id || active.id === id)) cancel();
        if (!id) held.clear();
        return;
      }
      const reply = (status, data = "") => push("nb_wb_file_result", session, id, status, data);
      if (active) return queueMicrotask(() => reply(2, "Picker busy"));
      const req = active = {session, id, mode};
      choose(req, name, filter).then(files => {
        if (active !== req) return;
        active = null;
        if (!files.length) return reply(1);
        if (held.size + files.length > 4096) return reply(2, "Too many files");
        const keys = files.map(remember);
        if (!reply(0, keys.join("\0"))) for (const key of keys) held.delete(key);
      }, err => {
        if (active !== req) return;
        active = null;
        reply(err.name === "AbortError" ? 1 : 2, err.name);
      });
    },
    async save_file(id, session, generation, key, data, size) {
      const file = held.get(key);
      const finish = code => push("nb_wb_finish_copy", id, session, code, generation);
      if (!file?.save) return queueMicrotask(() => finish(2));
      held.delete(key);
      let stream;
      try {
        const bytes = unpackU16Bytes(data, size);
        if (file.save === true) {
          const a = view.document.createElement("a");
          a.href = URL.createObjectURL(new Blob([bytes]));
          a.download = file.name;
          downloads.set(a.href, view.setTimeout(() => { downloads.delete(a.href); URL.revokeObjectURL(a.href); }, 60000));
          a.click();
        } else {
          stream = await file.save.createWritable();
          await stream.write(bytes);
          await stream.close();
        }
      } catch {
        try { await stream?.abort(); } catch {}
        return queueMicrotask(() => finish(1));
      }
      queueMicrotask(() => finish(0));
    },
  };
  paste.write = (lo, hi, generation, data, size, text) => {
    if (!view.ClipboardItem || !nav.clipboard?.write || !get()?.nb_wb_finish_copy) return 2;
    try {
      const parts = { [mime]: new Blob([unpackU16Bytes(data, size)], { type: mime }) };
      if (text) parts["text/plain"] = new Blob([text], { type: "text/plain" });
      const finish = code => push("nb_wb_finish_copy", lo, hi, code, generation);
      nav.clipboard.write([new view.ClipboardItem(parts)]).then(() => finish(0), () => finish(1));
      return -1;
    } catch { return 1; }
  };
  return paste;
}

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
 * `nb_wb_init`; `setup(context)` may return `{ beforeStep, debug, imports, dispose }`, where
 * `beforeStep` runs before the first frame and every step, `debug` holds extra handle properties
 * and `imports` extra `host` imports; `dispose` runs once after session teardown, including a failed start.
 * `debugGlobal` names a window property that exposes the handle until disposal.
 */
export async function startApp(canvas, mirror, wasmURL, {
  forceTextarea = false, initArgs = [], setup, debugGlobal, pastePng, boxEffects, wide,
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
  let wasm, pending = 0, rafCount = 0, copyCount = 0, axActionCount = 0, accepted = 0;
  let commandCopyCount = 0;
  let disposed = false, entered = false, heldFocus, observer = null, scaleQuery = null, mirrorHost = null, hooks = {};
  const push = (name, ...args) => {
    if (disposed) return;
    if (name === "nb_wb_push_window_focus") {
      if (entered) {
        heldFocus = args[0];
        return;
      }
      if (!wasm?.[name]) return;
    }
    // A Signal key push returns its tier, so the input layer can claim a keymap hit.
    const result = wasm[name](...args);
    if (name === "nb_wb_push_ax_action") axActionCount++;
    wake();
    return result;
  };
  // DOM focus can move while Wasm runs: the mirror replaces the focused element, or the IME
  // target changes. The session cannot be entered again there, so the last window focus waits
  // for the call to return. Focus that left and came back ends no composition or press.
  function enter(run) {
    entered = true;
    try {
      return run();
    } finally {
      entered = false;
      if (disposed) release();
      else if (heldFocus !== undefined) {
        const focused = heldFocus;
        heldFocus = undefined;
        input.push("nb_wb_push_window_focus", focused);
      }
    }
  }
  const fonts = canvas.ownerDocument.fonts;
  const shaper = createShaper();
  const renderer = createRenderer(canvas, shaper, () => wasm && wake(), boxEffects, wide);
  let input, clipboard;

  function size() {
    const rect = canvas.getBoundingClientRect();
    return [Math.max(1, rect.width), Math.max(1, rect.height), view.devicePixelRatio || 1];
  }
  let lastSize = size();
  function wake() {
    if (!pending && !disposed) pending = view.requestAnimationFrame(step);
  }
  // One timer for every deadline of the app: the earliest one asked for.
  let timer = 0, wakeAt = Infinity;
  function wakeAfter(ms) {
    const at = view.performance.now() + ms;
    if (disposed || at >= wakeAt) return;
    view.clearTimeout(timer);
    wakeAt = at;
    timer = view.setTimeout(() => {
      wakeAt = Infinity;
      wake();
    }, ms);
  }
  // A picture that rests while motion is reduced has no deadline, and a panel over a still page has
  // none either, so a change of these has to wake them. An app asks for the transparency in every
  // step that has a blur, and one that has not asked since the last change does not care.
  const [motion, transparency] = ["motion", "transparency"].map(name => view.matchMedia(`(prefers-reduced-${name}:reduce)`));
  let caresForTransparency = false;
  function onTransparency() {
    if (caresForTransparency) wake();
    caresForTransparency = false;
  }
  function step(now) {
    pending = 0;
    if (disposed) return;
    rafCount++;
    lastSize = size();
    hooks.beforeStep?.();
    if (disposed) return;
    const demand = enter(() => wasm.nb_wb_step(now, ...lastSize));
    if (disposed) return;
    if (demand < 0) {
      handle.dispose();
      throw new Error("Signal step refused (" + demand + ")");
    }
    hooks.afterStep?.();
    // A Signal Retry keeps the frame in flight, and with it any focus change.
    if (wasm.nb_wb_input_settled() === 1) input.frameSettled();
    if (demand) wake();
    const wait = wasm.nb_wb_wait_ms?.(now);
    if (typeof wait === "number" && wait >= 0) wakeAfter(wait);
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
      if (face.status !== "loaded" || loaded.has(face) || face.family.startsWith("nb-app-face-")) continue;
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
      renderer.dispose();
      input?.dispose();
      clipboard?.dispose();
      mirrorHost?.dispose();
      if (debugGlobal && Object.getOwnPropertyDescriptor(view, debugGlobal)?.value === handle) {
        delete view[debugGlobal];
      }
      hooks.dispose?.();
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
      view.clearTimeout(timer);
      motion.removeEventListener("change", wake);
      transparency.removeEventListener("change", onTransparency);
      observer?.disconnect();
      scaleQuery?.removeEventListener("change", onScale);
      fonts.removeEventListener("loading", onFontsLoading);
      // A synchronous focus listener can unmount while Wasm is still publishing the frame.
      if (!entered) release();
    },
  };

  try {
    clipboard = pastePng?.(() => wasm, push, view, handle, canvas);
    input = createInput(canvas, push, {
      mirror, forceTextarea, pasteWhileImeInactive: true, scriptKeymap: true,
      takesClip: () => Boolean(wasm?.nb_wb_takes_html?.()),
      pasteImage: clipboard,
    });
    mirrorHost = createMirror(mirror, input);
    hooks = setup?.({
      canvas, renderer, shaper, input, wake, mirror, mirrorHost,
      get exports() { return wasm; },
      get acceptedFrames() { return accepted; },
    }) ?? {};
    if (hooks.debug) Object.defineProperties(handle, Object.getOwnPropertyDescriptors(hooks.debug));
    const host = {
      ...hooks.imports, ...shaper.imports, ...renderer.imports, ...input.imports, ...clipboard?.imports,
      monotonic_ms: () => view.performance.now(),
      device_scale: () => view.devicePixelRatio || 1,
      reduced_motion: () => Number(motion.matches),
      reduced_transparency() {
        caresForTransparency = true;
        return Number(transparency.matches);
      },
      wake_after: wakeAfter,
      copy_png: clipboard?.write ?? (() => 2),
      publish_ax_snapshot: mirrorHost.publish_ax_snapshot,
      ax_stage_value: mirrorHost.ax_stage_value,
      clipboard_write(text, html) {
        copyCount++;
        input.imports.clipboard_write(text, html);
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
    if (typeof wasm.nb_wb_input_settled !== "function") {
      throw new Error("missing nb_wb_input_settled");
    }
    if (typeof wasm.nb_wb_sync_input === "function") {
      input.setFocusSync(() => entered ? 1 : enter(() => wasm.nb_wb_sync_input(view.performance.now())));
    }
    for (let i = 0; i < 6; i++) {
      if (wasm.nb_wb_protocol_version(i) !== (i === 4 ? AX_VERSION : 1)) {
        throw new Error("unsupported protocol " + i);
      }
    }
    mirrorHost.negotiate(AX_VERSION);
    hooks.beforeStep?.();
    const platform = view.navigator.userAgentData?.platform || view.navigator.platform;
    const apple = /Mac|iPhone|iPad|iPod/i.test(platform);
    const touch = view.navigator.maxTouchPoints > 0;
    const mobile = /Android|iPhone|iPad|iPod/.test(view.navigator.userAgent) || (apple && touch);
    const axCaps = 1 << 16;
    const caps = axCaps | (view.matchMedia("(any-hover:hover)").matches ? 16 : 0) |
      (touch ? 32 : 0) | (mobile ? 64 : 0);
    const result = enter(() => wasm.nb_wb_init(...lastSize, apple ? 8 : 2, caps, ...initArgs));
    if (result !== 0) throw new Error("initial submit returned " + result);
    hooks.afterStep?.();
    observer = new view.ResizeObserver(resize);
    observer.observe(canvas);
    watchScale();
    motion.addEventListener("change", wake);
    transparency.addEventListener("change", onTransparency);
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
