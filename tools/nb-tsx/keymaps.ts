import { literal, stringValue } from "./parser.ts";
import type { Element, Parser, Token } from "./parser.ts";
import { expressionTokens } from "./templates.ts";

export interface Keymap {
  id: string;
  bindings: { key: string; action: string }[];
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

/** The chord in canonical spelling, or the reason it is not one. */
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

/**
 * Reads a `<Keymap>` into its static table. `buttonActions` are the literal
 * `Button` actions of the same module: a Keymap without `onAction` dispatches
 * to them (or to a form shorthand), and one with `onAction` may not take them
 * over.
 */
export function extractKeymap(parser: Parser, node: Element, buttonActions: ReadonlySet<string>): Keymap {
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
  const actions: Token[] = [];
  const seen = new Set<string>();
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
    if (seen.has(chord)) parser.fail(key.start, 303, `key chord ${chord} is bound twice`);
    seen.add(chord);
    const action = stringValue(value);
    if (!actionName.test(action)) parser.fail(value.start, 303, `invalid action name ${JSON.stringify(action)}`);
    bindings.push({ key: chord, action });
    keys.push(key);
    actions.push(value);
    i += next?.text === "," ? 4 : 3;
  }
  if (bindings.length === 0) parser.fail(tokens[0]!.start, 303, "Keymap requires at least one binding");
  if (bindings.length > 64) parser.fail(keys[64]!.start, 303, "Keymap holds at most 64 bindings");
  const handler = props.get("onAction");
  if (handler) {
    if (!handlerShape(expressionTokens(handler))) {
      parser.fail(handler.start, 304, "onAction must be an inline function or a function name");
    }
    for (const [n, binding] of bindings.entries()) {
      if (buttonActions.has(binding.action)) {
        parser.fail(actions[n]!.start, 304, `${binding.action} is a Button action; omit onAction to dispatch to it`);
      }
    }
  } else {
    for (const [n, binding] of bindings.entries()) {
      if (!buttonActions.has(binding.action) && !shorthandActions.has(binding.action)) {
        parser.fail(actions[n]!.start, 304,
          `${binding.action} has no handler; add onAction or bind a Button action of this module`);
      }
    }
  }
  return { id: "km_" + fnv(JSON.stringify(bindings)), bindings };
}

/** The literal `action` of every Button in the module. */
export function buttonActions(nodes: Iterable<Element>, tags: ReadonlyMap<number, string>) {
  const out = new Set<string>();
  for (const node of nodes) {
    if (tags.get(node.start) !== "Button") continue;
    const action = node.props.find((prop) => prop.name === "action");
    const value = action ? literal(action.value) : undefined;
    if (typeof value === "string") out.add(value);
  }
  return out;
}
