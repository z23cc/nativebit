export function connectMachine({canvas, wake}) {
  const doc = canvas.ownerDocument, view = doc.defaultView, nav = view.navigator;
  const listeners = [], pending = new Map();
  let send, lease, state = 0, generation = 0, sample = 0, users = 0;
  function change(kind, code, text = "") {
    if (send) { pending.set(kind, [code, text]); wake(); }
  }
  function on(target, type, fn) {
    target.addEventListener(type, fn);
    listeners.push(() => target.removeEventListener(type, fn));
  }
  const online = () => change("path", nav.onLine ? 17 : 16);
  async function layout() {
    const id = ++sample;
    try {
      const map = await nav.keyboard.getLayoutMap();
      const keys = Array.from("ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789",
        c => map.get((c >= "A" ? "Key" : "Digit") + c) ?? "");
      if (id === sample) change("layout", 9, "\n\n" + keys.join("\n"));
    } catch { /* No layout information under this permissions policy. */ }
  }
  function set(value) { state = value; change("lease", value); }
  function drop() {
    ++generation;
    if (lease) lease.release().catch(() => {});
    lease = null;
    state = 0;
    pending.delete("lease");
  }
  async function request() {
    drop();
    if (doc.hidden) return set(-2);
    const id = generation;
    set(-4);
    try {
      const handle = await nav.wakeLock.request("screen");
      if (id !== generation) return handle.release().catch(() => {});
      lease = handle;
      handle.addEventListener("release", () => {
        if (id === generation) { lease = null; set(-2); }
      });
      set(handle.released ? -2 : -1);
    } catch { if (id === generation) set(-3); }
  }
  return {
    imports: {
      machine_register(f) {
        send = f;
        on(view, "online", online); on(view, "offline", online); online();
        if (nav.keyboard?.getLayoutMap) { on(nav.keyboard, "layoutchange", layout); layout(); }
        on(doc, "visibilitychange", () => { if (state) request(); });
      },
      machine_toggle(enable) {
        if (!send || !nav.wakeLock?.request) return 0;
        if (!enable) { if (--users === 0) drop(); }
        else {
          users++;
          if (!state || state === -3) request();
          else set(state);
        }
        return 1;
      },
    },
    beforeStep() {
      const entries = [...pending.values()];
      pending.clear();
      for (const [code, text] of entries) send?.(code, text);
    },
    dispose() { send = null; drop(); pending.clear(); listeners.forEach(f => f()); },
  };
}
