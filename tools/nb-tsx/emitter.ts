import { Bindings } from "./bindings.ts";
import { validateList } from "./list-analysis.ts";
import type { Contract } from "./contract.ts";
import { jsxText, literal, stringValue } from "./parser.ts";
import type { Element, Parser, Prop, Token } from "./parser.ts";
import { checkHandlers, extractKeymap, maxKeymaps } from "./keymaps.ts";
import type { Keymap, KeymapSite } from "./keymaps.ts";
import { expressionTokens, extractTemplate } from "./templates.ts";
import type { Template } from "./templates.ts";

const runtime = "@nativebit/tsx";
const primitives = new Set([
  "Box", "Text", "Button", "Show", "VirtualList", "Field", "SecretField", "FocusScope", "Keymap",
]);
const widgets = new Set(["text", "enum", "stepper", "checkbox", "multiline"]);

interface RuntimeImports {
  /** Local name to the runtime export it binds. */
  bindings: Map<string, string>;
  /** Starts of the tokens inside a runtime import's braces. */
  importSpecifiers: Set<number>;
}

interface Specifier { imported: Token; local: Token; type: boolean }

/**
 * Reads the module's import and export declarations, once: every other check
 * sees the runtime only through the bindings this returns.
 *
 * The static checks see the runtime's primitives only through named
 * imports. A namespace, default or quoted-name import, a re-export or an
 * import-equals would let `nb.Keymap({...})` and the like reach the runtime
 * unchecked, so each is NBTSX-301. Dynamic `import()` is an expression and
 * is checked where expressions are; see `validate`.
 */
function runtimeImports(parser: Parser): RuntimeImports {
  const tokens = parser.tokens;
  const bindings = new Map<string, string>();
  const importSpecifiers = new Set<number>();
  const isRuntime = (token: Token | undefined) => token?.kind === "string" && stringValue(token) === runtime;
  // `{ a, type b, c as d, "e" as f }` from tokens[open]; returns the index after `}`.
  const named = (open: number, specifiers: Specifier[]) => {
    let j = open + 1;
    while (tokens[j] && tokens[j]!.text !== "}") {
      let type = false;
      if (tokens[j]!.text === "type" && ![",", "}", "as"].includes(tokens[j + 1]?.text ?? "")) {
        type = true;
        j++;
      }
      const imported = tokens[j]!;
      let local = imported;
      if (tokens[j + 1]?.text === "as") {
        local = tokens[j + 2]!;
        j += 2;
      }
      specifiers.push({ imported, local, type });
      j++;
      if (tokens[j]?.text === ",") j++;
      else if (tokens[j]?.text !== "}") return -1;
    }
    return tokens[j] ? j + 1 : -1;
  };
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i]!;
    if (token.kind !== "word" || (token.text !== "import" && token.text !== "export")) continue;
    const previous = tokens[i - 1]?.text;
    const next = tokens[i + 1];
    if (previous === "." || previous === "?." || next?.text === ":") continue;
    const fail = (message: string): never => parser.fail(token.start, 301, message);
    const byNameOnly = `import ${runtime} by name, as in import { Keymap } from "${runtime}"`;
    if (token.text === "export") {
      // `export {…} from`, `export * from` and `export * as x from` re-export;
      // any other `export` declares something of this module.
      let j = i + 1;
      if (tokens[j]?.text === "type") continue;
      if (tokens[j]?.text === "*") j += tokens[j + 1]?.text === "as" ? 3 : 1;
      else if (tokens[j]?.text === "{") j = named(j, []);
      else continue;
      if (j > 0 && tokens[j]?.text === "from" && isRuntime(tokens[j + 1])) {
        fail(`${runtime} cannot be re-exported; import its exports by name`);
      }
      continue;
    }
    // `import(…)` and `import.meta` are expressions; `import "x"` binds nothing.
    if (next?.text === "(" || next?.text === "." || next?.kind === "string") continue;
    let j = i + 1;
    let typeOnly = false;
    if (tokens[j]?.text === "type" && tokens[j + 1]?.text !== "," && tokens[j + 1]?.text !== "from" &&
      tokens[j + 1]?.text !== "=") {
      typeOnly = true;
      j++;
    }
    const specifiers: Specifier[] = [];
    let whole = false;
    if (tokens[j]?.kind === "word") {
      // A default import, or `x = require("…")`.
      whole = true;
      j++;
      if (tokens[j]?.text === "=") {
        if (tokens[j + 1]?.text === "require" && isRuntime(tokens[j + 3])) fail(byNameOnly);
        continue;
      }
      if (tokens[j]?.text === ",") j++;
    }
    if (tokens[j]?.text === "*" && tokens[j + 1]?.text === "as" && tokens[j + 2]?.kind === "word") {
      whole = true;
      j += 3;
    } else if (tokens[j]?.text === "{") {
      j = named(j, specifiers);
    }
    if (j < 0 || tokens[j]?.text !== "from" || tokens[j + 1]?.kind !== "string") {
      fail("unsupported import declaration");
    }
    if (!isRuntime(tokens[j + 1]) || typeOnly) continue;
    if (whole) fail(byNameOnly);
    for (const { imported, local, type } of specifiers) {
      if (imported.kind !== "word") fail(byNameOnly);
      for (const item of [imported, local]) importSpecifiers.add(item.start);
      if (type) continue;
      const name = imported.text;
      if (primitives.has(name) || name === "createSignal" || name === "openForm") bindings.set(local.text, name);
    }
  }
  return { bindings, importSpecifiers };
}

