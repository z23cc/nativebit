// This adapter owns only the controls the app identifies before their first AX frame.
export function connectPage(context, {setup} = {}) {
  const {mirror, input, wake} = context, hooks = setup?.(context) ?? {};
  const doc = mirror.ownerDocument, nav = doc.defaultView.navigator;
  const fields = new Map(), links = new Map(), replies = [];
  const key = (lo, hi) => (hi >>> 0) + ":" + (lo >>> 0);
  let disposed = false, touch = false;
  const hot = new Set();
  // Moving the mirror after focus arrives would end an in-progress composition.
  const form = doc.createElement("form");
  form.style.display = "contents";
  form.addEventListener("submit", e => e.preventDefault());
  mirror.before(form);
  form.appendChild(mirror);

  const {canvas} = context;
  function modality(e) {
    const next = e.pointerType === "touch";
    if (touch === next) return;
    touch = next;
    for (const id of hot) syncHit(id);
  }
  function crossing(e) {
    // Moving from the canvas to its own link is still inside the scene.
    if (e.relatedTarget === canvas || mirror.contains(e.relatedTarget)) e.stopImmediatePropagation();
  }
  for (const target of [canvas,mirror]) {
    target.addEventListener("pointerover",modality,true);
    target.addEventListener("pointermove",modality,true);
    target.addEventListener("pointerleave",crossing,true);
  }
  input.bindPointers(mirror);
  const anchor = id => mirror.querySelector('a[data-nb-id="' + id + '"]');
  function hit(el) {
    el.style.pointerEvents = !touch && el.hasAttribute("href") && hot.has(el.dataset.nbId) ? "auto" : "none";
    el.style.touchAction = "none";
  }
  function syncHit(id) {
    const el = anchor(id);
    if (el) hit(el);
  }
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
    } else {
      el.removeAttribute("href");
    }
    hit(el);
  }
  input.element = ({lo, hi, role}, text) => {
    const id = key(lo,hi);
    if (role === 25 && links.has(id)) {
      const a = doc.createElement("a");
      const native = e => e.button || e.metaKey || e.ctrlKey || e.altKey || e.shiftKey;
      a.addEventListener("pointerdown", e => {
        if (native(e) && e.pointerType !== "touch") e.stopPropagation();
      });
      a.addEventListener("click", e => {
        // A real pointer already went through the scene. AX activation has no click count.
        if (native(e) || e.detail) e.stopPropagation();
        if (!native(e)) e.preventDefault();
      });
      return a;
    }
    if (role !== 3 || !fields.has(id)) return;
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
    // A surrounding form must not enroll ordinary fields (especially masked PINs).
    if ((el.nodeName === "INPUT" || el.nodeName === "TEXTAREA") && !fields.has(id)) {
      if (!el.hasAttribute("form")) el.setAttribute("form", "");
    } else if (el.nodeName === "INPUT" && fields.has(id)) {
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
      page_hover(lo,hi,active) {
        const id = key(lo,hi);
        if (active) hot.add(id);
        else hot.delete(id);
        syncHit(id);
      },
      page_link(lo,hi,raw) {
        const id = key(lo,hi), url = address(raw);
        if (raw) links.set(id,url);
        else links.delete(id);
        const el = anchor(id);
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
      for (const target of [canvas,mirror]) {
        target.removeEventListener("pointerover",modality,true);
        target.removeEventListener("pointermove",modality,true);
        target.removeEventListener("pointerleave",crossing,true);
      }
      form.replaceWith(mirror);
      hooks.dispose?.();
    },
  };
}
