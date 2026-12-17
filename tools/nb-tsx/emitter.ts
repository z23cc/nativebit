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

function runtimeImports(tokens: Token[]) {
  const bindings = new Map<string, string>();
  const importSpecifiers = new Set<number>();
  for (let i = 0; i < tokens.length; i++) {
    if (tokens[i]?.text !== "import" || tokens[i + 1]?.text !== "{") continue;
    const end = tokens.findIndex((t, j) => j > i && t.text === "}");
    const path = tokens[end + 2];
    if (end < 0 || tokens[end + 1]?.text !== "from" || path?.kind !== "string" ||
      stringValue(path) !== runtime) continue;
    for (let j = i + 2; j < end; j++) importSpecifiers.add(tokens[j]!.start);
    for (let j = i + 2; j < end;) {
      const imported = tokens[j++]!.text;
      let local = imported;
      if (tokens[j]?.text === "as") {
        local = tokens[j + 1]!.text;
        j += 2;
      }
      if (primitives.has(imported) || imported === "createSignal" || imported === "openForm") bindings.set(local, imported);
      while (j < end && tokens[j++]?.text !== ",") { /* advance to the next specifier */ }
    }
    i = end + 2;
  }
  return { bindings, importSpecifiers };
}

/**
 * The static checks see the runtime's primitives only through named imports.
 * A namespace or default import, a re-export or a dynamic import would let
 * `nb.Keymap({...})` and the like reach the runtime unchecked.
 */
function auditRuntimeImports(parser: Parser) {
  const tokens = parser.tokens;
  const runtimePath = (token: Token | undefined) => token?.kind === "string" && stringValue(token) === runtime;
  for (let i = 0; i < tokens.length; i++) {
    const token = tokens[i]!;
    if (token.text !== "import" && token.text !== "export") continue;
    const previous = tokens[i - 1]?.text;
    if (previous === "." || previous === "?.") continue;
    if (token.text === "import" && tokens[i + 1]?.text === "(") {
      if (runtimePath(tokens[i + 2]) && previous !== "typeof") {
        parser.fail(token.start, 301, `${runtime} cannot be imported dynamically; import its exports by name`);
      }
      continue;
    }
    if (tokens[i + 1]?.text === "type") continue;
    let from = i + 1;
    while (from < tokens.length && from < i + 256 && tokens[from]!.text !== "from" &&
      tokens[from]!.text !== ";" && tokens[from]!.kind !== "string") from++;
    if (tokens[from]?.text !== "from" || !runtimePath(tokens[from + 1])) continue;
    const clause = tokens.slice(i + 1, from);
    if (token.text === "export") {
      parser.fail(token.start, 301, `${runtime} cannot be re-exported; import its exports by name`);
    }
    if (clause[0]?.text !== "{" || clause.at(-1)?.text !== "}") {
      parser.fail(token.start, 301, `import ${runtime} by name, as in import { Keymap } from "${runtime}"`);
    }
  }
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
  for (const group of parser.groups) {
    for (const [i, token] of group.entries()) {
      if (token.kind !== "word") continue;
      const previous = group[i - 1];
      const member = previous?.text === "." || previous?.text === "?.";
      if (primitives.has(imports.bindings.get(token.text) ?? "") &&
        !imports.importSpecifiers.has(token.start) && !member && !parser.isPropertyKey(token)) {
        parser.fail(token.start, 301, `imported JSX name ${token.text} is reserved for primitive tags`);
      }
      if (token.text === "import" && group[i + 1]?.text === "(" && group[i + 2]?.kind !== "string") {
        parser.fail(token.start, 301, "dynamic module specifier is forbidden");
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
  checkHandlers(parser, nodes, tags, sites);
  return { tags, keymapIds };
}

export function lower(parser: Parser, contract: Contract, tables: Tables): string {
  parser.auditTypeSyntax();
  auditRuntimeImports(parser);
  const { tags, keymapIds } = validate(parser, runtimeImports(parser.tokens), contract, tables);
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
