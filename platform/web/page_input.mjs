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
  input.bindPointers(mirror, touchHandler(context));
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

// Intercept only touch on the same planes that receive the ordinary pointer
// stream. Keep the primary pointer's sequence, tap handling and IME deferral.
function touchHandler(context) {
  const {input, canvas} = context, {push} = input;
  const contacts = new Map();
  let pair, draining = false;
  function geometry() {
    const [a,b] = contacts.values();
    const dx = b.x - a.x, dy = b.y - a.y;
    return {x:(a.x+b.x)/2, y:(a.y+b.y)/2, dx, dy, distance:Math.hypot(dx,dy)};
  }
  function transform(phase) {
    const next = phase === 3 ? geometry() : pair;
    let factor = 1, degrees = 0;
    if (phase === 3 && pair.distance && next.distance) {
      factor = next.distance / pair.distance;
      // Canvas y grows downwards. Use the signed short arc across ±180°.
      degrees = Math.atan2(pair.dy*next.dx - pair.dx*next.dy,
        pair.dx*next.dx + pair.dy*next.dy) * 180 / Math.PI;
    }
    const send = (value,tag) =>
      push("nb_wb_push_scroll",next.x,next.y,0,value,1,phase,0,tag);
    if (phase !== 3 || factor !== 1) send(factor,0x8000);
    if (phase !== 3 || degrees !== 0) send(degrees,0x2000);
    pair = phase < 4 ? next : null;
  }
  function fingers(e, pointer, finish, slop) {
    const id = e.pointerId;
    // A lost-capture event can have no pointerType. Its id still ends the pair.
    if (e.type === "pointerdown" ? e.pointerType !== "touch" : !contacts.has(id)) return false;
    const rect = canvas.getBoundingClientRect();
    const x = e.clientX - rect.left, y = e.clientY - rect.top;
    if (e.type === "pointerdown") {
      if (!contacts.size && (e.isPrimary === false || pointer)) return false;
      contacts.set(id,{x,y});
      if (contacts.size === 1) {
        fingers.axes = context.exports?.nb_wb_touch_axes?.(x,y) ?? 0;
        return false;
      }
      e.preventDefault();
      try { e.currentTarget.setPointerCapture(id); } catch {}
      if (contacts.size === 2 && !draining) {
        finish({pointerId:pointer.id,clientX:pointer.x+rect.left,clientY:pointer.y+rect.top},true);
        pair = geometry();
        transform(2);
      }
      return true;
    }
    if (e.type !== "pointermove") {
      if (pair && [...contacts.keys()].slice(0,2).includes(id)) {
        transform(e.type === "pointerup" ? 4 : 5);
        draining = true;
      }
      contacts.delete(id);
      const handled = draining || !!pair;
      if (!contacts.size) draining = false;
      return handled;
    }
    if (draining) return true;
    contacts.set(id,{x,y});
    if (pair) {
      transform(3);
      return true;
    }
    if (!fingers.axes) return false;
    const dx = Math.abs(x-pointer.initialX), dy = Math.abs(y-pointer.initialY);
    if (Math.hypot(dx,dy) < slop) return true;
    const drag = fingers.axes & (dx > dy ? 1 : 2);
    fingers.axes = 0;
    if (drag) {
      pointer.scrolling = false;
      pointer.deferDown = false;
      pointer.send(pointer.initialX,pointer.initialY,0,0);
    }
    return false;
  }
  return fingers;
}
