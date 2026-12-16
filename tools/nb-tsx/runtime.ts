// This module is bundled into the portable app. It uses only ES APIs and the host ABI.
interface Host {
  nb_rt_create_box(scope: number, parent: number, lo: number, hi: number, style: number): number;
  nb_rt_create_text(scope: number, parent: number, lo: number, hi: number, text: string, style: number): number;
  nb_rt_set_text(node: number, text: string): number;
  nb_rt_set_style(node: number, style: number): number;
  nb_rt_set_visible(node: number, visible: number): number;
  nb_rt_register_action(scope: number, node: number, name: string): number;
  nb_rt_mount_vlist(scope: number, parent: number, lo: number, hi: number, id: string, height: number): number;
  nb_rt_vlist_set_rows_json(list: number, rows: string): number;
  nb_rt_vlist_set_synthetic_count(list: number, count: number): number;
  nb_rt_vlist_set_selected(list: number, key: string): number;
  nb_rt_open_form(op: string, revision: string, seed: string): number;
  nb_rt_close_form(form: number): number;
  nb_rt_bind_field(scope: number, parent: number, form: number, pointer: string, widget: number): number;
  nb_rt_bind_secret_field(scope: number, parent: number, form: number, pointer: string): number;
  nb_rt_submit_form(form: number): number;
  nb_rt_resolve_conflict(form: number, code: number): number;
  nb_rt_resolve_frozen(intent: number, code: number): number;
  nb_rt_form_status_json(form: number): string;
}

interface Form { operation: string; handle: number }
type Action = (name: string, payload: string, generation: number) => void;
type Child = Node | readonly Child[] | string | number | boolean | undefined | null;

interface Props {
  key?: string | number;
  styleId?: number | (() => number);
  text?: string | number | (() => string | number);
  label?: string | (() => string);
  when?: boolean | (() => boolean) | "has_conflict" | "has_frozen";
  action?: string;
  onAction?: Action;
  id?: string;
  templateId?: string;
  viewportHeight?: number;
  rowHeight?: number;
  source?: boolean | number | readonly object[] | (() => boolean | number | readonly object[]);
  selected?: string | (() => string);
  form?: string | Form;
  __nbOperation?: string;
  pointer?: string;
  widget?: "text" | "enum" | "stepper" | "checkbox";
}

interface Node { tag: string; props: Props; children: Child[] }
interface Effect { run(): void; invalidate(): void; subscriptions: Set<Set<Effect>> }
interface Scope {
  actions: Map<string, Action>;
  forms: Set<Form>;
  namedForms: Map<string, Form>;
  effects: Set<Effect>;
  dirty: Set<Effect>;
  statusEffects: Set<Effect>;
  nextKey: number;
}

class HostFailure {
  constructor(readonly code: number) {}
}

let activeScope: Scope | undefined;
let activeEffect: Effect | undefined;
let activeHost: Host | undefined;
let phase: "mount" | "action" | "flush" | undefined;

function check(status: number) {
  if (!Number.isInteger(status) || status > 0) throw new HostFailure(-3);
  if (status < 0) throw new HostFailure(status);
}

function handle(value: number) {
  if (!Number.isInteger(value) || value > 0x7fffffff || value === 0) throw new HostFailure(-3);
  if (value < 0) throw new HostFailure(value);
  return value;
}

function code(error: unknown) {
  return error instanceof HostFailure ? error.code : -3;
}

function current() {
  if (!activeHost || !activeScope) throw new HostFailure(-1);
  return { host: activeHost, scope: activeScope };
}

function detach(effect: Effect) {
  for (const subscribers of effect.subscriptions) subscribers.delete(effect);
  effect.subscriptions.clear();
}

function bind(scope: Scope, apply: () => void): Effect {
  const effect: Effect = {
    subscriptions: new Set(),
    invalidate() { scope.dirty.add(effect); },
    run() {
      detach(effect);
      const previous = activeEffect;
      activeEffect = effect;
      try {
        apply();
      } finally {
        activeEffect = previous;
      }
    },
  };
  scope.effects.add(effect);
  effect.run();
  return effect;
}

