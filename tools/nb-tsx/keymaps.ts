import { literal, stringValue } from "./parser.ts";
import type { Element, Parser, Token } from "./parser.ts";
import { expressionTokens } from "./templates.ts";

export interface Keymap {
  id: string;
  bindings: { key: string; action: string }[];
}

/** A Keymap read from source, with where each binding's action is spelled. */
export interface KeymapSite {
  keymap: Keymap;
  actionAt: number[];
}

// Matches `is_action_name` in runtime_abi.
const actionName = /^[A-Za-z0-9_.:-]{1,128}$/;
const modifiers = ["Mod", "Ctrl", "Alt", "Shift", "Meta"];
const namedKeys = new Set([
  "Enter", "Escape", "Space", "Backspace", "Delete", "Up", "Down", "Left", "Right",
  "Home", "End", "PageUp", "PageDown",
  "F1", "F2", "F3", "F4", "F5", "F6", "F7", "F8", "F9", "F10", "F11", "F12",
]);
/** Form actions a Button or Keymap dispatches without a handler of its own. */
export const shorthandActions = new Set([
  "submit_edit", "conflict_reload", "conflict_keep", "conflict_cancel", "replay_frozen", "reconcile_frozen",
]);
/** `max_keymaps` in runtime_abi. */
export const maxKeymaps = 256;

/**
 * The chord in canonical spelling, or the reason it is not one. Matches
 * `parse_key_spec` in runtime_abi: hosts report a printable key unshifted, so
 * Shift reaches only a letter, or a digit beside Mod, Ctrl or Meta, and Alt
 * only a letter or digit beside one of those.
 */
function canonicalChord(chord: string): string | { error: string } {
  const parts = chord.split("+");
  const key = parts.pop()!;
  const mods = new Set<string>();
  for (const part of parts) {
    if (!modifiers.includes(part)) return { error: `unknown modifier ${JSON.stringify(part)}` };
    if (mods.has(part)) return { error: `modifier ${part} repeats` };
    mods.add(part);
  }
  if (mods.has("Mod") && (mods.has("Ctrl") || mods.has("Meta"))) {
    return { error: "Mod already means Meta on Apple platforms and Ctrl elsewhere" };
  }
  if (key === "Tab") return { error: "Tab belongs to focus traversal" };
  let base: string;
  if (key.length === 1 && key >= "!" && key <= "~" && key !== "+") base = key.toUpperCase();
  else if (namedKeys.has(key)) base = key;
  else return { error: `unknown key ${JSON.stringify(key)}` };
  if (base.length === 1) {
    const letter = base >= "A" && base <= "Z";
    const digit = base >= "0" && base <= "9";
    const command = mods.has("Mod") || mods.has("Ctrl") || mods.has("Meta");
    if (mods.has("Shift") && !(letter || (digit && command))) {
      return { error: "Shift takes a letter, or a digit beside Mod, Ctrl or Meta; hosts report the unshifted key" };
    }
    if (mods.has("Alt") && !((letter || digit) && command)) {
      return { error: "Alt takes a letter or digit beside Mod, Ctrl or Meta; Option alone types another character" };
    }
  }
  return [...modifiers.filter((m) => mods.has(m)), base].join("+");
}

/** A canonical chord with `Mod` read as `primary`, in canonical order. */
function resolved(chord: string, primary: "Meta" | "Ctrl") {
  const parts = chord.split("+");
  const base = parts.pop()!;
  const mods = new Set(parts.map((part) => part === "Mod" ? primary : part));
  return [...modifiers.filter((m) => mods.has(m)), base].join("+");
}

function dynamic(parser: Parser, at: number, what: string): never {
  return parser.fail(at, 302, `Keymap bindings must be a literal table; ${what} is not allowed`);
}

function fnv(text: string) {
  let hash = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) hash = Math.imul(hash ^ text.charCodeAt(i), 16777619);
  return (hash >>> 0).toString(16).padStart(8, "0");
}

/** A handler the host can call: an inline function or a function's name. */
function handlerShape(tokens: Token[]) {
  const first = tokens[0];
  const arrow = tokens.findIndex((token) => token.text === "=>");
  const inline = first?.text === "function" || (first?.text === "("
    ? arrow > 0 && tokens[arrow - 1]?.text === ")" &&
      !tokens.slice(0, arrow).some((token, i) => token.text === "(" && i !== 0)
    : arrow === 1 && first?.kind === "word");
  return inline || (tokens.length === 1 && first?.kind === "word");
}

