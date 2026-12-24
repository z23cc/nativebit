export function storeKey(app) { return "nb:store:" + app; }

export function connectStore({canvas, wake}, app, { devOnly = false } = {}) {
  const view = canvas.ownerDocument.defaultView, key = storeKey(app);
  let dirty = false, refresh;
  function changed(e) {
    if (e.key == null || e.key === key) { dirty = true; wake(); }
  }
  view.addEventListener("storage", changed);
  function read() {
    if (devOnly && view.__nbDevState !== true) return "!";
    try {
      const s = view.localStorage.getItem(key) ?? "{}";
      return s === "!" || s.length > 65536 || s.isWellFormed?.() === false ? "" : s;
    } catch { return "!"; }
  }
  return {
    imports: {
      store_load(f) { refresh = f; return read(); },
      store_save(text) {
        try {
          const data = view.localStorage;
          if (text) data.setItem(key, text);
          else {
            const bad = data.getItem(key);
            if (bad !== null) data.setItem(key + ".broken." + crypto.randomUUID(), bad);
            data.removeItem(key);
          }
          return 0;
        } catch (e) { return e.name === "QuotaExceededError" ? 1 : 2; }
      },
    },
    beforeStep() { if (dirty && refresh) { dirty = false; refresh(read()); } },
    dispose() { view.removeEventListener("storage", changed); refresh = null; },
  };
}
