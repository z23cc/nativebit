import { connectHostViews } from "./host_views.mjs";

// A cross-origin iframe does not reveal the final document, even after
// a successful load. This adapter intentionally has no messaging listener.
export function connectWebPages(context, custom = new Map(), commands = []) {
  const doc = context.canvas.ownerDocument, host = doc.defaultView;
  const factories = new Map(custom), pages = new Map();
  const views = connectHostViews(context, factories, commands);
  let next = 0;
  function clear(id) {
    const slot = pages.get(id);
    if (!slot) return;
    slot.frame = null;
    slot.element.replaceChildren();
  }
  const imports = {
    ...views.imports,
    page_origin: () => host.location.origin,
    page_key: () => ++next,
    view_create(name, ...args) {
      if (!name.startsWith("nativebit.page.")) return views.imports.view_create(name, ...args);
      const id = Number(name.slice("nativebit.page.".length));
      factories.set(name, () => {
        factories.delete(name);
        const element = doc.createElement("div");
        const slot = { element, frame: null, destroy() { clear(id); pages.delete(id); } };
        pages.set(id, slot);
        return slot;
      });
      return views.imports.view_create(name, ...args);
    },
    page_command(id, kind, generation, text) {
      const slot = pages.get(id);
      if (!slot) return 0;
      clear(id);
      if (kind === 0 || kind === 3) return 1;
      const frame = doc.createElement("iframe");
      frame.style.cssText = "width:100%;height:100%;display:block;border:0";
      frame.referrerPolicy = "no-referrer";
      if (kind === 1 || kind === 4) {
        let url;
        try { url = new URL(text); } catch { return 0; }
        if (url.protocol !== "https:" || url.href !== text || url.origin === host.location.origin ||
            url.username || url.password) return 0;
        frame.setAttribute("sandbox", (kind === 1 ? "allow-scripts " : "") + "allow-same-origin allow-forms");
        frame.src = url.href;
      } else if (kind === 2) {
        frame.setAttribute("sandbox", "");
        frame.srcdoc = text;
      } else return 0;
      slot.frame = frame;
      frame.onload = () => {
        if (slot.frame !== frame) return;
        context.exports.nb_wb_web_loaded(id, generation);
        context.wake();
      };
      slot.element.append(frame);
      return 1;
    },
  };
  return { imports, dispose() { views.dispose(); pages.clear(); factories.clear(); } };
}