export interface Tables {
  templates: Map<string, Template>;
  keymaps: Map<string, Keymap>;
}

function validate(parser: Parser, imports: ReturnType<typeof runtimeImports>, contract: Contract,
  tables: Tables): { tags: Map<number, string>; keymapIds: Map<number, string> } {
  const { templates, keymaps } = tables;
  const bindings = new Bindings(parser, imports.bindings);
  const tags = new Map<number, string>();
  const rowActions = new Map<number, string>();
  for (const group of parser.groups) {
    for (const [i, token] of group.entries()) {
      if (token.kind !== "word") continue;
      const previous = group[i - 1];
      const member = previous?.text === "." || previous?.text === "?.";
      if (primitives.has(imports.bindings.get(token.text) ?? "") &&
        !imports.importSpecifiers.has(token.start) && !member && !parser.isPropertyKey(token)) {
        parser.fail(token.start, 301, `imported JSX name ${token.text} is reserved for primitive tags`);
      }
      // Every expression, JSX attributes included, is in some group.
      if (token.text === "import" && group[i + 1]?.text === "(" && !member) {
        const specifier = group[i + 2];
        if (specifier?.kind !== "string") parser.fail(token.start, 301, "dynamic module specifier is forbidden");
        if (stringValue(specifier) === runtime && previous?.text !== "typeof") {
          parser.fail(token.start, 301, `${runtime} cannot be imported dynamically; import its exports by name`);
        }
      }
    }
  }
  for (const node of [...parser.elements.values()].sort((a, b) => a.start - b.start)) {
    const tag = imports.bindings.get(node.tag);
    if (!tag || !primitives.has(tag)) {
      parser.fail(node.start, 301, `unsupported JSX tag <${node.tag}>; import an @nativebit/tsx primitive`);
    }
    tags.set(node.start, tag);
    const seen = new Set<string>();
    for (const prop of node.props) {
      if (prop.name === "...") parser.fail(prop.start, 301, "JSX prop spread is forbidden");
      if (prop.name === "__nbOperation" || prop.name === "__nbKeymap" || seen.has(prop.name)) {
        parser.fail(prop.start, 301, `unsupported duplicate or reserved prop ${prop.name}`);
      }
      seen.add(prop.name);
      if (tag === "FocusScope" && prop.name === "roving" && literal(prop.value) !== "horizontal") {
        parser.fail(prop.start, 305, 'FocusScope roving must be the string literal "horizontal"');
      }
      if (tag !== "Field" && tag !== "SecretField") continue;
      if (prop.name === "value" || prop.name === "onInput") {
        parser.fail(prop.start, 101, `controlled ${prop.name} is forbidden; bind via form and pointer`);
      }
    }
    if (tag === "Field" || tag === "SecretField") {
      const prop = node.props.find((item) => item.name === "pointer");
      const pointer = prop ? literal(prop.value) : undefined;
      if (typeof pointer !== "string") {
        parser.fail(prop?.start ?? node.start, 102, "pointer must be a string literal");
      } else {
        const form = node.props.find((item) => item.name === "form");
        const declared = node.typeArgs.length === 1 && node.typeArgs[0]?.kind === "string"
          ? stringValue(node.typeArgs[0]) : undefined;
        const inferred = form && bindings.operation(expressionTokens(form));
        const kind = contract.pointerKind(inferred ?? declared, pointer);
        if (kind !== (tag === "Field" ? "readable" : "writeOnly")) {
          parser.fail(prop!.start, 202, `${pointer} is ${kind} in the authoritative contract for <${tag}>`);
        }
      }
    }
    if (tag === "Field") {
      const widget = node.props.find((item) => item.name === "widget");
      if (widget && !widgets.has(literal(widget.value) as string)) {
        parser.fail(widget.start, 102, `widget must be one of ${[...widgets].join(", ")} as a string literal`);
      }
    }
    if (tag === "Field" || tag === "SecretField") {
      const style = node.props.find((item) => item.name === "styleId");
      const id = style && literal(style.value);
      if (style && !(typeof id === "number" && Number.isInteger(id) && id >= 0 && id <= 0x7fffffff)) {
        parser.fail(style.start, 102, `a ${tag} styleId must be an integer literal from 0 to 2147483647`);
      }
    }
    for (const child of node.children) {
      if ("tokens" in child && child.tokens[0]?.text === "...") {
        parser.fail(child.tokens[0].start, 301, "JSX child spread is forbidden");
      }
    }
    if (tag === "VirtualList") {
      validateList(parser, node, bindings);
      const template = extractTemplate(parser, node, contract);
      if (templates.has(template.id)) parser.fail(node.start, 202, `duplicate template ID ${template.id}`);
      templates.set(template.id, template);
      if (template.on_click_action !== undefined) rowActions.set(node.start, template.on_click_action);
    }
  }
  const keymapIds = new Map<number, string>();
  const sites = new Map<number, KeymapSite>();
  const nodes = [...parser.elements.values()].sort((a, b) => a.start - b.start);
  for (const node of nodes) {
    // Each Keymap binds to the element around it, and a node takes one.
    const nested = node.children.filter((child) => "tag" in child && tags.get(child.start) === "Keymap");
    if (nested.length > 1) {
      parser.fail(nested[1]!.start, 303, "an element takes one Keymap; merge the bindings into one table");
    }
    if (tags.get(node.start) !== "Keymap") continue;
    const site = extractKeymap(parser, node);
    const { keymap } = site;
    const previous = keymaps.get(keymap.id);
    if (previous && JSON.stringify(previous) !== JSON.stringify(keymap)) {
      parser.fail(node.start, 303, `keymap ID collision ${keymap.id}`);
    }
    if (!previous && keymaps.size >= maxKeymaps) {
      parser.fail(node.start, 303, `an app holds at most ${maxKeymaps} distinct Keymap tables`);
    }
    keymaps.set(keymap.id, keymap);
    keymapIds.set(node.start, keymap.id);
    sites.set(node.start, site);
  }
  checkHandlers(parser, nodes, tags, sites, rowActions);
  return { tags, keymapIds };
}

