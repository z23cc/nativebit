import { startApp } from "../../platform/web/js/nb_web_host.mjs";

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

// The workbench owns demo surface 1 (generation 1) and the `__nbWebHost` debug handle.
export function startWorkbench(canvas, mirror, wasmURL, { forceTextarea = false } = {}) {
  return startApp(canvas, mirror, wasmURL, {
    forceTextarea,
    initArgs: [1, 1],
    debugGlobal: "__nbWebHost",
    setup(context) {
      const { renderer } = context;
      const surface = canvas.ownerDocument.createElement("canvas");
      surface.width = 256;
      surface.height = 96;
      const prepare = () => paintSurface(surface.getContext("2d"), context.acceptedFrames + 1);
      const motion = canvas.ownerDocument.defaultView.matchMedia("(prefers-reduced-motion: reduce)");
      let applied, revision = 0;
      return {
        dispose() {
          motion.removeEventListener("change", context.wake);
        },
        beforeStep() {
          // setup precedes Wasm instantiation. Only wake the app after its exports exist.
          if (applied === undefined) motion.addEventListener("change", context.wake);
          if (applied !== motion.matches) {
            applied = motion.matches;
            context.exports.nb_wb_set_reduced_motion(Number(applied));
          }
          renderer.registerSurface(1, 1, surface, ++revision, prepare);
        },
        debug: {
          get reducedMotion() { return Boolean(context.exports.nb_wb_reduced_motion()); },
          clipboard: () => context.exports.nb_wb_debug_last_clipboard(),
          get surfaceRect() { return renderer.surfaceRect && { ...renderer.surfaceRect }; },
          get evaluateWebGPU() { return renderer.p95() > 4.16; },
        },
      };
    },
  });
}

try {
  await startWorkbench(document.querySelector("#workbench"), document.querySelector("#mirror"),
    new URL("./web_workbench.wasm", import.meta.url), {
      forceTextarea: new URLSearchParams(location.search).get("forceTextarea") === "1",
    });
} catch (error) {
  const output = document.querySelector("#failure");
  output.hidden = false;
  output.textContent = "Workbench failed to start. " + error.message;
  throw error;
}
