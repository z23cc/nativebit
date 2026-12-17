import {
  Box, Button, Field, Keymap, Show, Text, VirtualList, createApp, createSignal, jsx, openForm, readFormStatus, resolveFrozen,
  submitForm,
} from "./runtime.ts";
const contract = "runtime-regression@1";
const manifest = JSON.stringify({ version: 1, contract_version: contract, templates: [] });
const keymapManifest = (action: string) => JSON.stringify({
  version: 1, contract_version: contract, templates: [],
  keymaps: [{ id: "test_keymap", bindings: [{ key: "Mod+K", action }] }],
});
// What `contract_meta_json` hands the bundle for a host that loaded `templates`.
const metaFor = (templates: string) => {
  const ids = (JSON.parse(templates).keymaps ?? []).map(({ id }: { id: string }) => id);
  return JSON.stringify({
    abi_version: 1, contract_version: contract, contract_sha256: "", platform: "headless",
    ...(ids.length ? { keymaps: ids } : {}),
  });
};

function equal(actual: unknown, expected: unknown, label: string) {
  if (JSON.stringify(actual) !== JSON.stringify(expected)) {
    throw new Error(`${label}: got ${JSON.stringify(actual)}, expected ${JSON.stringify(expected)}`);
  }
}

function fixture(component: NonNullable<Parameters<typeof createApp>[0]>, templates = manifest) {
  const app = createApp(component, templates, "");
  let next = 100;
  const created: { node: number; lo: number; hi: number; style: number; text?: string }[] = [];
  const textUpdates: [number, string][] = [];
  const styleUpdates: [number, number][] = [];
  const visibility: [number, number][] = [];
  const forms: number[] = [];
  const closed: number[] = [];
  const submitted: number[] = [];
  const frozen: [number, number][] = [];
  const status = new Map<number, object>();
  type Host = Parameters<typeof app.load>[0];
  const host: Host = {
    nb_rt_create_box(_scope, _parent, lo, hi, style) {
      const node = ++next;
      created.push({ node, lo, hi, style });
      return node;
    },
    nb_rt_create_text(_scope, _parent, lo, hi, text, style) {
      const node = ++next;
      created.push({ node, lo, hi, style, text });
      return node;
    },
    nb_rt_set_text(node, text) { textUpdates.push([node, text]); return 0; },
    nb_rt_set_style(node, style) { styleUpdates.push([node, style]); return 0; },
    nb_rt_set_visible(node, visible) { visibility.push([node, visible]); return 0; },
    nb_rt_register_action: () => ++next,
    nb_rt_mount_vlist: () => ++next,
    nb_rt_vlist_set_rows_json: () => 0,
    nb_rt_vlist_set_synthetic_count: () => 0,
    nb_rt_vlist_set_selected: () => 0,
    nb_rt_open_form() { forms.push(++next); return next; },
    nb_rt_close_form(form) { closed.push(form); return 0; },
    nb_rt_bind_field: () => ++next,
    nb_rt_bind_secret_field: () => ++next,
    nb_rt_submit_form(form) { submitted.push(form); return 0; },
    nb_rt_resolve_conflict: () => 0,
    nb_rt_resolve_frozen(intent, action) { frozen.push([intent, action]); return 0; },
    nb_rt_form_status_json: (form) => JSON.stringify(status.get(form) ?? {}),
    nb_rt_bind_focus_scope: () => 0,
    nb_rt_bind_keymap: () => ++next,
  };
  equal(app.load(host, metaFor(templates)), 0, "load");
  return { app, created, textUpdates, styleUpdates, visibility, forms, closed, submitted, frozen, status };
}

function textChildren() {
  const { app, created } = fixture(() => [
    jsx(Text, {}, "one", [null, [2, undefined, false, "three"]], true, 0),
    jsx(Button, { action: "go", onAction: () => {} }, ["go", [false, 2, true]], "!"),
    jsx(Text, { children: ["prop", [null, 3]] }),
  ]);
  equal(app.mount(1, 2), 0, "mount text children");
  equal(created.map((node) => node.text), ["one2three0", "go2!", "prop3"], "flattened text");
  equal(app.close(), 0, "close");
}

