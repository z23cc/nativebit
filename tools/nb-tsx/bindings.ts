import type { Parser, Token } from "./parser.ts";
import { stringValue } from "./parser.ts";

type Binding =
  | { kind: "shadow" | "literal"; offset: number }
  | { kind: "signal"; offset: number; callee: Token }
  | { kind: "form"; offset: number; callee: Token; operation: string };

interface Scope {
  start: number;
  end: number;
  bindings: Map<string, Binding>;
}

const declaration = new Set(["const", "let", "var", "function", "class"]);
const control = new Set(["if", "for", "while", "switch", "with"]);
const statement = /^(?:const|let|var|return|throw|export|if|for|while|switch|try|function|class|void)$/;

function initializerEnds(parser: Parser, current: Token, next: Token | undefined) {
  return !next || /^[;,}]$/.test(next.text) ||
    (statement.test(next.text) && /[\r\n]/.test(parser.source.slice(current.end, next.start)));
}

function afterAngles(tokens: Token[], pos: number) {
  if (tokens[pos]?.text !== "<") return pos;
  let depth = 0;
  do {
    if (tokens[pos]?.text === "<") depth++;
    if (tokens[pos]?.text === ">") depth--;
    pos++;
  } while (depth && pos < tokens.length);
  return pos;
}


export class Bindings {
  private readonly scopes: Scope[];

  constructor(parser: Parser, private readonly imports: ReadonlyMap<string, string>) {
    this.scopes = [
      ...parser.blocks.map(({ start, end }) => ({ start, end, bindings: new Map<string, Binding>() })),
      { start: -1, end: parser.source.length + 1, bindings: new Map() },
    ].sort((a, b) => a.end - a.start - (b.end - b.start));
    const index = new Map<number, Token>();
    for (const group of parser.groups) {
      for (const token of group) index.set(token.start, token);
    }
    const tokens = [...index.values()].sort((a, b) => a.start - b.start);
    const positions = new Map(tokens.map((token, i) => [token.start, i]));
    const parens = new Map(parser.parens.map((group) => [group.start, group.end]));
    const directCall = (callee: number) => {
      const open = tokens[afterAngles(tokens, callee + 1)];
      const end = open && parens.get(open.start);
      const close = end === undefined ? undefined : positions.get(end - 1);
      return close !== undefined && initializerEnds(parser, tokens[close]!, tokens[close + 1]);
    };
    for (const params of parser.parens) {
      const open = positions.get(params.start);
      const close = positions.get(params.end - 1);
      if (open === undefined || close === undefined || control.has(tokens[open - 1]?.text ?? "")) continue;
      let after = close + 1;
      // A return annotation may sit between parameters and the body.
      if (tokens[after]?.text === ":") {
        after++;
        while (tokens[after]?.kind === "word" || /^[.|&?,\[\]]$/.test(tokens[after]?.text ?? "") ||
          tokens[after]?.text === "<") {
          after = tokens[after]?.text === "<" ? afterAngles(tokens, after) : after + 1;
        }
      }
      const next = tokens[after];
      const previous = tokens[open - 1];
      if (next?.text !== "=>" && !(next?.text === "{" &&
        (previous?.kind === "word" || previous?.text === ">"))) continue;
      this.addParameters(params.tokens, after, tokens);
    }
    for (const [i, token] of tokens.entries()) {
      if (token.kind !== "word") continue;
      if (tokens[i + 1]?.text === "=>" && token.text !== "async") {
        this.addParameters([token], i + 1, tokens);
      }
      if (!declaration.has(token.text) || tokens[i - 1]?.text === ".") continue;
      const binding = tokens[i + 1];
      if (!binding) continue;
      const scope = this.containing(token.start)[0]!;
      if (binding.text === "[" || binding.text === "{") {
        const close = binding.text === "[" ? "]" : "}";
        const end = tokens.findIndex((t, j) => j > i + 1 && t.text === close);
        if (end === -1) continue;
        for (const item of tokens.slice(i + 2, end)) {
          if (item.kind === "word") this.add(scope, item, { kind: "shadow", offset: item.start });
        }
        const first = tokens[i + 2];
        const callee = tokens[end + 2];
        if (token.text === "const" && binding.text === "[" && first?.kind === "word" &&
          (tokens[i + 3]?.text === "," || tokens[i + 3]?.text === "]") &&
          tokens[end + 1]?.text === "=" && callee?.kind === "word" &&
          directCall(end + 2)) {
          scope.bindings.set(first.text, { kind: "signal", offset: first.start, callee });
        }
        continue;
      }
      if (binding.kind !== "word") continue;
      const value = tokens[i + 3];
      let definition: Binding = { kind: "shadow", offset: binding.start };
      if (token.text === "const" && tokens[i + 2]?.text === "=" && value) {
        const next = tokens[i + 4];
        const arg = tokens[i + 5];
        if (value.kind === "word" && next?.text === "(" && arg?.kind === "string" &&
          tokens[i + 6]?.text === "," && directCall(i + 3)) {
          definition = { kind: "form", offset: binding.start, callee: value, operation: stringValue(arg) };
        } else if ((value.kind === "number" || value.kind === "string" || /^(true|false|null)$/.test(value.text)) &&
          initializerEnds(parser, value, next)) {
          definition = { kind: "literal", offset: binding.start };
        }
      }
      this.add(scope, binding, definition);
    }
  }