export function createSignal<T>(initial: T): [() => T, (value: T) => void] {
  let value = initial;
  const subscribers = new Set<Effect>();
  return [
    () => {
      if (activeEffect) {
        subscribers.add(activeEffect);
        activeEffect.subscriptions.add(subscribers);
      }
      return value;
    },
    (next) => {
      if (Object.is(value, next)) return;
      value = next;
      for (const effect of subscribers) effect.invalidate();
    },
  ];
}

export function openForm(operation: string, baseRevision: string, seed: object): Form {
  const { host, scope } = current();
  if (phase !== "mount") throw new HostFailure(-3);
  const form = { operation, handle: handle(host.nb_rt_open_form(operation, baseRevision, JSON.stringify(seed))) };
  scope.forms.add(form);
  return form;
}

const conflictCodes = { reload: 1, rebase_keep: 2, cancel: 3 } as const;
const frozenCodes = { replay_same_key: 1, reconcile_read: 2, mark_reconciled: 3, abandon: 4 } as const;
const widgetCodes = { text: 1, enum: 2, stepper: 3, checkbox: 4 } as const;

function actionContext() {
  if (phase !== "action") throw new HostFailure(-2);
  return current();
}

export function submitForm(form: Form) {
  const { host, scope } = actionContext();
  if (!scope.forms.has(form)) throw new HostFailure(-1);
  check(host.nb_rt_submit_form(form.handle));
}

export function resolveConflict(form: Form, action: keyof typeof conflictCodes) {
  const { host, scope } = actionContext();
  if (!scope.forms.has(form)) throw new HostFailure(-1);
  check(host.nb_rt_resolve_conflict(form.handle, conflictCodes[action]));
}

export function resolveFrozen(intent: number, action: keyof typeof frozenCodes) {
  check(actionContext().host.nb_rt_resolve_frozen(intent, frozenCodes[action]));
}

export function jsx(tag: string, props: Props, ...children: Child[]): Node {
  return { tag, props, children };
}

export const Box = "Box";
export const Text = "Text";
export const Button = "Button";
export const Show = "Show";
export const VirtualList = "VirtualList";
export const Field = "Field";
export const SecretField = "SecretField";

function read<T>(value: T | (() => T)): T {
  return typeof value === "function" ? (value as () => T)() : value;
}

function valueBinding<T>(scope: Scope, source: T | (() => T), apply: (value: T) => void) {
  if (typeof source !== "function") {
    apply(source);
    return;
  }
  let last: T;
  let initialized = false;
  bind(scope, () => {
    const next = read(source);
    if (!initialized || !Object.is(last, next)) {
      apply(next);
      initialized = true;
      last = next;
    }
  });
}

function implicitForm(scope: Scope) {
  if (scope.forms.size !== 1) throw new HostFailure(-3);
  return scope.forms.values().next().value!;
}

function status(host: Host, form: Form): { has_conflict?: boolean; has_frozen?: boolean; frozen_intent_h?: number } {
  return JSON.parse(host.nb_rt_form_status_json(form.handle));
}

function shorthand(action: string): Action {
  return () => {
    const { host, scope } = actionContext();
    switch (action) {
      case "submit_edit": submitForm(implicitForm(scope)); break;
      case "conflict_reload": resolveConflict(implicitForm(scope), "reload"); break;
      case "conflict_keep": resolveConflict(implicitForm(scope), "rebase_keep"); break;
      case "conflict_cancel": resolveConflict(implicitForm(scope), "cancel"); break;
      case "replay_frozen": resolveFrozen(status(host, implicitForm(scope)).frozen_intent_h ?? -1, "replay_same_key"); break;
      case "reconcile_frozen": resolveFrozen(status(host, implicitForm(scope)).frozen_intent_h ?? -1, "reconcile_read"); break;
    }
  };
}

function fieldForm(scope: Scope, props: Props): Form {
  if (typeof props.form === "object" && scope.forms.has(props.form)) return props.form;
  if (typeof props.form !== "string" || !props.__nbOperation) throw new HostFailure(-3);
  const existing = scope.namedForms.get(props.form);
  if (existing) {
    if (existing.operation !== props.__nbOperation) throw new HostFailure(-3);
    return existing;
  }
  const form = openForm(props.__nbOperation, "", {});
  scope.namedForms.set(props.form, form);
  return form;
}

