// The canvas owns visual coverage. Input shields keep the DOM backing
// rectangular so antialiasing at the edge of a hole happens exactly once.
function rectStyle(el, b, scale, x = 0, y = 0) {
  const px = v => v / scale + "px";
  Object.assign(el.style, { position: "absolute", left: px(b.x - x), top: px(b.y - y),
    width: px(b.w), height: px(b.h) });
}

function curve(r, box, scale) {
  const [a,b,c,d] = r.radii.map(v => v / scale);
  const x = (r.x - box.x) / scale, y = (r.y - box.y) / scale;
  const right = x + r.w / scale, bottom = y + r.h / scale;
  const arc = (n, x, y) => n ? `A${n} ${n} 0 0 1 ${x} ${y}` : "";
  return `M${x+a} ${y}H${right-b}${arc(b,right,y+b)}V${bottom-c}${arc(c,right-c,bottom)}` +
    `H${x+d}${arc(d,x,bottom-d)}V${y+a}${arc(a,x+a,y)}Z`;
}

// Cover each excluded corner separately (union), but intersect the rounds
// within one later interactive region. CSS masks alone don't affect hit tests.
function shields(parent, regions, scale) {
  const [box, ...cuts] = regions;
  function block(rect, paths) {
    let node = parent.ownerDocument.createElement("div");
    rectStyle(node, rect, scale);
    node.style.zIndex = "2";
    parent.appendChild(node);
    for (const path of paths) {
      node = node.appendChild(parent.ownerDocument.createElement("div"));
      node.style.cssText = "position:absolute;inset:0";
      node.style.clipPath = "path(" + path + ")";
    }
    node.style.pointerEvents = "auto";
    node.style.touchAction = "none";
  }
  const outside = `M0 0H${box.w/scale}V${box.h/scale}H0Z`;
  for (const round of box.rounds) {
    block(box, [`evenodd,"${outside}${curve(round, box, scale)}"`]);
  }
  for (const cut of cuts) block(cut, cut.rounds.map(r => '"' + curve(r, cut, scale) + '"'));
}

function sameRect(a, b) {
  return a.x === b.x && a.y === b.y && a.w === b.w && a.h === b.h;
}

function sameRegions(a, b) {
  return a?.length === b.length && a.every((r, i) => {
    const other = b[i];
    return sameRect(r, other) && r.rounds.length === other.rounds.length &&
      r.rounds.every((round, j) => sameRect(round, other.rounds[j]) &&
        round.radii.every((v, k) => v === other.rounds[j].radii[k]));
  });
}

// A failing application callback must not unwind a Wasm submission or teardown.
function callApp(fn) {
  try { return fn(); }
  catch (error) { reportError(error); }
}

function stops(root) {
  return [root, ...root.querySelectorAll("a[href],button,input,select,textarea,iframe,[tabindex],[contenteditable]")]
    .filter(e => (e.tabIndex >= 0 || e.isContentEditable) && !e.matches(":disabled") &&
      !root.contains(e.closest("[hidden],[inert]")) && e.style.display !== "none");
}

function canScroll(target, mount, e) {
  for (let el = target; el && el !== mount; el = el.parentElement) {
    const css = getComputedStyle(el);
    if (/(auto|scroll)/.test(css.overflowY) && (e.deltaY < 0 ? el.scrollTop > 0 :
      e.deltaY > 0 && el.scrollTop + el.clientHeight < el.scrollHeight - 1)) return true;
    if (/(auto|scroll)/.test(css.overflowX) && (e.deltaX < 0 ? el.scrollLeft > 0 :
      e.deltaX > 0 && el.scrollLeft + el.clientWidth < el.scrollWidth - 1)) return true;
  }
  return false;
}

