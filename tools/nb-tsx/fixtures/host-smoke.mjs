import { readFileSync } from "node:fs";
import assert from "node:assert/strict";

const [url, manifest, hash] = process.argv.slice(2);
const { default: app } = await import(url);
assert.equal(globalThis.__nbApp, app);
assert.equal(globalThis.__nbRowTemplatesJson, readFileSync(manifest, "utf8"));
const { keymaps, ...rowTemplates } = JSON.parse(globalThis.__nbRowTemplatesJson);
assert.deepEqual(keymaps.map(({ bindings }) => bindings).sort((a, b) => a[0].key < b[0].key ? -1 : 1), [
  [{ key: "Escape", action: "close_palette" }],
  [{ key: "Mod+K", action: "open_palette" }, { key: "F6", action: "toggle_zone" }],
  [{ key: "Mod+S", action: "submit_edit" }, { key: "Mod+Shift+X", action: "stress" }],
]);
assert(keymaps.every(({ id }) => /^km_[0-9a-f]{8}$/.test(id)));
assert.deepEqual(keymaps.map(({ id }) => id), keymaps.map(({ id }) => id).sort());
assert.deepEqual(rowTemplates, {
  version: 1, contract_version: "taskdesk@0.1.0",
  templates: [{
    id: "task_row", row_height_pt: 44, style_id: 1, selected_style_id: 2,
    on_click_action: "select_task",
    slots: [
      { slot_id: "primary", kind: "text", field: "title", fallback: "", style_id: 10 },
      { slot_id: "meta", kind: "text", field: "status", fallback: "", style_id: 11 },
      { slot_id: "priority", kind: "badge", field: "priority", prefix: "P", fallback: "", style_id: 12 },
      { slot_id: "reviewBadge", kind: "bool_badge", field: "needs_review", true_label: "REVIEW", false_label: "", style_id: 13 },
    ],
  }],
});

let serial = 2;
let mountedList;
let hasConflict = false;
const forms = new Set();
const calls = [];
const count = (name) => calls.filter(([operation]) => operation === name).length;
const on = (name, impl) => (...args) => {
  calls.push([name, ...args]);
  return impl(...args);
};
const allocate = () => ++serial;
const ok = () => 0;
const host = {
  nb_rt_create_box: on("box", allocate),
  nb_rt_create_text: on("createText", allocate),
  nb_rt_set_text: on("text", ok),
  nb_rt_set_visible: on("visibility", ok),
  nb_rt_set_style: on("style", ok),
  nb_rt_register_action: on("action", allocate),
  nb_rt_mount_vlist: on("list", (_scope, _parent, _lo, _hi, id, height) => {
    assert.equal(id, "task_row");
    assert.equal(height, 440);
    mountedList = { count: 0, top: 0 };
    return allocate();
  }),
  nb_rt_vlist_set_selected: on("selection", ok),
  nb_rt_vlist_set_synthetic_count: on("count", (_list, count) => {
    mountedList.count = count;
    return 0;
  }),
  nb_rt_open_form: on("open", (op, revision, seed) => {
    assert.equal(op, "tasks_update");
    assert.equal(revision, "");
    assert.deepEqual(JSON.parse(seed), {});
    const handle = allocate();
    forms.add(handle);
    return handle;
  }),
  nb_rt_close_form: on("close", (handle) => {
    assert(forms.delete(handle));
    return 0;
  }),
  nb_rt_bind_field: on("readable", (_scope, _parent, handle, pointer) => {
    assert(forms.has(handle));
    assert.notEqual(pointer, "/audit_note");
    return allocate();
  }),
  nb_rt_bind_secret_field: on("secret", (_scope, _parent, handle, pointer) => {
    assert(forms.has(handle));
    assert.equal(pointer, "/audit_note");
    return allocate();
  }),
  nb_rt_form_status_json: () => JSON.stringify({ has_conflict: hasConflict, has_frozen: true, frozen_intent_h: 77 }),
  nb_rt_submit_form: on("submit", () => {
    assert.equal(app.flush(), -6);
    return 0;
  }),
  nb_rt_resolve_conflict: on("resolve", ok),
  nb_rt_resolve_frozen: on("frozen", ok),
  nb_rt_bind_focus_scope: on("focus", ok),
  nb_rt_bind_keymap: on("keymap", (_scope, _node, table) => {
    assert(Number.isInteger(table) && table >= 0 && table < keymaps.length);
    return allocate();
  }),
};
const focusFlags = () => calls.filter(([op]) => op === "focus").map((call) => call[3]);

