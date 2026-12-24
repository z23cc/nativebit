// Optional startApp hook. Compose with connectLaunch when the app has a protocol.
export function connectHistory(context, { base, setup } = {}) {
  const { canvas, wake } = context;
  const doc = canvas.ownerDocument, view = doc.defaultView;
  const { location, history } = view;
  let root;
  try { root = new URL(base ?? doc.querySelector("base[href]")?.href ?? ".", location.href); }
  catch { root = new URL("about:blank"); }
  const prefix = root.pathname.replace(/\/?$/, "/");
  const enabled = /^https?:$/.test(root.protocol) && root.origin === location.origin;
  const hooks = setup?.(context);
  let notify, pending = false, guarded = false;
  function read() {
    if (!enabled || !location.pathname.startsWith(prefix)) return "/";
    const path = location.pathname.slice(prefix.length);
    if (path.startsWith("/")) return "/";
    return "/" + path + location.search + location.hash;
  }
  function write(path, replace) {
    try {
      if (!enabled || !/^\/(?!\/)/.test(path) || /[\\\x00-\x1f\x7f]/.test(path)) return "";
      const url = new URL(prefix + path.slice(1), location.origin);
      if (url.origin !== location.origin || !url.pathname.startsWith(prefix) ||
          url.pathname.slice(prefix.length).startsWith("/")) return "";
      const state = { ...history.state };
      if (!replace) state.nbPrevious = read();
      if (replace) history.replaceState(state, "", url);
      else history.pushState(state, "", url);
      return read();
    } catch { return ""; }
  }
  function changed() { pending = true; wake(); }
  function warn(event) {
    event.preventDefault();
    event.returnValue = true;
  }
  function dirty(value) {
    if (!!value === guarded) return;
    guarded = !!value;
    if (guarded) view.addEventListener("beforeunload", warn);
    else view.removeEventListener("beforeunload", warn);
  }
  const events = ["popstate", "hashchange", "pageshow"];
  function stop() {
    dirty(false);
    for (const type of events) view.removeEventListener(type, changed);
    notify = null;
    pending = false;
  }
  return {
    ...hooks,
    imports: {
      ...hooks?.imports,
      history_read: read, history_write: write, history_dirty: dirty, history_stop: stop,
      history_watch(f) {
        notify = f;
        for (const type of events) view.addEventListener(type, changed);
      },
      history_move(delta, parent) {
        if (parent && history.state?.nbPrevious !== parent) {
          const actual = write(parent, true);
          if (actual) notify?.(actual);
        } else {
          try { history.go(delta); } catch { /* Inactive document. */ }
        }
      },
    },
    beforeStep() {
      hooks?.beforeStep?.();
      if (pending) { pending = false; notify?.(read()); }
    },
    dispose() { stop(); hooks?.dispose?.(); },
  };
}
