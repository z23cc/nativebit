import {
  AX_ROLE_GRID, AX_ROLE_TABLE, AX_ROLE_TABLE_ROW, AX_ROLE_CELL,
  AX_ROLE_MENU_CHECK, AX_ROLE_MENU_RADIO, AX_ROLE_SPIN_BUTTON, AX_NODE_MIXED, AX_NODE_SECURE,
  AX_NODE_NAMED, AX_VERSION, decodeAx, modifiers, unpackU16Bytes } from "./nb_wire.mjs";

const roles = [null, "group", "button", "textbox", "textbox", null,
  "listbox", "option", "menu", "menuitem", "dialog",
  "checkbox", "radiogroup", "radio", "switch",
  "tablist", "tab", "tabpanel", "combobox", "listbox", "option",
  // Status (22) has no role here: its text is announced through the mirror's own live region.
  "tooltip", null, "dialog", null,
  "link", "button", "button", "slider", "progressbar", "separator",
  "toolbar", "menubar", "img", "heading", "tree", "treeitem",
  "grid","table","row","columnheader","rowheader","cell","menuitemcheckbox","menuitemradio","spinbutton"];
// A node that shows text to edit, or to read where it may not be edited.
const isText = n => n.role === 3 || n.role === 4 || n.role !== 28 && Boolean(n.flags & 8);
const roleName = n => n.role === AX_ROLE_CELL && n.grid ? "gridcell" : roles[n.role];
const identity = (lo, hi) => (hi >>> 0) + ":" + (lo >>> 0);
const flagState = (flags, bit) => String(Boolean(flags & bit));
// Every attribute the mirror derives from role, state flags and relations.
const ariaNames = ["aria-keyshortcuts","aria-placeholder","aria-current","aria-posinset","aria-setsize","aria-sort","aria-rowcount","aria-colcount",
  "aria-rowindex","aria-colindex","aria-rowspan","aria-colspan","aria-checked", "aria-selected", "aria-expanded", "aria-modal",
  "aria-controls", "aria-labelledby", "aria-activedescendant", "aria-describedby",
  "aria-invalid", "aria-errormessage", "aria-pressed", "aria-level",
  "aria-valuemin", "aria-valuemax", "aria-valuenow", "aria-valuetext"];
const readers = new WeakMap();
let mirrorCount = 0;

/** Returns a detached copy of the last accepted semantic tree, or null before publication. */
export function readMirrorTree(container) {
  return readers.get(container)?.() ?? null;
}

function treeFromRecords(revision, records) {
  if (revision === 0) return null;
  const ids = [...records.keys()];
  let focused = null;
  const nodes = Array.from(records, ([id, record]) => {
    const { parent, role, label, value, flags, x, y, w, h, selStart, selLen, aria } = record;
    const textbox = role === 3 || role === 4 || role === AX_ROLE_SPIN_BUTTON && Boolean(flags & 8);
    const hasFocus = Boolean(flags & 2);
    if (hasFocus) focused = id;
    const node = {
      id, parent: ids[parent] ?? null,
      role: role === 22 ? "status" : roleName(record) ?? "generic",
      label, value, focused: hasFocus, disabled: !(flags & 1),
      bounds: { x, y, width: w, height: h },
      selection: textbox ? [selStart, selStart + selLen] : null,
    };
    node.actions = [];
    if (!node.disabled) {
      if (flags & 4 && role !== 18) node.actions.push("press");
      if (flags & (role === 18 || role === 27 ? 4 : 0x1000)) node.actions.push(flags & 0x100 ? "collapse" : "expand");
      if (flags & 0x2000) node.actions.push("increment", "decrement");
      if (flags & 8) node.actions.push(role === 28 ? "setRange" : "setValue");
      // Only NBAX v1 roles predate the independent focusable bit.
      if (flags & 0x200 || role <= 10 && flags & 12) node.actions.push("focus");
    }
    for (const state of ["checked", "selected", "expanded", "modal", "invalid", "pressed"]) {
      const value = aria["aria-" + state];
      if (value !== undefined) node[state] = value === "mixed" ? value : value === "true";
    }
    for (const k of ["current","pos","size","sort","rows","columns","now","min","max","step"])
      if (record[k] !== undefined) node[k] = record[k];
    if (role >= AX_ROLE_GRID && role <= AX_ROLE_CELL) Object.assign(node,{rowIndex:record.rowIndex,rowCount:record.rowCount});
    if (role === 34 || role === 36) node.level = record.rowIndex;
    // Percent, or null while a progress bar has no position.
    if (role === 28 || role === 29) node.position = record.rowIndex < 0 ? null : record.rowIndex / 100;
    if (textbox) {
      node.editable = Boolean(flags & 8);
      node.multiline = role === 4;
    }
    if (role === 20 || role === 36 || role === AX_ROLE_TABLE_ROW) node.active =Boolean(flags & 0x400);
    return node;
  });
  return { revision, focused, nodes };
}