export function connectHostViews({ canvas, renderer, mirror, mirrorHost, input }, factories, commands = []) {
  const doc = canvas.ownerDocument, slots = new Map();
  const undo = [];
  function style(el, values) {
    for (const [key, value] of Object.entries(values)) {
      const old = el.style[key];
      undo.push(() => { el.style[key] = old; });
      el.style[key] = value;
    }
  }
  const hits = doc.createElement("div");
  hits.style.cssText = "position:absolute;inset:0;overflow:hidden;pointer-events:none";
  const backdrop = hits.appendChild(doc.createElement("div"));
  backdrop.style.cssText = "position:absolute;inset:0;pointer-events:auto;touch-action:none;z-index:0";
  canvas.before(hits);
  input.bindPlane(hits, () => {
    for (const { mount } of slots.values()) if (mount.contains(doc.activeElement)) return true;
    return false;
  });
  if (getComputedStyle(canvas).position === "static") style(canvas, { position: "relative" });
  style(canvas, { zIndex: "3", pointerEvents: "none", backgroundColor: "transparent" });
  style(mirror, { opacity: "1", pointerEvents: "none", zIndex: "1" });
  let pending, current, movingFocus = false;
  const key = (session, window, instance) => [session, window, instance].join(":");

  // Keep the actual control mounted in the mirror, even across AX tree
  // reorderings. Moving a DOM subtree would reset a browsing context.
  function link(records) {
    for (const { el, parent } of records.values()) if (parent < 0) el.style.opacity = "0";
    for (const slot of slots.values()) {
      const group = records.get(slot.ax)?.el;
      if (!group || slot.retired) continue;
      slot.group = group;
      slot.mount.id = group.id + "-content";
      group.setAttribute("aria-owns", slot.mount.id);
    }
  }

  function syncSleep(slot) {
    const asleep = slot.suspended || doc.hidden;
    if (slot.asleep === asleep || slot.retired) return;
    slot.asleep = asleep;
    callApp(() => slot.control.suspend?.(asleep));
  }
  function visibility() {
    for (const slot of slots.values()) syncSleep(slot);
  }
  doc.addEventListener("visibilitychange", visibility);

  // Native fields follow the canvas in the DOM. At the last runtime stop, start
  // the browser's Tab search beyond them so it cannot re-enter the first field.
  const edge = doc.createElement("span");
  edge.tabIndex = -1;
  edge.style.position = "absolute";
  function leave(e) {
    if (e.key !== "Tab" || e.defaultPrevented || e.isComposing ||
        !(e.target === canvas || mirror.contains(e.target))) return;
    for (const { mount, el } of slots.values()) {
      if (mount.contains(e.target) && e.target !== stops(el).at(e.shiftKey ? 0 : -1)) return;
    }
    if (e.shiftKey) input.leaveBackward();
    else {
      mirror.after(edge);
      edge.focus({ preventScroll: true });
    }
  }
  doc.addEventListener("keydown", leave);

  function listen(slot) {
    const { el, mount } = slot;
    const live = () => !slot.retired && !mount.hidden && !mount.inert;
    mount.addEventListener("pointerdown", e => {
      if (!live() || !e.isPrimary || e.button !== 0) return;
      const b = canvas.getBoundingClientRect();
      input.push("nb_wb_view_input", slot.instance, 0, e.clientX - b.left, e.clientY - b.top);
    }, true);
    mount.addEventListener("focusin", e => {
      if (!live()) return;
      slot.last = e.target;
      if (!movingFocus) input.push("nb_wb_view_input", slot.instance, 1, 0, 0);
    });
    mount.addEventListener("keydown", e => {
      if (!live() || e.defaultPrevented || e.isComposing || e.keyCode === 229) return;
      if (e.key === "Tab" && !e.altKey && !e.ctrlKey && !e.metaKey) {
        const list = stops(el);
        if (e.target !== list.at(e.shiftKey ? 0 : -1)) return;
      } else if (e.key !== "Escape" && !((e.metaKey || e.ctrlKey) && !e.altKey &&
                 commands.includes((/^(Key[A-Z]|Digit[0-9])$/.test(e.code) ? e.code.slice(-1) : e.key).toLowerCase()))) return;
      input.keyDown(e);
    });
    mount.addEventListener("wheel", e => {
      if (live() && !e.defaultPrevented && !canScroll(e.target, mount, e)) input.wheel(e);
    }, { passive: false });
  }

  function remove(id, slot) {
    slots.delete(id);
    slot.retired = true;
    if (slot.group?.getAttribute("aria-owns") === slot.mount.id) slot.group.removeAttribute("aria-owns");
    slot.mount.remove();
    slot.shield.remove();
    callApp(() => slot.control.destroy?.());
  }

  const imports = {
    view_create(name, session, window, instance, packed) {
      const id = key(session, window, instance), factory = factories.get(name);
      if (!factory || slots.has(id)) return -1;
      const control = callApp(factory);
      const el = callApp(() => control?.element ?? control);
      if (!(el instanceof doc.defaultView.HTMLElement) || el.parentNode) return -1;
      const focusable = stops(el).length > 0;
      const mount = doc.createElement("div");
      mount.hidden = true;
      mount.style.cssText = "overflow:clip;pointer-events:auto";
      el.style.transformOrigin = "0 0";
      el.style.boxSizing = "border-box";
      mount.appendChild(el);
      const ax = BigInt.asUintN(32, packed >> 32n) + ":" + BigInt.asUintN(32, packed);
      const shield = hits.appendChild(doc.createElement("div"));
      const slot = { el, mount, shield, ax, instance, control, suspended: false, asleep: false };
      slots.set(id, slot);
      listen(slot);
      mirror.appendChild(mount);
      syncSleep(slot);
      return Number(focusable);
    },
    view_action(session, window, instance, action) {
      const id = key(session, window, instance), slot = slots.get(id);
      if (!slot) return;
      const { el, mount } = slot;
      if (action === 0) return remove(id, slot);
      if (action === 1) { slot.retired = true; mount.inert = true; }
      if (action === 2 || action === 3) {
        slot.suspended = action === 2;
        syncSleep(slot);
      }
      if ((action === 4 || action === 5 || action === 7) && !mount.hidden && !mount.inert) {
        const list = stops(el);
        const child = action === 7 && list.includes(slot.last) ? slot.last : list.at(action === 5 ? -1 : 0);
        movingFocus = true;
        try { callApp(() => child?.focus({ preventScroll: true })); }
        finally { movingFocus = false; }
      }
      if (action === 6) {
        if (mount.contains(doc.activeElement)) callApp(() => input.focus());
      }
    },
    view_begin(id, scale) {
      pending = scale ? { id: id >>> 0, scale, rows: new Map() } : null;
    },
    view_place(session, window, instance, command, inert, x, y, w, h, opacity, zoom) {
      current = { slot: slots.get(key(session, window, instance)), inert, x, y, w, h, opacity, zoom, regions: [] };
      pending.rows.set(command, current);
      return Number(current.slot && stops(current.slot.el).length > 0);
    },
    view_clip(x, y, w, h) {
      current.regions.push({ x, y, w, h, rounds: [] });
    },
    view_round(x, y, w, h, tl, tr, br, bl) {
      current.regions.at(-1).rounds.push({ x, y, w, h, radii: [tl, tr, br, bl] });
    },
  };
  function prepare(frame) {
    if (!pending) return new Map();
    if (pending.id !== frame.id || pending.scale !== frame.scale) return null;
    const holes = new Map();
    for (const [i, row] of pending.rows) {
      if (!row.slot || !row.regions.length) return null;
      if (row.slot.retired) continue;
      const cmd = frame.commands[i], q = frame.quads[cmd?.words[1]];
      if (cmd?.tag !== 2 || cmd.words[2] !== 1 || !q || q.x !== row.x || q.y !== row.y ||
          q.w !== row.w || q.h !== row.h) return null;
      holes.set(i, row);
    }
    return holes;
  }
  function publish(holes, scale) {
    const visible = new Set();
    for (const row of holes.values()) {
      const { slot, zoom, regions: [clip] } = row, { el, mount } = slot;
      visible.add(slot);
      rectStyle(mount, clip, scale);
      rectStyle(el, row, scale, clip.x, clip.y);
      el.style.width = row.w / scale / zoom + "px";
      el.style.height = row.h / scale / zoom + "px";
      el.style.transform = `scale(${zoom})`;
      mount.hidden = false;
      mount.inert = Boolean(row.inert);
      slot.shield.hidden = Boolean(row.inert);
      if (!row.inert && (slot.scale !== scale || !sameRegions(slot.regions, row.regions))) {
        slot.shield.replaceChildren();
        shields(slot.shield, row.regions, scale);
        slot.regions = row.regions;
        slot.scale = scale;
      }
    }
    for (const slot of slots.values()) {
      if (!visible.has(slot)) slot.mount.hidden = slot.shield.hidden = true;
    }
    current = pending = null;
  }
  const mask = doc.createElement("canvas").getContext("2d");
  function paint(ctx, row) {
    const clip = row.regions[0];
    const x = Math.floor(clip.x), y = Math.floor(clip.y);
    const w = Math.ceil(clip.x + clip.w) - x, h = Math.ceil(clip.y + clip.h) - y;
    if (mask.canvas.width !== w) mask.canvas.width = w;
    if (mask.canvas.height !== h) mask.canvas.height = h;
    mask.clearRect(0, 0, w, h);
    mask.save();
    mask.translate(-x, -y);
    mask.fillRect(clip.x, clip.y, clip.w, clip.h);
    mask.globalCompositeOperation = "destination-in";
    for (const r of clip.rounds) {
      mask.beginPath();
      mask.roundRect(r.x, r.y, r.w, r.h, r.radii);
      mask.fill();
    }
    mask.restore();
    ctx.save();
    ctx.globalCompositeOperation = "destination-out";
    ctx.globalAlpha = row.opacity;
    ctx.drawImage(mask.canvas, x, y);
    ctx.restore();
  }
  mirrorHost.setHostViews({ link });
  renderer.setHostViews({ prepare, paint, publish });
  return {
    imports,
    dispose() {
      doc.removeEventListener("keydown", leave);
      edge.remove();
      doc.removeEventListener("visibilitychange", visibility);
      renderer.setHostViews(null);
      mirrorHost.setHostViews(null);
      for (const [id, slot] of slots) remove(id, slot);
      hits.remove();
      for (const restore of undo) restore();
    },
  };
}
