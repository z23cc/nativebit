// This adapter owns only the controls the app identifies before their first AX frame.
export function connectPage(context, {setup} = {}) {
  const {mirror, input, wake} = context, hooks = setup?.(context) ?? {};
  const doc = mirror.ownerDocument, nav = doc.defaultView.navigator;
  const fields = new Map(), links = new Map(), replies = [];
  const key = (lo, hi) => (hi >>> 0) + ":" + (lo >>> 0);
  let disposed = false, form;
  const address = raw => {
    if (!raw || /[\x00-\x1f\x7f]/.test(raw)) return "";
    try {
      const u = new URL(raw, doc.baseURI);
      if (["http:", "https:", "mailto:", "tel:"].includes(u.protocol)) return u.href;
    } catch {}
    return "";
  };
  function updateLink(el, url) {
    if (url) {
      if (el.href !== url) el.href = url;
      el.style.pointerEvents = "auto";
    } else {
      el.removeAttribute("href");
      el.style.pointerEvents = "none";
    }
  }
  input.element = ({lo, hi, role}, text) => {
    const id = key(lo,hi);
    if (role === 25 && links.has(id)) {
      const a = doc.createElement("a");
      a.addEventListener("click", e => {
        if (e.button || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey) e.stopPropagation();
        else e.preventDefault(); // Let the mirror dispatch the app's press.
      });
      a.addEventListener("wheel", input.wheel, {passive:false});
      return a;
    }
    if (role !== 3 || !fields.has(id)) return;
    if (!form) {
      form = doc.createElement("form");
      form.style.display = "contents";
      form.addEventListener("submit", e => e.preventDefault());
      mirror.before(form);
      form.appendChild(mirror);
    }
    const purpose = fields.get(id).purpose;
    if (purpose.endsWith("-password") && text !== "secret") return;
    const el = doc.createElement("input");
    el.type = text === "secret" ? "password" : "text";
    el.spellcheck = false;
    // Autofill may replace the entire value even if a caret is elsewhere.
    const replacement = e => !e.isComposing && (!e.inputType || e.inputType === "insertReplacementText");
    el.addEventListener("beforeinput", e => {
      if (replacement(e)) e.stopImmediatePropagation();
    });
    el.addEventListener("input", e => {
      if (input.holds(el) && replacement(e)) {
        e.stopImmediatePropagation();
        const value = el.value;
        if (el.type === "password") el.value = "";
        input.replace(lo, hi, value);
      }
    });
    return el;
  };
  input.decorate = (el,n) => {
    const id = key(n.lo,n.hi);
    if (el.nodeName === "A") updateLink(el, n.flags & 1 ? links.get(id) : "");
    if (el.nodeName === "INPUT" && fields.has(id)) {
      const {name, purpose, mode} = fields.get(id);
      el.name = name;
      el.autocomplete = purpose;
      el.inputMode = mode;
      el.disabled = !(n.flags & 1);
    }
  };
  return {
    ...hooks,
    imports: {
      ...hooks.imports,
      page_field(lo,hi,name,purpose,mode) {
        const id = key(lo,hi);
        if (name) fields.set(id, {name,purpose,mode});
        else fields.delete(id);
      },
      page_link(lo,hi,raw) {
        const id = key(lo,hi), url = address(raw);
        if (raw) links.set(id,url);
        else links.delete(id);
        const el = mirror.querySelector('a[data-nb-id="' + id + '"]');
        if (el) updateLink(el, el.getAttribute("aria-disabled") === "false" && url);
        return Number(!!url);
      },
      async page_paste(id, send) {
        let code = 3, text = "";
        try {
          if (nav.clipboard?.readText) {
            text = await nav.clipboard.readText();
            code = text ? 0 : 1;
          }
        } catch { code = 2; }
        if (!disposed) {
          replies.push(()=>send(id,code,text));
          wake();
        }
      },
    },
    beforeStep() {
      hooks.beforeStep?.();
      for (const deliver of replies.splice(0)) if (!disposed) deliver();
    },
    dispose() {
      disposed = true;
      replies.length = 0;
      if (form) form.replaceWith(mirror);
      hooks.dispose?.();
    },
  };
}