function objectChildren() {
  for (const node of [
    jsx(Text, {}, [jsx(Box, {})]),
    jsx(Button, { action: "go", label: "overridden", onAction: () => {} }, [jsx(Box, {})]),
  ]) {
    const { app, created } = fixture(() => node);
    equal(app.mount(1, 2), -3, `reject JSX child of ${node.tag}`);
    equal(created.length, 0, "invalid text did not reach the host");
    equal(app.close(), 0, "close");
  }
}

function signedKeys() {
  const { app, created } = fixture(() => [jsx(Box, { key: "" }), jsx(Text, { key: "" }), jsx(Box, {})]);
  equal(app.mount(1, 2), 0, "mount empty explicit keys");
  equal(created.map(({ lo, hi }) => [lo, hi]), [[-2128831035, 5381], [-2128831035, 5381], [1, 0]], "ABI key pairs");
  equal(app.close(), 0, "close");
}

function cachedBindings() {
  const [get, set] = createSignal(0);
  let textReads = 0;
  let styleReads = 0;
  const { app, created, textUpdates, styleUpdates } = fixture(() => jsx(Text, {
    text: () => { textReads++; return Math.floor(get() / 2); },
    styleId: () => { styleReads++; return Math.floor(get() / 2); },
  }));
  equal(app.mount(1, 2), 0, "mount reactive text");
  equal([created[0]?.text, created[0]?.style, textReads, styleReads], ["0", 0, 1, 1], "initialize once");
  set(1);
  equal(app.flush(), 0, "flush equal result");
  equal([textReads, styleReads, textUpdates.length, styleUpdates.length], [2, 2, 0, 0], "skip equal results");
  set(2);
  set(3);
  equal(app.flush(), 0, "flush changed result");
  const node = created[0]?.node;
  equal([textReads, styleReads, textUpdates, styleUpdates], [3, 3, [[node, "1"]], [[node, 1]]], "coalesce changes");
  equal(app.flush(), 0, "flush clean scope");
  equal([textReads, styleReads, textUpdates.length, styleUpdates.length], [3, 3, 1, 1], "clean flush does no work");
  equal(app.close(), 0, "close");
}

function formVisibility() {
  const { app, created, forms, status, visibility } = fixture(() => {
    const left = openForm("left", "", {});
    return [
      jsx(Show, { when: "has_conflict", form: left }),
      jsx(Show, { when: "has_conflict", form: "right" }),
      jsx(Show, { when: "has_conflict" }),
      jsx(Field, { form: "right", __nbOperation: "right", pointer: "/title" }),
    ];
  });
  equal(app.mount(1, 2), 0, "mount multiple forms");
  const [left, right, any] = created.map(({ node }) => node);
  equal(visibility.splice(0), [[left, 0], [right, 0], [any, 0]], "initial visibility");
  status.set(forms[1]!, { has_conflict: true });
  equal(app.flush(), 0, "poll form status");
  equal(visibility.splice(0), [[right, 1], [any, 1]], "named or aggregate visibility follows right form");
  status.set(forms[0]!, { has_conflict: true });
  status.set(forms[1]!, { has_conflict: false });
  equal(app.flush(), 0, "poll form status after conflict moves");
  equal(visibility, [[left, 1], [right, 0]], "explicit forms change independently");
  equal(app.close(), 0, "close");
}

function frozenActions() {
  const safe = {
    dirty: true, in_flight: false, has_conflict: false, has_frozen: true,
    frozen_intent_h: 321, frozen_key_masked: "****1234",
    field_errors: [{ pointer: "/title", code: "required" }], secret_has_value: true,
  };
  let observed: unknown;
  const { app, forms, status, frozen } = fixture(() => {
    const form = openForm("edit", "", {});
    return [
      jsx(Button, { action: "reconciled", onAction: () => {
        const result = readFormStatus(form);
        observed = result;
        resolveFrozen(result.frozen_intent_h, "mark_reconciled");
      } }),
      jsx(Button, { action: "abandon", onAction: () => {
        resolveFrozen(readFormStatus(form).frozen_intent_h, "abandon");
      } }),
    ];
  });
  equal(app.mount(1, 2), 0, "mount frozen actions");
  status.set(forms[0]!, {
    ...safe,
    field_errors: [{ ...safe.field_errors[0], message: "private" }, { pointer: "/bad~2", code: "bad" }],
    secret: "private",
    seed: { title: "private" },
  });
  equal(app.dispatch("reconciled", "", 8), 0, "mark reconciled");
  equal(observed, safe, "form status allowlist");
  equal(app.dispatch("abandon", "", 8), 0, "abandon frozen write");
  equal(frozen, [[321, 3], [321, 4]], "frozen action codes");
  status.set(forms[0]!, { error: -1 });
  equal(app.dispatch("abandon", "", 8), -1, "stale host form");
  equal(frozen.length, 2, "stale read cannot resolve an intent");
  equal(app.close(), 0, "close");
}

