export function connectWindow({ canvas, wake }) {
  const doc = canvas.ownerDocument;
  let failed = false, live = true, serial = 0;
  let caps = -1;
  const keyboard = event => {
    const next = event.getModifierState ? Number(event.getModifierState("CapsLock")) : -1;
    if (next !== caps) { caps = next; wake(); }
  };
  const view = doc.defaultView;
  const events = ["keydown", "keyup", "pointerdown", "blur"];
  for (const name of events) view?.addEventListener(name, keyboard);
  const changed = () => { failed = false; wake(); };
  doc.addEventListener("fullscreenchange", changed);
  function window_op(op, text) {
    if (!live) return -1;
    if (op === 32) return caps;
    if (op === 2) { doc.title = text; return 1; }
    if (!doc.fullscreenEnabled) return -1;
    const root = doc.documentElement;
    if (op === 3) return failed ? -1 : Number(doc.fullscreenElement === root);
    if (doc.fullscreenElement && doc.fullscreenElement !== root) return -1;
    failed = false;
    const turn = ++serial;
    if (Boolean(doc.fullscreenElement) === Boolean(op)) return 1;
    try {
      if (op && !doc.defaultView.navigator.userActivation?.isActive) return -1;
      const request = op ? root.requestFullscreen() : doc.exitFullscreen();
      request.catch(() => {
        if (live && turn === serial) { failed = true; wake(); }
      });
      return 1;
    } catch { return -1; }
  }
  return { imports: { window_op }, dispose() {
    live = false;
    for (const name of events) view?.removeEventListener(name, keyboard);
    doc.removeEventListener("fullscreenchange", changed);
  } };
}