const meta = {
  abi_version: 1, contract_version: "taskdesk@0.1.0", contract_sha256: hash, platform: "headless",
  keymaps: keymaps.map(({ id }) => id),
};
// The host must have loaded this bundle's keymap tables, in this order.
const reordered = [...meta.keymaps].reverse();
for (const bad of [{ abi_version: 2 }, { contract_version: "other@1" }, { contract_sha256: "bad" },
  { keymaps: undefined }, { keymaps: reordered }, { keymaps: meta.keymaps.slice(1) }]) {
  assert.equal(app.load(host, JSON.stringify({ ...meta, ...bad })), -5);
}
assert.equal(app.load(host, JSON.stringify(meta)), 0);
assert.equal(app.mount(1, 2), 0);
assert.equal(app.mount(1, 2), -3);
assert.equal(count("submit") + count("resolve") + count("frozen"), 0);
assert.equal(count("open"), 1);
// Widget codes in source order and the literal styles of the multiline and secret fields.
assert.deepEqual(calls.filter(([op]) => op === "readable").map((call) => call[5]), [1, 2, 3, 4, 5]);
assert.deepEqual(calls.filter(([op]) => op === "style").map((call) => call[2]), [14, 14]);
assert.equal(count("readable"), 5);
assert.equal(count("secret"), 1);
assert.equal(count("list"), 1);
assert.equal(count("keymap"), 3);
// The top-level Keymap binds to the mount root.
assert.equal(calls.find(([op]) => op === "keymap")[2], 2);
assert.deepEqual(focusFlags(), [4, 0, 8]);
assert.equal(app.dispatch("open_palette", "", 1), 0);
assert.equal(app.flush(), 0);
assert.deepEqual(focusFlags().slice(3), [15]);
assert.equal(app.dispatch("toggle_zone", "", 1), 0);
assert.equal(app.flush(), 0);
assert.deepEqual(focusFlags().slice(4), [0, 4]);
assert.equal(app.dispatch("close_palette", "", 1), 0);
assert.equal(app.flush(), 0);
assert.deepEqual(focusFlags().slice(6), [8]);
assert.equal(app.dispatch("stress", "", 1), 0);
assert.equal(mountedList.count, 0);
assert.equal(app.flush(), 0);
assert.equal(mountedList.count, 100_000);
const beforeScroll = calls.length;
for (let bucket = 0; bucket < mountedList.count; bucket += 32) {
  mountedList.top = bucket;
}
assert.equal(calls.length, beforeScroll);
assert.equal(app.dispatch("select_task", "task-54", 2), 0);
assert.equal(count("text"), 0);
assert.equal(app.flush(), 0);
assert.equal(count("text"), 1);
assert.deepEqual(calls.filter(([op]) => op === "selection").at(-1).slice(2), ["task-54"]);
hasConflict = true;
assert.equal(app.drain(1), 0);
assert.equal(app.flush(), 0);
assert.deepEqual(calls.filter(([op]) => op === "visibility").at(-1).slice(2), [1]);
assert.equal(app.dispatch("submit_edit", "", 2), 0);
assert.equal(app.dispatch("conflict_keep", "", 2), 0);
assert.equal(app.dispatch("reconcile_frozen", "", 2), 0);
assert.equal(count("submit"), 1);
assert.deepEqual(calls.filter(([op]) => op === "resolve").at(-1).slice(2), [2]);
assert.deepEqual(calls.filter(([op]) => op === "frozen").at(-1).slice(1), [77, 2]);
assert.equal(app.dispose(1), 0);
assert.equal(app.dispose(1), 0);
assert.equal(count("close"), 1);
assert.equal(forms.size, 0);
assert.equal(app.dispatch("select_task", "task-100", 3), -1);
assert.equal(app.flush(), 0);
assert.equal(app.close(), 0);
assert.equal(app.close(), 0);
