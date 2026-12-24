import { connectHostViews } from "./host_views.mjs";

// The browser owns the response. It never passes through a canvas or fetch.
export function connectWebImages(context, factories = new Map(), commands) {
  const views = new Map(factories);
  const adapter = connectHostViews(context, views, commands);
  adapter.imports.prepare_image = (url, alt, fit, policy, lazy, token, notify) => {
    const name = "nb:image:" + token;
    views.set(name, () => {
      const img = context.canvas.ownerDocument.createElement("img");
      img.alt = alt;
      img.style.objectFit = fit;
      img.style.pointerEvents = "none";
      img.draggable = false;
      img.loading = lazy ? "lazy" : "eager";
      img.referrerPolicy = policy;
      if (img.referrerPolicy !== policy || !policy) img.referrerPolicy = "no-referrer";
      let alive = true;
      const finish = event => {
        if (!alive) return;
        img.onload = img.onerror = null;
        const loaded = event?.type === "load";
        notify(token, loaded ? img.naturalWidth : 0, loaded ? img.naturalHeight : 0);
        context.wake();
      };
      img.onload = img.onerror = finish;
      queueMicrotask(() => {
        if (!alive || !img.isConnected) return;
        let src;
        try { src = new URL(url, img.ownerDocument.baseURI); } catch { return finish(); }
        if (src && /^https?:$/.test(src.protocol)) img.src = src.href;
        else finish();
      });
      return { element: img, destroy() {
        alive = false;
        img.onload = img.onerror = null;
        img.removeAttribute("src");
      }};
    });
    // host_view consumes the factory synchronously, unless mounting failed.
    queueMicrotask(() => views.delete(name));
    return name;
  };
  return adapter;
}
