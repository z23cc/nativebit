import type { Contract } from "./contract.ts";
import { jsxText, literal, stringValue } from "./parser.ts";
import type { Element, Parser, Prop, Token } from "./parser.ts";
import { expressionTokens, extractTemplate } from "./templates.ts";
import type { Template } from "./templates.ts";

const runtime = "@nativebit/tsx";
const primitives = new Set(["Box", "Text", "Button", "Show", "VirtualList", "Field", "SecretField"]);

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
      if (primitives.has(imported) || imported === "createSignal") bindings.set(local, imported);
      while (j < end && tokens[j++]?.text !== ",") { /* advance to the next specifier */ }
    }
    i = end + 2;
  }
  return { bindings, importSpecifiers };
}

function signalGetters(tokens: Token[], imports: ReadonlyMap<string, string>) {
  const signals = new Set<string>();
  for (let i = 0; i < tokens.length; i++) {
    if (tokens[i]?.text !== "const" || tokens[i + 1]?.text !== "[" ||
      tokens[i + 2]?.kind !== "word") continue;
    const end = tokens.findIndex((token, index) => index > i + 2 && token.text === "]");
    if (end > 0 && tokens[end + 1]?.text === "=" && imports.get(tokens[end + 2]?.text ?? "") === "createSignal") {
      signals.add(tokens[i + 2]!.text);
    }
  }
  return signals;
}

function dynamicInList(parser: Parser, tokens: Token[], signals: ReadonlySet<string>) {
  for (const [i, token] of tokens.entries()) {
    let j = i + 1;
    if (tokens[j]?.text === "<" && token.kind === "word") {
      let depth = 0;
      do {
        if (tokens[j]?.text === "<") depth++;
        if (tokens[j]?.text === ">") depth--;
        j++;
      } while (j < tokens.length && depth > 0);
    }
    const next = tokens[j];
    if (token.text === "=>" || token.text === "function") {
      parser.fail(token.start, 201, "inline row callbacks are forbidden; use a static rowTemplate and onClickAction");
    }
    if (((token.kind === "word" || token.text === ")" || token.text === "]" ||
      token.kind === "opaque") && next?.text === "(" &&
      !(token.kind === "word" && signals.has(token.text) &&
        j === i + 1 && tokens[j + 1]?.text === ")" &&
        tokens[i - 1]?.text !== "." && tokens[i - 1]?.text !== "?.")) ||
      (token.text === "?." && next?.text === "(")) {
      parser.fail(token.start, 201, "call in the virtual-list expression is not a signal getter; use a static rowTemplate");
    }
  }
}

function validateList(parser: Parser, node: Element, signals: Set<string>) {
  for (const prop of node.props) {
    // This callback runs only on host-dispatched clicks, outside the row renderer.
    if (prop.name === "onAction") continue;
    const tokens = expressionTokens(prop);
    dynamicInList(parser, tokens, prop.name === "rowTemplate" ? new Set() : signals);
  }
  for (const child of node.children) {
    if ("tokens" in child) {
      dynamicInList(parser, child.tokens, new Set());
      if (child.tokens.length === 0) continue;
    } else if ("text" in child && !child.text.trim()) {
      continue;
    }
    parser.fail(child.start, 201, "VirtualList children are forbidden; use a static rowTemplate");
  }
}

function validate(parser: Parser, imports: ReturnType<typeof runtimeImports>, contract: Contract,
  templates: Map<string, Template>): Map<number, string> {
  const getters = signalGetters(parser.tokens, imports.bindings);
  const tags = new Map<number, string>();
  for (const group of parser.groups) {
    for (const [i, token] of group.entries()) {
      if (token.kind !== "word") continue;
      if (primitives.has(imports.bindings.get(token.text) ?? "") &&
        !imports.importSpecifiers.has(token.start) &&
        group[i - 1]?.text !== "." && group[i - 1]?.text !== "?.") {
        parser.fail(token.start, 301, `imported JSX name ${token.text} is reserved for primitive tags`);
      }
      if (token.text !== "as") continue;
      let next = i + 1;
      while (group[next]?.text === "(") next++;
      if (group[next]?.kind === "word" && group[next]?.text === "any") {
        parser.fail(token.start, 301, "as any is forbidden in a restricted TSX project");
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
      if (prop.name === "__nbOperation" || seen.has(prop.name)) {
        parser.fail(prop.start, 301, `unsupported duplicate or reserved prop ${prop.name}`);
      }
      seen.add(prop.name);
      if (tag !== "Field" && tag !== "SecretField") continue;
      if (prop.name === "value" || prop.name === "onInput") {
        parser.fail(prop.start, 101, `controlled ${prop.name} is forbidden; bind via form and pointer`);
      }
      if (prop.name === "pointer" && typeof literal(prop.value) !== "string") {
        parser.fail(prop.start, 102, "pointer must be a string literal");
      }
    }
    for (const child of node.children) {
      if ("tokens" in child && child.tokens[0]?.text === "...") {
        parser.fail(child.tokens[0].start, 301, "JSX child spread is forbidden");
      }
    }
    if (tag === "VirtualList") {
      validateList(parser, node, getters);
      const template = extractTemplate(parser, node, contract);
      if (templates.has(template.id)) parser.fail(node.start, 202, `duplicate template ID ${template.id}`);
      templates.set(template.id, template);
    }
  }
  return tags;
}

export function lower(parser: Parser, contract: Contract, templates: Map<string, Template>): string {
  const tags = validate(parser, runtimeImports(parser.tokens), contract, templates);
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
    const props = node.props.filter((p) => p.name !== "rowTemplate" || tag !== "VirtualList")
      .map((p) => `[${JSON.stringify(p.name)}]:${propValue(p)}`);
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