function show(scope: Scope, host: Host, node: number, when: NonNullable<Props["when"]>) {
  const visible = (value: boolean) => check(host.nb_rt_set_visible(node, Number(value)));
  if (typeof when !== "string") {
    valueBinding(scope, when, visible);
    return;
  }
  // Status can change in the host without a JS signal or a user action.
  let last: boolean | undefined;
  scope.statusEffects.add(bind(scope, () => {
    const value = scope.forms.size === 1 && status(host, implicitForm(scope))[when] === true;
    if (value !== last) {
      visible(value);
      last = value;
    }
  }));
}

function keyPair(scope: Scope, key: Props["key"]): [number, number] {
  if (key === undefined) return [++scope.nextKey, 0];
  const text = String(key);
  let lo = 2166136261;
  let hi = 5381;
  for (let i = 0; i < text.length; i++) {
    lo = Math.imul(lo ^ text.charCodeAt(i), 16777619);
    hi = Math.imul(hi, 33) ^ text.charCodeAt(i);
  }
  return [lo, hi || 1];
}

function mountTree(child: Child, root: number, parent: number, templates: ReadonlyMap<string, string | undefined>) {
  const { host, scope } = current();
  if (child == null || typeof child === "boolean") return;
  if (typeof child === "string" || typeof child === "number") {
    const [lo, hi] = keyPair(scope, undefined);
    handle(host.nb_rt_create_text(root, parent, lo, hi, String(child), 0));
    return;
  }
  if (!("tag" in child)) {
    for (const node of child) mountTree(node, root, parent, templates);
    return;
  }
  const { tag, props, children } = child;
  const [lo, hi] = keyPair(scope, props.key);
  const style = read(props.styleId ?? 0);
  let node: number;
  switch (tag) {
    case "VirtualList": {
      const id = props.templateId ?? props.id!;
      const list = handle(host.nb_rt_mount_vlist(root, parent, lo, hi, id, props.viewportHeight ?? props.rowHeight!));
      const action = templates.get(id);
      if (action) scope.actions.set(action, props.onAction ?? (() => {}));
      if (props.source !== undefined) valueBinding(scope, props.source, (value) => {
        if (typeof value === "number" || typeof value === "boolean") {
          check(host.nb_rt_vlist_set_synthetic_count(list, typeof value === "number" ? value : value ? 100000 : 0));
        } else {
          check(host.nb_rt_vlist_set_rows_json(list, JSON.stringify(value)));
        }
      });
      if (props.selected !== undefined) valueBinding(scope, props.selected,
        (key) => check(host.nb_rt_vlist_set_selected(list, key)));
      return;
    }
    case "Field":
      handle(host.nb_rt_bind_field(root, parent, fieldForm(scope, props).handle, props.pointer!,
        widgetCodes[props.widget ?? "text"]));
      return;
    case "SecretField":
      handle(host.nb_rt_bind_secret_field(root, parent, fieldForm(scope, props).handle, props.pointer!));
      return;
    case "Text":
    case "Button": {
      const text = props.text ?? props.label ?? children.join("");
      const initial = String(read(text));
      node = handle(host.nb_rt_create_text(root, parent, lo, hi, initial, style));
      if (typeof text === "function") bind(scope, () => {
        const value = String(read(text));
        if (value !== initial || phase !== "mount") check(host.nb_rt_set_text(node, value));
      });
      if (tag === "Button") {
        handle(host.nb_rt_register_action(root, node, props.action!));
        scope.actions.set(props.action!, props.onAction ?? shorthand(props.action!));
      }
      break;
    }
    case "Show":
    case "Box":
      node = handle(host.nb_rt_create_box(root, parent, lo, hi, style));
      for (const nested of children) mountTree(nested, root, node, templates);
      if (tag === "Show") show(scope, host, node, props.when!);
      break;
    default:
      throw new HostFailure(-3);
  }
  if (typeof props.styleId === "function") bind(scope, () => {
    const value = read(props.styleId!);
    if (value !== style || phase !== "mount") check(host.nb_rt_set_style(node, value));
  });
}