/** Reads a `<Keymap>` into its static table. */
export function extractKeymap(parser: Parser, node: Element): KeymapSite {
  for (const child of node.children) {
    if ("text" in child && !child.text.trim()) continue;
    if ("tokens" in child && child.tokens.length === 0) continue;
    parser.fail(child.start, 302, "Keymap takes no children");
  }
  const props = new Map(node.props.map((prop) => [prop.name, prop]));
  const prop = props.get("bindings");
  if (!prop) parser.fail(node.start, 302, "Keymap requires a literal bindings table");
  const tokens = expressionTokens(prop);
  if (!prop.value || !("tokens" in prop.value) || tokens[0]?.text !== "{" || tokens.at(-1)?.text !== "}") {
    dynamic(parser, prop.value && "tokens" in prop.value ? (tokens[0]?.start ?? prop.start) : prop.start,
      "anything but an inline object literal");
  }
  const bindings: Keymap["bindings"] = [];
  const keys: Token[] = [];
  const actionAt: number[] = [];
  // `Mod` is Meta on Apple platforms and Ctrl elsewhere: a chord may repeat
  // under neither reading.
  const seen = { Meta: new Set<string>(), Ctrl: new Set<string>() };
  let i = 1;
  while (i < tokens.length - 1) {
    const key = tokens[i]!;
    if (key.text === "...") dynamic(parser, key.start, "a spread");
    if (key.text === "[") dynamic(parser, key.start, "a computed key");
    if (key.kind === "opaque") dynamic(parser, key.start, "a template literal");
    if ((key.kind !== "string" && key.kind !== "word") || tokens[i + 1]?.text !== ":") {
      dynamic(parser, key.start, "a key that is not a string");
    }
    const value = tokens[i + 2];
    const next = tokens[i + 3];
    if (!value || value.kind !== "string" || (next?.text !== "," && i + 3 !== tokens.length - 1)) {
      dynamic(parser, value?.start ?? key.start, "an action that is not a string literal");
    }
    const chord = canonicalChord(key.kind === "string" ? stringValue(key) : key.text);
    if (typeof chord !== "string") parser.fail(key.start, 303, `invalid key chord: ${chord.error}`);
    for (const primary of ["Meta", "Ctrl"] as const) {
      const as = resolved(chord, primary);
      if (seen[primary].has(as)) {
        parser.fail(key.start, 303, `key chord ${chord} is bound twice where Mod means ${primary}`);
      }
      seen[primary].add(as);
    }
    const action = stringValue(value);
    if (!actionName.test(action)) parser.fail(value.start, 303, `invalid action name ${JSON.stringify(action)}`);
    bindings.push({ key: chord, action });
    keys.push(key);
    actionAt.push(value.start);
    i += next?.text === "," ? 4 : 3;
  }
  if (bindings.length === 0) parser.fail(tokens[0]!.start, 303, "Keymap requires at least one binding");
  if (bindings.length > 64) parser.fail(keys[64]!.start, 303, "Keymap holds at most 64 bindings");
  const handler = props.get("onAction");
  if (handler && !handlerShape(expressionTokens(handler))) {
    parser.fail(handler.start, 304, "onAction must be an inline function or a function name");
  }
  return { keymap: { id: "km_" + fnv(JSON.stringify(bindings)), bindings }, actionAt };
}

/**
 * NBTSX-304: every action of the module has exactly one handler. The
 * `onAction` of a Button, Keymap or VirtualList owns the names it handles
 * (a list's row `onClickAction`), and no two may own one; without
 * `onAction` they dispatch to the owner of the name, or to a form shorthand.
 */
export function checkHandlers(parser: Parser, nodes: Iterable<Element>, tags: ReadonlyMap<number, string>,
  keymaps: ReadonlyMap<number, KeymapSite>, rowActions: ReadonlyMap<number, string>) {
  const owners = new Map<string, number>();
  const borrowers: [string, number][] = [];
  const own = (action: string, at: number) => {
    if (owners.has(action)) {
      parser.fail(at, 304, `${action} already has an onAction in this module; one action takes one handler`);
    }
    owners.set(action, at);
  };
  for (const node of nodes) {
    const handled = node.props.some((prop) => prop.name === "onAction");
    const tag = tags.get(node.start);
    if (tag === "Button") {
      const prop = node.props.find((item) => item.name === "action");
      const action = prop ? literal(prop.value) : undefined;
      if (typeof action !== "string") continue;
      if (handled) own(action, prop!.start);
      else borrowers.push([action, prop!.start]);
    } else if (tag === "VirtualList") {
      const action = rowActions.get(node.start);
      if (action === undefined) continue;
      const at = node.props.find((item) => item.name === "rowTemplate")!.start;
      if (handled) own(action, at);
      else borrowers.push([action, at]);
    } else if (tag === "Keymap") {
      const { keymap, actionAt } = keymaps.get(node.start)!;
      const names = new Set<string>();
      for (const [n, binding] of keymap.bindings.entries()) {
        if (!handled) borrowers.push([binding.action, actionAt[n]!]);
        else if (!names.has(binding.action)) own(binding.action, actionAt[n]!);
        names.add(binding.action);
      }
    }
  }
  for (const [action, at] of borrowers) {
    if (!owners.has(action) && !shorthandActions.has(action)) {
      parser.fail(at, 304, `${action} has no handler; add onAction here or to a Button, Keymap or VirtualList of this module`);
    }
  }
}