function scopedActions() {
  const actions = ["first", "second", "first", "first"];
  const { app, forms, closed, submitted } = fixture(() => {
    const form = openForm("edit", "", {});
    return jsx(Button, { action: actions.shift()!, onAction: () => submitForm(form) });
  });
  equal(app.mount(1, 2), 0, "mount first action");
  equal(app.mount(3, 4), 0, "mount second action");
  equal(app.mount(5, 6), -3, "reject ambiguous cross-scope action");
  equal(closed, [forms[2]], "failed mount closes its form");
  equal(app.dispatch("second", "", 100), 0, "route second action");
  equal(app.dispatch("first", "", 100), 0, "route first action");
  equal(submitted, [forms[1], forms[0]], "each action writes only its own form");
  equal(app.dispose(1), 0, "dispose first scope");
  equal(app.dispatch("first", "", 101), -1, "disposed action is absent");
  equal(app.mount(7, 8), 0, "reuse disposed action name");
  equal(app.dispatch("first", "", 101), 0, "route reused action");
  equal(submitted, [forms[1], forms[0], forms[3]], "reuse routes to new form");
  equal(app.close(), 0, "close");
}

function keymapActions() {
  const keymap = jsx(Keymap, { __nbKeymap: "test_keymap" });
  const missing = fixture(() => keymap, keymapManifest("missing"));
  equal(missing.app.mount(1, 2), -3, "reject keymap action without a handler");
  equal(missing.app.dispatch("missing", "", 1), -1, "invalid mount publishes no handler");
  equal(missing.app.close(), 0, "close invalid mount");

  const { app, forms, closed, submitted } = fixture(() => {
    openForm("edit", "", {});
    return keymap;
  }, keymapManifest("submit_edit"));
  equal(app.mount(1, 2), 0, "mount keymap using a form shorthand");
  equal(app.mount(3, 4), -3, "reject keymap name owned by another scope");
  equal(closed, [forms[1]], "failed mount releases its form");
  equal(app.dispatch("submit_edit", "", 1), 0, "dispatch automatically registered shorthand");
  equal(submitted, [forms[0]], "conflict preserves the existing action owner");
  equal(app.dispose(1), 0, "dispose original keymap owner");
  equal(app.dispatch("submit_edit", "", 2), -1, "disposed keymap action is absent");
  equal(app.mount(5, 6), 0, "reuse keymap action after owner disposal");
  equal(app.dispatch("submit_edit", "", 2), 0, "dispatch reused shorthand");
  equal(submitted, [forms[0], forms[2]], "reused action uses the new scope");
  equal(app.close(), 0, "close");
}

const twoKeymaps = JSON.stringify({
  version: 1, contract_version: contract, templates: [],
  keymaps: [
    { id: "km_left", bindings: [{ key: "F1", action: "run" }] },
    { id: "km_right", bindings: [{ key: "F2", action: "run" }] },
  ],
});

