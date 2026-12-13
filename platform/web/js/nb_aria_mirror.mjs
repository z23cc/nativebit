import { decodeAx, unpackU16Bytes } from "./nb_wire.mjs";

const roles = [null, "group", "button", "textbox", "textbox", null,
  "listbox", "option", "menu", "menuitem", "dialog",
  "checkbox", "radiogroup", "radio", "switch"];
const checkable = role => role === 11 || role === 13 || role === 14;
const identity = (lo, hi) => (hi >>> 0) + ":" + (lo >>> 0);

export function createMirror(container, push) {
  let records = new Map(), rev = 0, version = 1;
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
  const listeners = [["click", 1], ["focusin", 2], ["input", 3]].map(([type, kind]) => {
    const listener = event => action(event, kind);
    container.addEventListener(type, listener);
    return [type, listener];
  });

  function publish(packed, len) {
    const snapshot = decodeAx(unpackU16Bytes(packed, len), version);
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
      if (!old) {
        el.dataset.nbId = key;
        el.tabIndex = -1;
      }
      if (!old || old.role !== n.role) {
        if (roles[n.role]) el.setAttribute("role", roles[n.role]);
        else el.removeAttribute("role");
      }
      const left = n.x - (parent?.x ?? 0), top = n.y - (parent?.y ?? 0);
      if (!old || old.left !== left || old.top !== top || old.w !== n.w || old.h !== n.h) {
        el.style.cssText = `position:absolute;left:${left}px;top:${top}px;width:${n.w}px;height:${n.h}px`;
      }
      if (!old || old.label !== n.label) {
        if (n.label) el.setAttribute("aria-label", n.label);
        else el.removeAttribute("aria-label");
      }
      if (!old || (old.flags & 1) !== (n.flags & 1)) {
        el.setAttribute("aria-disabled", String(!(n.flags & 1)));
      }
      const editable = n.role === 3 || n.role === 4;
      if (!old || old.role !== n.role || (old.flags & 8) !== (n.flags & 8)) {
        if (editable) {
          el.contentEditable = n.flags & 8 ? "plaintext-only" : "false";
          el.setAttribute("aria-multiline", String(n.role === 4));
        } else {
          el.removeAttribute("contenteditable");
          el.removeAttribute("aria-multiline");
        }
      }
      const checked = checkable(n.role) ? String(Boolean(n.flags & 64)) : null;
      if (old?.checked !== checked) {
        if (checked) el.setAttribute("aria-checked", checked);
        else el.removeAttribute("aria-checked");
      }
      const listed = n.role === 7 && n.rowIndex >= 0 && n.rowCount > 0;
      if (listed) {
        if (!old?.listed || old.rowIndex !== n.rowIndex) el.setAttribute("aria-posinset", n.rowIndex + 1);
        if (!old?.listed || old.rowCount !== n.rowCount) el.setAttribute("aria-setsize", n.rowCount);
      } else if (old?.listed) {
        el.removeAttribute("aria-posinset");
        el.removeAttribute("aria-setsize");
      }
      const content = value || (n.role === 5 ? n.label : "");
      if (text.data !== content) text.data = content;
      const record = { ...n, el, text, value, left, top, listed, checked };
      next.set(key, record);
      parents.push(record);
    }
    for (const [key, record] of records) if (!next.has(key)) record.el.remove();
    records = next;
    rev = snapshot.rev;
    staged.clear();
  }
  return {
    /** Sets the NBAX version negotiated with the Wasm entry; packets must match it. */
    negotiate(next) {
      if (next !== 1 && next !== 2) throw new Error("unsupported NBAX version " + next);
      version = next;
    },
    publish_ax_snapshot: publish,
    ax_stage_value(revision, lo, hi, value) {
      staged.set((revision >>> 0) + "/" + identity(lo, hi), value);
    },
    dispose() {
      for (const [type, listener] of listeners.splice(0)) container.removeEventListener(type, listener);
      for (const record of records.values()) record.el.remove();
      records.clear();
      staged.clear();
      rev = 0;
    },
  };
}