function clearScope(scope: Scope, host: Host) {
  for (const effect of scope.effects) detach(effect);
  scope.actions.clear();
  scope.effects.clear();
  scope.dirty.clear();
  scope.statusEffects.clear();
  scope.namedForms.clear();
  let result = 0;
  for (const form of scope.forms) {
    try {
      const status = host.nb_rt_close_form(form.handle);
      if (status !== -1) check(status);
    } catch (error) {
      result ||= code(error);
    }
  }
  scope.forms.clear();
  return result;
}

interface Manifest {
  version: number;
  contract_version: string;
  templates: { id: string; on_click_action?: string }[];
}

export function createApp(component: (() => Child) | undefined, manifestJson: string, hash: string) {
  const manifest: Manifest = JSON.parse(manifestJson);
  const templates = new Map(manifest.templates.map((template) => [template.id, template.on_click_action]));
  const scopes = new Map<number, Scope>();
  let host: Host | undefined;

  function run(scope: Scope, nextPhase: NonNullable<typeof phase>, apply: () => void) {
    if (!host) return -1;
    if (phase) return -6;
    phase = nextPhase;
    activeScope = scope;
    activeHost = host;
    try {
      apply();
      return 0;
    } catch (error) {
      return code(error);
    } finally {
      activeScope = undefined;
      activeHost = undefined;
      phase = undefined;
    }
  }

  function dispose(root: number) {
    if (phase) return -6;
    const scope = scopes.get(root);
    if (!scope || !host) return 0;
    scopes.delete(root);
    return clearScope(scope, host);
  }

  return {
    load(nextHost: Host, contractMetaJson: string) {
      if (phase) return -6;
      if (host || !component || !nextHost) return -3;
      try {
        const meta = JSON.parse(contractMetaJson);
        if (meta.abi_version !== 1 || meta.contract_version !== manifest.contract_version ||
          !["macos", "web", "headless"].includes(meta.platform) ||
          typeof meta.contract_sha256 !== "string" ||
          (hash && meta.contract_sha256 && hash !== meta.contract_sha256)) return -5;
      } catch {
        return -5;
      }
      host = nextHost;
      return 0;
    },
    mount(root: number, parent: number) {
      const setup = component;
      if (!host || !setup) return -1;
      if (phase) return -6;
      if (scopes.has(root) || root <= 0 || parent <= 0) return -3;
      const scope: Scope = {
        actions: new Map(), forms: new Set(), namedForms: new Map(),
        effects: new Set(), dirty: new Set(), statusEffects: new Set(), nextKey: 0,
      };
      const result = run(scope, "mount", () => mountTree(setup(), root, parent, templates));
      if (result === 0) scopes.set(root, scope);
      else clearScope(scope, host);
      return result;
    },
    dispatch(actionName: string, payload: string, generation: number) {
      if (phase) return -6;
      for (const scope of scopes.values()) {
        const action = scope.actions.get(actionName);
        if (action) return run(scope, "action", () => action(actionName, payload, generation));
      }
      return -1;
    },
    flush() {
      if (phase) return -6;
      for (const scope of scopes.values()) {
        const result = run(scope, "flush", () => {
          for (const effect of scope.statusEffects) scope.dirty.add(effect);
          for (const effect of [...scope.dirty]) {
            scope.dirty.delete(effect);
            try {
              effect.run();
            } catch (error) {
              scope.dirty.add(effect);
              throw error;
            }
          }
        });
        if (result) return result;
      }
      return 0;
    },
    drain(_budgetMs: number) {
      // The embedding host owns the job queue and budget.
      return phase ? -6 : 0;
    },
    dispose,
    close() {
      if (phase) return -6;
      let result = 0;
      for (const root of scopes.keys()) {
        const status = dispose(root);
        result ||= status;
      }
      host = undefined;
      component = undefined;
      templates.clear();
      return result;
    },
  };
}
