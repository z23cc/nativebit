import { decodeAx, unpackU16Bytes } from "./nb_wire.mjs";

const roles = [null, "group", "button", "textbox", "textbox", null,
  "listbox", "option", "menu", "menuitem", "dialog"];
const identity = (lo, hi) => (hi >>> 0) + ":" + (lo >>> 0);

export function createMirror(container, push) {
  let records = new Map(), rev = 0;
  const staged = new Map();

  function action(event, kind) {
    const el = event.target.closest("[data-nb-id]");
    const record = records.get(el?.dataset.nbId);
    if (!record || !(record.flags & 1)) return;
    if ((kind === 1 && !(record.flags & 4)) || (kind === 3 && !(record.flags & 8))) return;
    const value = kind === 3 ? el.textContent : "";
    if (kind === 3) {
      el.replaceChildren(record.text);
      record.text.data = record.value;
    }
    push("nb_wb_push_ax_action", kind, rev, record.lo, record.hi, value);
  }
  for (const [type, kind] of [["click", 1], ["focusin", 2], ["input", 3]])
    container.addEventListener(type, event => action(event, kind));

  function publish(packed, len) {
    const snapshot = decodeAx(unpackU16Bytes(packed, len));
    const next = new Map(), parents = [], previousSibling = new Map();
    const values = snapshot.nodes.map(n => {
      const key = identity(n.lo, n.hi);
      const old = records.get(key);
      let value = n.value;
      if (n.mode === 2) value = old?.value;
      if (n.mode === 3) value = staged.get(snapshot.rev + "/" + key);
      if (value?.length !== n.totalCU) throw new Error("NBAX value unavailable for " + key);
      return value;
    });
    for (const [index, n] of snapshot.nodes.entries()) {
      const key = identity(n.lo, n.hi), old = records.get(key), value = values[index];
      const el = old?.el ?? document.createElement("div");
      const text = old?.text ?? el.appendChild(document.createTextNode(""));
      const parent = parents[n.parent];
      const root = parent?.el ?? container;
      const previous = previousSibling.get(root);
      const following = previous ? previous.nextElementSibling : root.firstElementChild;
      if (following !== el) root.insertBefore(el, following);
      previousSibling.set(root, el);
      el.dataset.nbId = key;
      el.tabIndex = -1;
      if (roles[n.role]) el.setAttribute("role", roles[n.role]);
      else el.removeAttribute("role");
      el.style.cssText = `position:absolute;left:${n.x-(parent?.x ?? 0)}px;top:${n.y-(parent?.y ?? 0)}px;width:${n.w}px;height:${n.h}px`;
      if (n.label) el.setAttribute("aria-label", n.label);
      else el.removeAttribute("aria-label");
      el.setAttribute("aria-disabled", String(!(n.flags & 1)));
      if (n.role === 3 || n.role === 4) {
        el.contentEditable = n.flags & 8 ? "plaintext-only" : "false";
        el.setAttribute("aria-multiline", String(n.role === 4));
      } else {
        el.removeAttribute("contenteditable");
        el.removeAttribute("aria-multiline");
      }
      if (n.role === 7 && n.rowIndex >= 0 && n.rowCount > 0) {
        el.setAttribute("aria-posinset", n.rowIndex + 1);
        el.setAttribute("aria-setsize", n.rowCount);
      } else {
        el.removeAttribute("aria-posinset");
        el.removeAttribute("aria-setsize");
      }
      const content = value || (n.role === 5 ? n.label : "");
      if (text.data !== content) text.data = content;
      const record = { ...n, el, text, value };
      next.set(key, record);
      parents.push(record);
    }
    for (const [key, record] of records) if (!next.has(key)) record.el.remove();
    records = next;
    rev = snapshot.rev;
    staged.clear();
  }
  return {
    publish_ax_snapshot: publish,
    ax_stage_value(revision, lo, hi, value) {
      staged.set((revision >>> 0) + "/" + identity(lo, hi), value);
    },
  };
}