export function lower(parser: Parser, contract: Contract, tables: Tables): string {
  parser.auditTypeSyntax();
  const { tags, keymapIds } = validate(parser, runtimeImports(parser), contract, tables);
  if (tags.size === 0) return parser.source;
  // Keep the synthetic binding distinct even from source identifiers written with escapes.
  let factory = "__nbtsx_jsx";
  const identifiers = new Set(parser.groups.flat().filter((token) => token.kind === "word").map((token) => token.text));
  while (identifiers.has(factory)) factory += "_";
  const nodes = [...parser.elements.values()].sort((a, b) => a.start - b.start);

  function range(start: number, end: number): string {
    let result = "";
    for (const node of nodes) {
      if (node.start < start) continue;
      if (node.start >= end) break;
      result += parser.source.slice(start, node.start) + render(node);
      start = node.end;
    }
    return result + parser.source.slice(start, end);
  }

  function propValue(prop: Prop): string {
    const value = prop.value;
    if (!value) return "true";
    if ("tokens" in value) return `(${range(value.start, value.end)}\n)`;
    return JSON.stringify(literal(value));
  }

  function render(node: Element): string {
    const tag = tags.get(node.start)!;
    // Static tables live in the manifest; the bundle keeps only their IDs.
    const props = node.props
      .filter((p) => !(p.name === "rowTemplate" && tag === "VirtualList") && !(p.name === "bindings" && tag === "Keymap"))
      .map((p) => `[${JSON.stringify(p.name)}]:${propValue(p)}`);
    const keymap = keymapIds.get(node.start);
    if (keymap) props.push(`__nbKeymap:${JSON.stringify(keymap)}`);
    if (tag === "Field" || tag === "SecretField") {
      const operation = node.typeArgs.length === 1 && node.typeArgs[0]?.kind === "string"
        ? stringValue(node.typeArgs[0]) : undefined;
      const form = node.props.find((p) => p.name === "form");
      if (operation) props.push(`__nbOperation:${JSON.stringify(operation)}`);
      else if (form && typeof literal(form.value) === "string") {
        parser.fail(form.start, 301, "a named form requires an explicit string literal operation type");
      }
    }
    const children: string[] = [];
    for (const child of node.children) {
      if ("tokens" in child) {
        if (child.tokens.length) children.push(`(${range(child.start, child.end)}\n)`);
      } else if ("tag" in child) {
        children.push(render(child));
      } else {
        const lines = child.text.split(/\r\n|\n|\r/);
        const content = lines.map((line, i) => {
          const spaces = line.replaceAll("\t", " ");
          return i === 0 ? (lines.length === 1 ? spaces : spaces.trimEnd()) :
            i === lines.length - 1 ? spaces.trimStart() : spaces.trim();
        }).filter(Boolean).join(" ");
        if (content) children.push(JSON.stringify(jsxText(content)));
      }
    }
    return `${factory}(${JSON.stringify(tag)},{${props.join(",")}}${children.map((c) => "," + c).join("")})`;
  }
  const source = range(0, parser.source.length);
  const shebangEnd = source.startsWith("#!") ? source.indexOf("\n") + 1 : 0;
  return source.slice(0, shebangEnd) +
    `import { jsx as ${factory} } from "${runtime}";\n` + source.slice(shebangEnd);
}

export function bundleEntry(entry: string, name: string, hash: string): string {
  return `import * as app from ${JSON.stringify(entry)};
import { createApp } from "@nativebit/tsx";
const lifecycle = createApp(app[${JSON.stringify(name)}], globalThis.__nbRowTemplatesJson, ${JSON.stringify(hash)});
if (typeof app[${JSON.stringify(name)}] !== "function") throw new TypeError("nb-tsx entry must export a component function");
globalThis.__nbApp = lifecycle;
export default lifecycle;
`;
}