  private add(scope: Scope, token: Token, binding: Binding) {
    scope.bindings.set(token.text, scope.bindings.has(token.text)
      ? { kind: "shadow", offset: token.start } : binding);
  }

  private containing(offset: number) {
    return this.scopes.filter((scope) => scope.start < offset && scope.end > offset);
  }

  private addParameters(params: Token[], after: number, tokens: Token[]) {
    const arrow = tokens[after]?.text === "=>";
    const body = tokens[after + Number(arrow)];
    if (!body) return;
    let scope = this.scopes.find((item) => item.start === body.start);
    if (!scope && arrow) {
      let depth = 0;
      let end = after + 1;
      for (; end < tokens.length; end++) {
        const text = tokens[end]!.text;
        if (depth === 0 && /^[;,})\]]$/.test(text)) break;
        if (/^[([{]$/.test(text)) depth++;
        if (/^[)\]}]$/.test(text)) depth--;
      }
      scope = { start: body.start - 0.5, end: tokens[end]?.start ?? Infinity, bindings: new Map() };
      this.scopes.push(scope);
      this.scopes.sort((a, b) => a.end - a.start - (b.end - b.start));
    }
    if (!scope) return;
    for (const token of params) {
      if (token.kind === "word") this.add(scope, token, { kind: "shadow", offset: token.start });
    }
  }

  private resolve(token: Token): Binding | undefined {
    for (const scope of this.containing(token.start)) {
      const found = scope.bindings.get(token.text);
      if (found) return found.offset < token.start ? found : { kind: "shadow", offset: found.offset };
    }
    return undefined;
  }

  private imported(token: Token, name: string) {
    return this.imports.get(token.text) === name && !this.resolve(token);
  }

  source(token: Token): "signal" | "literal" | undefined {
    const binding = this.resolve(token);
    if (binding?.kind === "signal" && this.imported(binding.callee, "createSignal")) return "signal";
    if (binding?.kind === "literal") return "literal";
    return undefined;
  }

  operation(tokens: Token[]): string | undefined {
    const first = tokens[0];
    if (first?.kind !== "word") return undefined;
    if (tokens.length === 1) {
      const binding = this.resolve(first);
      if (binding?.kind === "form" && this.imported(binding.callee, "openForm")) return binding.operation;
    } else if (tokens[1]?.text === "(" && tokens[2]?.kind === "string" &&
      tokens[3]?.text === "," && this.imported(first, "openForm")) {
      return stringValue(tokens[2]);
    }
    return undefined;
  }
}
