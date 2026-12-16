import type { Bindings } from "./bindings.ts";
import type { Element, Parser, Token } from "./parser.ts";
import { expressionTokens } from "./templates.ts";

function reject(parser: Parser, at: number): never {
  return parser.fail(at, 201, "VirtualList requires static rows and scoped signal getters; use rowTemplate and onClickAction");
}

function staticExpression(parser: Parser, tokens: Token[], bindings: Bindings, offset: number) {
  let pos = 0;
  function take(text: string) {
    if (tokens[pos]?.text !== text) return false;
    pos++;
    return true;
  }
  function expect(text: string) {
    if (!take(text)) reject(parser, tokens[pos]?.start ?? offset);
  }
  function entries(end: string, member: () => void) {
    while (!take(end)) {
      member();
      if (!take(",")) {
        expect(end);
        break;
      }
    }
  }
  function value(): void {
    const token = tokens[pos++];
    if (!token) return reject(parser, offset);
    if (token.kind === "number" || token.kind === "string" || /^(true|false|null)$/.test(token.text)) return;
    if (/^[!+-]$/.test(token.text)) {
      value();
    } else if (token.text === "(") {
      expression();
      expect(")");
    } else if (token.text === "[") {
      entries("]", expression);
    } else if (token.text === "{") {
      entries("}", () => {
        const key = tokens[pos++];
        if (key?.kind !== "word" && key?.kind !== "string" && key?.kind !== "number") {
          reject(parser, key?.start ?? offset);
        }
        expect(":");
        expression();
      });
    } else if (token.kind === "word") {
      const definition = bindings.source(token);
      if (!definition) reject(parser, token.start);
      if (definition === "signal" && take("(")) expect(")");
    } else {
      reject(parser, token.start);
    }
  }
  function expression() {
    value();
    while (/^(?:[+*/%<>-]|<=|>=|={2,3}|!={1,2}|&&|\|\||\?\?)$/.test(tokens[pos]?.text ?? "")) {
      pos++;
      value();
    }
    if (take("?")) {
      expression();
      expect(":");
      expression();
    }
  }
  expression();
  if (pos !== tokens.length) reject(parser, tokens[pos]!.start);
}

function dynamicTemplate(parser: Parser, tokens: Token[]) {
  for (const [i, token] of tokens.entries()) {
    for (const interpolation of token.interpolations ?? []) dynamicTemplate(parser, interpolation.tokens);
    const next = tokens[i + 1];
    if (token.text === "=>" || token.text === "function") reject(parser, token.start);
    if (!(token.kind === "word" || [")", "]"].includes(token.text))) continue;
    if (next?.text === "(" || next?.text === "<" || next?.text.startsWith("`") ||
      ((next?.text === "!" || next?.text === "?.") && tokens[i + 2]?.text === "(")) {
      reject(parser, token.start);
    }
  }
}

export function validateList(parser: Parser, node: Element, bindings: Bindings) {
  for (const prop of node.props) {
    const tokens = expressionTokens(prop);
    if (prop.name === "rowTemplate") {
      dynamicTemplate(parser, tokens);
    } else if (prop.name === "onAction") {
      // The body runs only when the host dispatches a click.
      const first = tokens[0];
      const arrow = tokens.findIndex((token) => token.text === "=>");
      const inline = first?.text === "function" || (first?.text === "("
        ? arrow > 0 && tokens[arrow - 1]?.text === ")" &&
          !tokens.slice(0, arrow).some((token, i) => token.text === "(" && i !== 0)
        : arrow === 1 && first?.kind === "word");
      if (!inline && !(tokens.length === 1 && first?.kind === "word")) reject(parser, prop.start);
    } else if (prop.name !== "viewportHeight" && tokens.length) {
      staticExpression(parser, tokens, bindings, prop.start);
    }
  }
  for (const child of node.children) {
    if ("tokens" in child && child.tokens.length === 0) continue;
    if ("text" in child && !child.text.trim()) continue;
    reject(parser, child.start);
  }
}
