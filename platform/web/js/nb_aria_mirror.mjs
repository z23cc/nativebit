import { decodeAx, keyCode, unpackU16Bytes } from "./nb_wire.mjs";

const roles = [null, "group", "button", "textbox", "textbox", null,
  "listbox", "option", "menu", "menuitem", "dialog",
  "checkbox", "radiogroup", "radio", "switch",
  "tablist", "tab", "tabpanel", "combobox", "listbox", "option"];
const identity = (lo, hi) => (hi >>> 0) + ":" + (lo >>> 0);
const flagState = (flags, bit) => String(Boolean(flags & bit));
// Every attribute the mirror derives from role, state flags and relations.
const ariaNames = ["aria-checked", "aria-selected", "aria-expanded",
  "aria-controls", "aria-labelledby", "aria-activedescendant"];
let mirrorCount = 0;

function stateAttributes({ role, flags }) {
  const aria = {};
  if (role === 11 || role === 13 || role === 14) aria["aria-checked"] = flagState(flags, 0x40);
  if (role === 16 || role === 20) aria["aria-selected"] = flagState(flags, 0x80);
  if (role === 18) aria["aria-expanded"] = flagState(flags, 0x100);
  return aria;
}

// Relations name owners by snapshot index: a TabPanel's selected Tab, a ListBox's ComboBox.
function linkRelations(list) {
  const append = (aria, name, id) => { aria[name] = aria[name] ? aria[name] + " " + id : id; };
  for (const record of list) {
    const owner = list[record.relation];
    if (owner) {
      append(owner.aria, "aria-controls", record.el.id);
      record.aria["aria-labelledby"] = owner.el.id;
    }
    const popup = list[record.parent];
    if (record.role === 20 && (record.flags & 0x400) && popup?.role === 19) {
      const combo = list[popup.relation];
      if (combo) combo.aria["aria-activedescendant"] = record.el.id;
    }
  }
}

export function createMirror(container, push) {
  let records = new Map(), rev = 0, version = 1;
  const staged = new Map(), idPrefix = "nb-ax" + ++mirrorCount + "-";

  // Kinds: 1 Press, 2 SetFocus, 3 SetValue, 4 Expand, 5 Collapse.
  function action(event, kind) {
    const el = event.target.closest("[data-nb-id]");
    const record = records.get(el?.dataset.nbId);
    if (!record || !(record.flags & 1)) return false;
    // A ComboBox click names the target state, so clicks against one snapshot all agree.
    if (kind === 1 && record.role === 18) kind = record.flags & 0x100 ? 5 : 4;
    if (kind === 2 && record.role >= 15 && !(record.flags & 0x200)) return false;
    if (kind === 3 ? !(record.flags & 8) : kind !== 2 && !(record.flags & 4)) return false;
    const value = kind === 3 ? el.textContent : "";
    if (kind === 3) {
      el.replaceChildren(record.text);
      record.text.data = record.value;
    }
    push("nb_wb_push_ax_action", kind, rev, record.lo, record.hi, value);
    return true;
  }
  function popupKey(event) {
    const record = records.get(event.target.closest("[data-nb-id]")?.dataset.nbId);
    if (record?.role !== 18 || (record.flags & 5) !== 5 || event.isComposing) return;
    const expanded = Boolean(record.flags & 0x100);
    if (event.key === "Tab") {
      if (expanded) action(event, 5);
      return;
    }
    if (event.ctrlKey || event.metaKey || event.shiftKey) return;
    const kind = !expanded && event.key === "ArrowDown" ? 4 :
      expanded && (event.key === "Escape" || (event.altKey && event.key === "ArrowUp")) ? 5 : 0;
    if (kind) {
      if (action(event, kind)) event.preventDefault();
      return;
    }
    // DOM focus is on the mirror, outside the canvas key listener. Use the
    // same runtime bindings for navigation, disabled options and confirmation.
    if (event.altKey || !(record.flags & 0x200)) return;
    const code = event.key === " " ? "Space" : event.key;
    if (!["ArrowDown", "ArrowUp", "Home", "End", "Enter", "Space"].includes(code)) return;
    push("nb_wb_push_key", keyCode(code), 0, event.repeat ? 2 : 0, 0, "", "");
    event.preventDefault();
  }
  const listeners = [["click", 1], ["focusin", 2], ["input", 3]].map(([type, kind]) => {
    const listener = event => action(event, kind);
    container.addEventListener(type, listener);
    return [type, listener];
  });
  container.addEventListener("keydown", popupKey);
  listeners.push(["keydown", popupKey]);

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
        el.id = idPrefix + key.replace(":", "-");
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
      const record = { ...n, el, text, value, left, top, listed, aria: stateAttributes(n), old };
      next.set(key, record);
      parents.push(record);
    }
    linkRelations(parents);
    for (const record of parents) {
      const { el, aria, old } = record;
      for (const name of ariaNames) {
        const value = aria[name] ?? null;
        if ((old?.aria[name] ?? null) === value) continue;
        if (value === null) el.removeAttribute(name);
        else el.setAttribute(name, value);
      }
      delete record.old;
    }
    for (const [key, record] of records) if (!next.has(key)) record.el.remove();
    records = next;
    rev = snapshot.rev;
    staged.clear();
  }
  return {
    /** Sets the NBAX version negotiated with the Wasm entry; packets must match it. */
    negotiate(next) {
      if (next !== 1 && next !== 2 && next !== 3) throw new Error("unsupported NBAX version " + next);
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
