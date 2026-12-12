import { createRenderer } from "./nb_canvas_renderer.mjs";
import { createShaper } from "./nb_text_shaper.mjs";
import { createInput } from "./nb_input_ime.mjs";
import { createMirror } from "./nb_aria_mirror.mjs";

function paintSurface(ctx, frame) {
  const { width, height } = ctx.canvas;
  const gradient = ctx.createLinearGradient(0, 0, width, height);
  gradient.addColorStop(0, "#173d60");
  gradient.addColorStop(1, "#249988");
  ctx.fillStyle = gradient;
  ctx.fillRect(0, 0, width, height);
  ctx.fillStyle = "white";
  ctx.font = "18px system-ui";
  ctx.fillText("Frame " + frame, 12, height / 2 + 6);
}

export async function startWorkbench(canvas, mirror, wasmURL, { forceTextarea = false } = {}) {
  const response = await fetch(wasmURL);
  if (!response.ok) throw new Error("Wasm download failed (" + response.status + ")");
  const module = await WebAssembly.compile(await response.arrayBuffer(), {
    builtins: ["js-string"], importedStringConstants: "_",
  });
  let wasm, pending = 0, rafCount = 0, copyCount = 0, axActionCount = 0, accepted = 0;
  const push = (name, ...args) => {
    wasm[name](...args);
    if (name === "nb_wb_push_ax_action") axActionCount++;
    wake();
  };
  const shaper = createShaper(), renderer = createRenderer(canvas, shaper);
  const input = createInput(canvas, push, { forceTextarea });
  const surface = document.createElement("canvas");
  surface.width = 256;
  surface.height = 96;
  const prepareSurface = () => paintSurface(surface.getContext("2d"), accepted + 1);
  let revision = 0;
  function updateSurface() {
    renderer.registerSurface(1, 1, surface, ++revision, prepareSurface);
  }
  const host = {
    ...shaper.imports, ...renderer.imports, ...input.imports, ...createMirror(mirror, push),
    clipboard_write(text) {
      copyCount++;
      input.imports.clipboard_write(text);
    },
    submit_frame_ext(...args) {
      const result = renderer.imports.submit_frame_ext(...args);
      if (result === 0) accepted++;
      return result;
    },
  };
  wasm = (await WebAssembly.instantiate(module, { host })).exports;
  for (let i = 0; i < 6; i++) {
    if (wasm.nb_wb_protocol_version(i) !== 1) throw new Error("unsupported protocol " + i);
  }
  function size() {
    const rect = canvas.getBoundingClientRect();
    return [Math.max(1, rect.width), Math.max(1, rect.height), devicePixelRatio || 1];
  }
  let lastSize = size();
  function wake() {
    if (!pending) pending = requestAnimationFrame(step);
  }
  function step(now) {
    pending = 0;
    rafCount++;
    lastSize = size();
    updateSurface();
    const demand = wasm.nb_wb_step(now, ...lastSize);
    if (demand < 0) throw new Error("reentrant workbench step");
    if (demand) wake();
  }
  const platform = navigator.userAgentData?.platform || navigator.platform;
  const apple = /Mac|iPhone|iPad|iPod/i.test(platform);
  const touch = navigator.maxTouchPoints > 0;
  const mobile = /Android|iPhone|iPad|iPod/.test(navigator.userAgent) || (apple && touch);
  const caps = (matchMedia("(any-hover:hover)").matches ? 16 : 0) |
    (touch ? 32 : 0) | (mobile ? 64 : 0);
  updateSurface();
  const result = wasm.nb_wb_init(...lastSize, apple ? 8 : 2, caps, 1, 1);
  if (result !== 0) throw new Error("initial submit returned " + result);
  const resize = () => {
    if (size().some((v, i) => v !== lastSize[i])) wake();
  };
  new ResizeObserver(resize).observe(canvas);
  function watchScale() {
    const query = matchMedia(`(resolution: ${devicePixelRatio}dppx)`);
    query.addEventListener("change", () => { watchScale(); resize(); }, { once: true });
  }
  watchScale();
  // Retain the FontFaceSet. WebKit can resolve ready without firing loadingdone.
  const fonts = document.fonts;
  const loaded = new WeakSet(Array.from(fonts).filter(face => face.status === "loaded"));
  fonts.addEventListener("loading", async () => {
    await fonts.ready;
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
  });
  const debug = Object.freeze({
    stat: kind => wasm.nb_wb_debug_stat(kind),
    clipboard: () => wasm.nb_wb_debug_last_clipboard(),
    get rafCount() { return rafCount; },
    get pendingFrame() { return Boolean(pending); },
    get surfaceRect() { return renderer.surfaceRect && { ...renderer.surfaceRect }; },
    get p95() { return renderer.p95(); },
    get evaluateWebGPU() { return renderer.p95() > 4.16; },
    get copyCount() { return copyCount; },
    get axActionCount() { return axActionCount; },
    pixel(x, y) {
      return Array.from(canvas.getContext("2d").getImageData(x, y, 1, 1).data);
    },
  });
  Object.defineProperty(window, "__nbWebHost", { value: debug });
  if (wasm.nb_wb_needs_frame()) wake();
  return debug;
}
