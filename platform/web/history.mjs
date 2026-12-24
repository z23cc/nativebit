// Optional startApp hook. Compose with connectLaunch when the app has a protocol.
export function connectHistory(context, { base, setup, registration } = {}) {
  const { canvas, wake } = context;
  const doc = canvas.ownerDocument, view = doc.defaultView;
  const { location, history } = view;
  const heads = pageHeads(doc);
  const updates = siteUpdates(view, registration, wake);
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
      ...heads,
      ...updates,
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
    dispose() { updates.update_stop(); heads.page_drop(0); stop(); hooks?.dispose?.(); },
  };
}

// Undo only attributes this mount owns. Replaying live scopes also handles
// disposing a covered route before the sheet that covered it.
function pageHeads(doc) {
  const live = new Map();
  let serial = 0;
  const undo = [];
  function put(node, name, value) {
    const before = node.getAttribute(name);
    undo.push(() => before == null ? node.removeAttribute(name) : node.setAttribute(name, before));
    node.setAttribute(name, value);
  }
  function tag(key, value) {
    if (!value) return;
    const canonical = key === "canonical";
    const type = canonical ? "link" : "meta";
    const attr = canonical ? "rel" : key.startsWith("og:") ? "property" : "name";
    let el = doc.head.querySelector(type+'['+attr+'="'+key+'"]');
    if (!el) {
      el = doc.createElement(type);
      el.setAttribute(attr, key);
      doc.head.append(el);
      undo.push(() => el.remove());
    }
    put(el, canonical ? "href" : "content", value);
  }
  function refresh() {
    while (undo.length) undo.pop()();
    for (const [title, address, description, keywords, robots, lang] of live.values()) {
      if (title) {
        const before = doc.title;
        undo.push(() => { doc.title = before; });
        doc.title = title;
      }
      if (lang) put(doc.documentElement, "lang", lang);
      tag("canonical", address);
      tag("description", description);
      tag("keywords", keywords);
      tag("robots", robots);
      tag("og:url", address);
      tag("og:title", title);
      tag("og:description", description);
    }
  }
  return {
    page_head(title, address, ...fields) {
      if (address) {
        try {
          const u = new URL(address, doc.baseURI);
          if (!/^https?:$/.test(u.protocol) || u.origin !== doc.location.origin || u.username || u.password) return 0;
          address = u.href;
        } catch { return 0; }
      }
      live.set(++serial, [title, address, ...fields]);
      refresh();
      return serial;
    },
    page_drop(id) { if (!id) live.clear(); else if (!live.delete(id)) return; refresh(); },
  };
}

// The registration is shared. Consent belongs only to this tab and worker.
function siteUpdates(view, reg, wake) {
  let callback, installing, offered, requested;
  const sw = reg && view.navigator.serviceWorker;
  function check() {
    if (installing !== reg.installing) {
      installing?.removeEventListener("statechange", check);
      installing = reg.installing;
      installing?.addEventListener("statechange", check);
    }
    const next = reg.waiting;
    if (next && reg.active && next !== offered && callback) {
      offered = next;
      callback();
      wake();
    }
  }
  function changed() {
    if (requested && sw.controller === requested) {
      stop();
      view.location.reload();
    }
  }
  function stop() {
    reg?.removeEventListener("updatefound", check);
    installing?.removeEventListener("statechange", check);
    sw?.removeEventListener("controllerchange", changed);
    callback = installing = offered = requested = null;
  }
  return {
    update_watch(fn) {
      if (!sw || callback) return 0;
      callback = fn;
      reg.addEventListener("updatefound", check);
      sw.addEventListener("controllerchange", changed);
      check();
      return 1;
    },
    update_take() {
      if (requested || !offered || offered !== reg.waiting) return 0;
      requested = offered;
      try { requested.postMessage("nb:activate"); return 1; }
      catch { requested = null; return 0; }
    },
    update_stop: stop,
  };
}
