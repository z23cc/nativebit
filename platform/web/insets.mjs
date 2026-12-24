// Optional startApp hook. Safe-area and keyboard insets of the page, in points.
// The page only reports a safe area with viewport-fit=cover; without it every
// value is zero. A read is at most once per frame: events only wake the host.
export function connectInsets({ canvas, wake }) {
  const doc = canvas.ownerDocument, view = doc.defaultView;
  const probe = doc.createElement("div");
  probe.style.cssText = "position:absolute;left:0;top:0;width:0;height:0;visibility:hidden;pointer-events:none;" +
    "padding:env(safe-area-inset-top,0px) env(safe-area-inset-right,0px) " +
    "env(safe-area-inset-bottom,0px) env(safe-area-inset-left,0px)";
  doc.body.appendChild(probe);
  const vv = view.visualViewport || null;
  let pending = false, stopped = false, refresh;
  function change() {
    if (!stopped && !pending) { pending = true; wake(); }
  }
  view.addEventListener("resize", change);
  if (vv) {
    vv.addEventListener("resize", change);
    vv.addEventListener("scroll", change);
  }
  function read() {
    const style = view.getComputedStyle(probe);
    const rect = canvas.getBoundingClientRect();
    const width = view.innerWidth, height = view.innerHeight;
    const num = (value) => parseFloat(value) || 0;
    const top = Math.max(0, num(style.paddingTop) - Math.max(0, rect.top));
    const right = Math.max(0, num(style.paddingRight) - Math.max(0, width - rect.right));
    const bottom = Math.max(0, num(style.paddingBottom) - Math.max(0, height - rect.bottom));
    const left = Math.max(0, num(style.paddingLeft) - Math.max(0, rect.left));
    let keyboard = 0;
    if (vv && Math.abs(vv.scale - 1) < 0.05) {
      const covered = Math.max(0, height - vv.height - vv.offsetTop);
      keyboard = Math.min(covered, Math.max(0, rect.bottom - (height - covered)));
    }
    return [top, right, bottom, left, keyboard]
      .map((value) => Math.round(value * 100)).join("\n");
  }
  return {
    imports: { insets_read: read, insets_register(f) { refresh = f; } },
    beforeStep() { if (pending) { pending = false; refresh?.(); } },
    dispose() {
      stopped = true;
      refresh = null;
      view.removeEventListener("resize", change);
      if (vv) {
        vv.removeEventListener("resize", change);
        vv.removeEventListener("scroll", change);
      }
      probe.remove();
    },
  };
}