function stateAttributes(n, value) {
  const {role, flags, rowIndex, rowCount} = n;
  const aria = {};
  if (n.shortcut) aria["aria-keyshortcuts"] = n.shortcut;
  if (n.placeholder) aria["aria-placeholder"] = n.placeholder;
  if (n.current) aria["aria-current"] = n.current;
  if (n.pos) {
    aria["aria-posinset"] = String(n.pos);
    aria["aria-setsize"] = String(n.size);
  }
  if (role === AX_ROLE_GRID || role === AX_ROLE_TABLE) {
    aria["aria-rowcount"] = String(rowIndex);
    aria["aria-colcount"] = String(rowCount);
  }
  if (role >= AX_ROLE_TABLE_ROW && role <= AX_ROLE_CELL) aria["aria-rowindex"] = String(rowIndex);
  if (n.grid && (role === AX_ROLE_TABLE_ROW || role === AX_ROLE_CELL)) aria["aria-selected"] = flagState(flags, 128);
  if (n.rows) {
    aria["aria-colindex"] = String(rowCount);
    aria["aria-rowspan"] = String(n.rows);
    aria["aria-colspan"] = String(n.columns);
    if (n.sort && n.sort !== "none") aria["aria-sort"] = n.sort;
  }
  if (role === 11 || role === AX_ROLE_MENU_CHECK || role === AX_ROLE_MENU_RADIO) aria["aria-checked"] = flags & AX_NODE_MIXED ? "mixed" : flagState(flags,64);
  if (role === AX_ROLE_SPIN_BUTTON) {
    aria["aria-valuenow"] = String(n.now);
    if (n.min !== undefined) aria["aria-valuemin"] = String(n.min);
    if (n.max !== undefined) aria["aria-valuemax"] = String(n.max);
    if (value) aria["aria-valuetext"] = value;
  }
  if (role === 13 || role === 14) aria["aria-checked"] = flagState(flags, 0x40);
  if (role === 26) aria["aria-pressed"] = flagState(flags, 0x40);
  if (role === 16 || role === 20 || role === 36) aria["aria-selected"] = flagState(flags, 0x80);
  if (role === 18 || role === 27 || flags & 0x1000) aria["aria-expanded"] = flagState(flags, 0x100);
  if (role === 34 || role === 36) aria["aria-level"] = String(rowIndex);
  if (role === 28 || role === 29) {
    aria["aria-valuemin"] = "0";
    aria["aria-valuemax"] = "100";
    if (rowIndex >= 0) aria["aria-valuenow"] = String(rowIndex / 100);
    if (value) aria["aria-valuetext"] = value;
  }
  if (role === 23) aria["aria-modal"] = "true";
  if (flags & 0x800) aria["aria-invalid"] = "true";
  return aria;
}

// Relations name owners by snapshot index: a TabPanel's selected Tab, a ListBox's ComboBox or text
// field, a Tooltip's trigger, or an ErrorMessage's invalid control.
function linkRelations(list) {
  const append = (aria, name, id) => { aria[name] = aria[name] ? aria[name] + " " + id : id; };
  for (const record of list) {
    const owner = list[record.relation];
    if (owner && record.role === 21) {
      owner.aria["aria-describedby"] ??= record.el.id;
    } else if (owner && record.role === 24) {
      append(owner.aria, "aria-errormessage", record.el.id);
    } else if (owner) {
      append(owner.aria, "aria-controls", record.el.id);
      // The list of a text field has a label of its own.
      if (owner.role > 4) record.aria["aria-labelledby"] = owner.el.id;
    }
    const popup = list[record.parent];
    if (record.role === 20 && (record.flags & 0x400) && popup?.role === 19) {
      // A ComboBox or text field keeps the focus for its popup. A ListBox of its own holds it itself.
      (list[popup.relation] ?? popup).aria["aria-activedescendant"] = record.el.id;
    }
    if (record.role === AX_ROLE_TABLE_ROW && record.grid && (record.flags & 0x400)) popup.aria["aria-activedescendant"] = record.el.id;
    if (record.role === 36 && (record.flags & 0x400)) {
      let tree = popup;
      while (tree && tree.role !== 35) tree = list[tree.parent];
      if (tree) tree.aria["aria-activedescendant"] = record.el.id;
    }
  }
}