function actionOwners() {
  const rivals = fixture(() => [
    jsx(Keymap, { __nbKeymap: "km_left", onAction: () => {} }),
    jsx(Keymap, { __nbKeymap: "km_right", onAction: () => {} }),
  ], twoKeymaps);
  equal(rivals.app.mount(1, 2), -3, "two handlers cannot own one action");
  equal(rivals.app.dispatch("run", "", 1), -1, "the refused mount routes nothing");
  equal(rivals.app.close(), 0, "close");

  const calls: string[] = [];
  const shared = (name: string) => { calls.push(name); };
  const one = fixture(() => [
    jsx(Keymap, { __nbKeymap: "km_left", onAction: shared }),
    jsx(Keymap, { __nbKeymap: "km_right", onAction: shared }),
    jsx(Button, { action: "run" }),
  ], twoKeymaps);
  equal(one.app.mount(1, 2), 0, "one handler may serve two keymaps and a Button");
  equal(one.app.dispatch("run", "", 1), 0, "dispatch the shared handler");
  equal(calls, ["run"], "the shared handler ran once");
  equal(one.app.close(), 0, "close");

  const orphan = fixture(() => jsx(Button, { action: "noop" }));
  equal(orphan.app.mount(1, 2), -3, "a Button without any handler is refused");
  equal(orphan.app.close(), 0, "close");

  const order: string[] = [];
  const borrowed = fixture(() => [
    jsx(Button, { action: "save" }),
    jsx(Button, { action: "save", onAction: () => { order.push("own"); } }),
  ]);
  equal(borrowed.app.mount(1, 2), 0, "a Button borrows a later handler");
  equal(borrowed.app.dispatch("save", "", 1), 0, "dispatch the borrowed name");
  equal(order, ["own"], "the borrower left the handler in place");
  equal(borrowed.app.close(), 0, "close");

  // A list row without `onAction` borrows like a Button: it never takes the
  // name with a no-op that hides the form shorthand from a Keymap.
  const rows = (action: string) => JSON.stringify({
    version: 1, contract_version: contract, templates: [{ id: "rows", on_click_action: action }],
    keymaps: [{ id: "test_keymap", bindings: [{ key: "F1", action }] }],
  });
  const list = fixture(() => {
    openForm("edit", "", {});
    return [
      jsx(Keymap, { __nbKeymap: "test_keymap" }),
      jsx(VirtualList, { id: "rows", rowHeight: 40 }),
    ];
  }, rows("submit_edit"));
  equal(list.app.mount(1, 2), 0, "a list row and a Keymap share the form shorthand");
  equal(list.app.dispatch("submit_edit", "", 1), 0, "dispatch the shorthand");
  equal(list.submitted, [list.forms[0]], "the borrowed name submits the form");
  equal(list.app.close(), 0, "close");

  const silent = fixture(() => jsx(VirtualList, { id: "rows", rowHeight: 40 }), rows("pick"));
  equal(silent.app.mount(1, 2), -3, "a list row action without any handler is refused");
  equal(silent.app.close(), 0, "close");
}

function keymapIdentity() {
  for (const keymaps of [undefined, ["km_right", "km_left"], ["km_left"], ["km_left", "km_right", "km_extra"]]) {
    const app = createApp(() => null, twoKeymaps, "");
    const loaded = JSON.stringify({
      abi_version: 1, contract_version: contract, contract_sha256: "", platform: "headless",
      ...(keymaps ? { keymaps } : {}),
    });
    equal(app.load({} as Parameters<typeof app.load>[0], loaded), -5, `refuse host keymaps ${JSON.stringify(keymaps)}`);
  }
}

function flushCascade() {
  const { app, textUpdates } = fixture(() => {
    const [a, setA] = createSignal(0);
    const [b, setB] = createSignal(0);
    return [
      jsx(Button, { action: "bump", onAction: () => setA(1) }),
      jsx(Text, { text: () => {
        const next = a();
        if (next > 0 && b() === 0) setB(next * 10);
        return `A=${next}`;
      } }),
      jsx(Text, { text: () => `B=${b()}` }),
    ];
  });
  equal(app.mount(1, 2), 0, "mount flush cascade");
  textUpdates.length = 0;
  equal(app.dispatch("bump", "", 1), 0, "dispatch bump");
  equal(app.flush(), 0, "single flush settles cascading signals");
  equal(textUpdates.map(entry => entry[1]), ["A=1", "B=10"], "both primary and cascaded texts settle in one flush");
  equal(app.close(), 0, "close");
}

export function verifyRuntimeRegression() {
  const failures: string[] = [];
  for (const verify of [textChildren, objectChildren, signedKeys, cachedBindings, formVisibility, frozenActions, scopedActions, keymapActions, actionOwners, keymapIdentity, flushCascade]) {
    try {
      verify();
    } catch (error) {
      failures.push(`${verify.name}: ${error instanceof Error ? error.message : String(error)}`);
    }
  }
  if (failures.length) throw new Error(failures.join("\n"));
}
