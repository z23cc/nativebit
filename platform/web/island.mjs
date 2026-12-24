// A new canvas, accessibility tree and Wasm instance for each mount.
import { startApp } from "./nb_web_host.mjs";

export async function mountIsland(parent, url, { label, setup, ...options } = {}) {
  const make = tag => parent.ownerDocument.createElement(tag);
  const root = make("div"), canvas = make("canvas"), mirror = make("div");
  root.style.cssText = "position:relative;isolation:isolate";
  canvas.style.cssText = "display:block;width:100%;height:1px";
  if (label) canvas.setAttribute("aria-label", label);
  mirror.style.cssText = "position:absolute;inset:0;opacity:0;pointer-events:none;overflow:hidden";
  root.append(canvas, mirror);
  parent.append(root);
  try {
    return await startApp(canvas, mirror, url, {
      ...options,
      setup(ctx) {
        const hooks = setup?.(ctx);
        let width, expected, blocked, rounds = 0, frame = 0;
        return {
          ...hooks,
          afterStep() {
            hooks?.afterStep?.();
            if (frame === ctx.acceptedFrames) return;
            frame = ctx.acceptedFrames;
            const r = canvas.getBoundingClientRect();
            const wanted = Math.ceil(ctx.exports.nb_wb_content_height());
            if (!(wanted > 0 && Number.isFinite(wanted))) return;
            // Only count resizes caused by our last write. Content can change
            // again later even if an earlier layout depended on its height.
            if (width === r.width && expected === r.height && wanted === blocked) return;
            if (width !== r.width || expected !== r.height || blocked) rounds = 0;
            blocked = null;
            width = r.width;
            if (rounds >= 2 && wanted !== r.height) { blocked = wanted; return; }
            expected = null;
            if (wanted === r.height) return;
            rounds++;
            expected = wanted;
            canvas.style.height = wanted + "px";
            ctx.wake();
          },
          dispose() {
            try { hooks?.dispose?.(); } finally { root.remove(); }
          },
        };
      },
    });
  } catch (error) {
    root.remove();
    throw error;
  }
}