/** `input` is what the page's `createInput` returned. It sends the actions and the keys, and it alone
 *  handles the text field that has the focus. */
export function createMirror(container, input) {
  if (typeof input?.bindMirror !== "function") throw new TypeError("createMirror needs the input of createInput");
  const { push, keyDown } = input;
  let records = new Map(), rev = 0, version = AX_VERSION, live = null, lastSerial = 0, pending = Promise.resolve();
  let syncingFocus = false, hasPopover = false, views;
  const staged = new Map(), idPrefix = "nb-ax" + ++mirrorCount + "-";
  const readTree = () => treeFromRecords(rev, records);
  readers.set(container, readTree);
  const setValue = ({ lo, hi }, text) => {
    // An edited mask is no secret: to store it would lose the one there is.
    if (records.get(identity(lo, hi))?.text === "secret" && text.includes("\u2022")) return;
    push("nb_wb_push_ax_action", 3, rev, lo, hi, text);
  };
  input.bindMirror({
    find(lo, hi) {
      const record = records.get(identity(lo, hi));
      return record && isText(record) ? record.el : null;
    },
    owns: el => el?.dataset?.nbId !== undefined && records.get(el.dataset.nbId)?.el === el,
    setValue: (lo, hi, text) => setValue({ lo, hi }, text),
  });

  // Kinds: 1 Press, 2 SetFocus, 4 Expand, 5 Collapse.
  function action(event, kind) {
    const el = event.target.closest("[data-nb-id]");
    if (kind === 2 && (syncingFocus || input.holds(el))) return false;
    const record = records.get(el?.dataset.nbId);
    if (!record || !(record.flags & 1)) return false;
    // A ComboBox click names the target state, so clicks against one snapshot all agree.
    if (kind === 1 && record.role === 18) kind = record.flags & 0x100 ? 5 : 4;
    // A ListBox has no FOCUSABLE bit. One without a ComboBox may hold the focus, and the runtime
    // refuses it for one that may not.
    const ownList = record.role === 19 && !(record.relation >= 0);
    if (kind === 2 && record.role >= 15 && !ownList && !(record.flags & 0x200)) return false;
    if (kind !== 2 && !(record.flags & 4)) return false;
    push("nb_wb_push_ax_action", kind, rev, record.lo, record.hi, "");
    return true;
  }
  // The browser edits only the field with the focus, for `input`. What changes another text is an
  // assistive technology or a password manager, which sets all of it, or an undo of the browser.
  function strayText(event) {
    const record = records.get(event.target.dataset?.nbId);
    if (!record || !isText(record) || input.holds(record.el)) return;
    if (event.type === "beforeinput") return input.beforeInput(event, true);
    const text = textOf(record.el);
    if (text === record.value) return;
    writeText(record.el, record.value);
    if (!input.historyCommand(event) && (record.flags & 9) === 9) setValue(record, text);
  }
  // DOM focus and the runtime's focus can differ: SetFocus may be refused, or still wait for a
  // frame. So a key names the node it is for, and the runtime takes it only while that node has
  // the focus. Keys that address a dialog or popover as a whole name none.
  function mirrorKey(event) {
    const record = records.get(event.target.closest("[data-nb-id]")?.dataset.nbId);
    if (!record || input.holds(record.el) || event.isComposing || event.keyCode === 229) return;
    // Its key is on the way to what has the focus now.
    if (record.el === input.left) return keyDown(event);
    const { role, flags, dialog } = record, { key } = event, mods = modifiers(event);
    const combo = role === 18 && (flags & 5) === 5, expanded = flags & 0x100;
    // The browser keeps Tab, except in a dialog, which traps it.
    if (key === "Tab" && !dialog) {
      // The old field can lose focus in its own Tab handler, before bubbling here.
      if (event.defaultPrevented) return;
      if (combo && expanded) action(event, 5);
      if (event.shiftKey) input.leaveBackward?.();
      return;
    }
    // A dialog or popover hears these from any of its nodes, and Escape from its opener too.
    if (key === "Tab" || key === "Escape" && (dialog || hasPopover)) {
      if (mods < 2) keyDown(event);
      return;
    }
    if (!(flags & 1)) return;
    if (isText(record)) return keyDown(event, record);
    const kind = !combo || mods & 11 ? 0 : !expanded ? key === "ArrowDown" && 4 :
      (key === "Escape" || mods && key === "ArrowUp") && 5;
    if (kind) {
      action(event, kind);
      event.preventDefault();
      return;
    }
    // A node that does not say it may hold the focus is pressed by name. In a dialog the runtime
    // moves the focus itself, also to the v1 and v2 controls, which have no way to say so.
    const checkable = role === 11 || role === 13 || role === 14, activates = key === " " || key === "Enter";
    const trapped = dialog && role < 15 && flags & 4 && activates;
    if (!mods && !trapped && (flags & 0x204) === 4 && activates && !(checkable && key === "Enter")) {
      if (!event.repeat) action(event, 1);
      event.preventDefault();
      return;
    }
    // Its other keys are for the list, menu, tree or ComboBox it belongs to.
    let holder = record;
    if (!trapped && !(flags & 0x202)) {
      const list = flags & 4 ? [...records.values()] : [];
      while (holder && !(holder.flags & 2)) {
        holder = list[holder.role === 19 && holder.relation >= 0 ? holder.relation : holder.parent];
      }
    }
    if (holder) keyDown(event, holder);
  }
  const listeners = [["click", event => action(event, 1)], ["focusin", event => action(event, 2)],
    ["beforeinput", strayText], ["input", strayText], ["keydown", mirrorKey]];
  for (const [type, listener] of listeners) container.addEventListener(type, listener);

  const isArea = el => /^(TEXTAREA|INPUT)$/.test(el.nodeName);
  const textOf = el => isArea(el) ? el.value : el.textContent;
  function writeText(el, text) {
    if (isArea(el)) {
      if (el.value !== text) el.value = text;
    } else if (el.firstChild.data !== text) el.firstChild.data = text;
  }

  function publish(packed, len) {
    const snapshot = decodeAx(unpackU16Bytes(packed, len), version);
    const active = container.ownerDocument?.activeElement, held = input.holds(active);
    const previousFocus = records.get(active?.dataset?.nbId);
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
    // What is gone leaves first. So a node that stays, and may have the focus, stays where it is.
    const kept = new Set(snapshot.nodes.map(n => identity(n.lo, n.hi)));
    for (const [key, record] of records) if (!kept.has(key)) record.el.remove();
    for (const [index, n] of snapshot.nodes.entries()) {
      const key = identity(n.lo, n.hi), value = values[index], text = isText(n) && (n.flags & AX_NODE_SECURE ? "secret" : "text");
      let old = records.get(key);
      // The rows of a list are slots. Another entry in the active one is another element to a reader.
      if (old && (old.text !== text ||
          n.role === 20 && n.flags & 0x400 && (old.pos !== n.pos || old.label !== n.label))) {
        old.el.remove();
        old = undefined;
      }
      const el = old?.el ?? input.element?.(n,text) ?? (text ? input.createField(text === "secret") : document.createElement("div"));
      if (!old && !isArea(el)) el.appendChild(document.createTextNode(""));
      // A button can flatten its descendants in the browser's accessibility tree.
      const parent = parents[n.flags & AX_NODE_NAMED ? parents[n.parent]?.parent : n.parent];
      const root = parent?.el ?? container;
      const previous = previousSibling.get(root);
      const following = previous ? previous.nextElementSibling : root.firstElementChild;
      if (following !== el && el.parentElement === root && el.contains(active)) {
        // To move a node takes the focus from it, so the others move away from before it.
        for (let node = following, after; node !== el; node = after) {
          after = node.nextElementSibling;
          root.insertBefore(node, null);
        }
      } else if (following !== el) root.insertBefore(el, following);
      previousSibling.set(root, el);
      if (!old) {
        el.dataset.nbId = key;
        el.id = idPrefix + key.replace(":", "-") + (records.has(key) ? "-" + snapshot.rev : "");
        el.tabIndex = -1;
      }
      // With a role a password input is no secure field to a reader.
      if (el.type !== "password" && (!old || roleName(old) !== roleName(n))) {
        if (roleName(n)) el.setAttribute("role", roleName(n));
        else el.removeAttribute("role");
      }
      const left = n.x - (parent?.x ?? 0), top = n.y - (parent?.y ?? 0);
      if (!old || old.left !== left || old.top !== top || old.w !== n.w || old.h !== n.h) {
        el.style.cssText = `position:absolute;left:${left}px;top:${top}px;width:${n.w}px;height:${n.h}px;${text ? input.fieldCss : ""}`;
      }
      input.decorate?.(el,n);
      if (!old || old.label !== n.label) {
        if (n.label) el.setAttribute("aria-label", n.label);
        else el.removeAttribute("aria-label");
      }
      if (!old || (old.flags & 1) !== (n.flags & 1)) {
        el.setAttribute("aria-disabled", String(!(n.flags & 1)));
      }
      if (text && (!old || old.role !== n.role || (old.flags & 8) !== (n.flags & 8))) {
        el.setAttribute("aria-multiline", String(n.role === 4));
        el.setAttribute("aria-readonly", String(!(n.flags & 8)));
        if (isArea(el) && !input.holds(el)) el.readOnly = !(n.flags & 8);
      }
      // A slider or progress bar says its value in aria-valuetext.
      const content = n.sort || n.role === 28 || n.role === 29 ? "" : value || (n.role === AX_ROLE_CELL || n.role === 5 || n.role === 21 || n.role === 22 || n.role === 24 ? n.label : "");
      if (!input.holds(el)) writeText(el, content);
      const dialog = n.role === 10 || n.role === 23 || Boolean(parent?.dialog);
      const record = { ...n, el, text, value, left, top, dialog, aria: stateAttributes(n, value), old };
      next.set(key, record);
      parents.push(record);
    }
    hasPopover = parents.some(n => n.role === 10);
    const sortedTables = new Set();
    for (const record of parents) {
      if (!record.aria["aria-sort"]) continue;
      const table = parents[record.parent].parent;
      if (sortedTables.has(table)) delete record.aria["aria-sort"];
      sortedTables.add(table);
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
    const focused = parents[snapshot.focused];
    const moved = focused && !(records.get(focused.el.dataset.nbId)?.flags & 2);
    records = next;
    rev = snapshot.rev;
    staged.clear();
    views?.link(records);
    announce(snapshot.nodes);
    // Follow a runtime focus that moved, as an arrow key moves it between tabs, and let the
    // runtime handle dialog focus and restoration. Only role 23 traps Tab.
    if (input.reading && previousFocus && previousFocus.el === active && focused &&
        (moved || previousFocus.dialog || focused.dialog) && focused.el !== container.ownerDocument.activeElement) {
      syncingFocus = true;
      try { focused.el.focus({ preventScroll: true }); }
      finally { syncingFocus = false; }
    }
    input.mirrorChanged(held);
  }

  function announce(nodes) {
    const lines = [];
    for (const n of nodes) {
      if (n.role !== 22 || !n.label || n.rowCount <= 0) continue;
      const delta = (n.rowCount - lastSerial) & 0x7fffffff;
      if (lastSerial && (!delta || delta >= 0x40000000)) continue;
      lastSerial = n.rowCount;
      lines.push(n.label);
    }
    if (!live) return;
    if (!lines.length) {
      if (!nodes.some(n => n.role === 22 && n.label)) {
        const region = live;
        pending = pending.then(() => { if (live === region && region.text.data) region.text.data = ""; });
      }
      return;
    }
    const region = live;
    // A single atomic utterance preserves tree order. Separate clearing and filling by a task.
    pending = pending.then(async () => {
      if (live !== region) return;
      region.text.data = "";
      await new Promise(resolve => setTimeout(resolve, 0));
      if (live === region) region.text.data = lines.join("\n");
    });
  }
  function createLiveRegion() {
    const el = document.createElement("div");
    el.setAttribute("role", "status");
    el.setAttribute("aria-live", "polite");
    el.setAttribute("aria-atomic", "true");
    el.style.cssText = "position:absolute;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap";
    const text = el.appendChild(document.createTextNode(""));
    container.insertBefore(el, null);
    return { el, text };
  }
  return {
    /** Sets the NBAX version negotiated with the Wasm entry; packets must match it. */
    negotiate(next) {
      if (next !== AX_VERSION) throw new Error("unsupported NBAX version " + next);
      version = next;
      live ??= createLiveRegion();
    },
    publish_ax_snapshot: publish,
    setHostViews(port) { views = port; },
    ax_stage_value(revision, lo, hi, value) {
      staged.set((revision >>> 0) + "/" + identity(lo, hi), value);
    },
    dispose() {
      if (readers.get(container) === readTree) readers.delete(container);
      for (const [type, listener] of listeners.splice(0)) container.removeEventListener(type, listener);
      for (const record of records.values()) record.el.remove();
      records.clear();
      staged.clear();
      live?.el.remove();
      live = null;
      lastSerial = 0;
      rev = 0;
    },
  };
}
