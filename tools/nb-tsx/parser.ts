export type Code = 101 | 102 | 201 | 202 | 301 | 302 | 303 | 304 | 401;

export class Diagnostic extends Error {
  constructor(file: string, source: string, offset: number, readonly code: Code, message: string) {
    const lines = source.slice(0, offset).split(/\r\n|[\n\r\u2028\u2029]/);
    super(`${file}:${lines.length}:${lines.at(-1)!.length + 1}: error NBTSX-${code}: ${message}`);
  }
}

export interface Token {
  kind: "word" | "string" | "number" | "punct" | "opaque";
  text: string;
  start: number;
  end: number;
  interpolations?: Expression[];
}

export interface Expression {
  start: number;
  end: number;
  tokens: Token[];
}

export interface Prop {
  name: string;
  start: number;
  value: Expression | Token | null;
}

export interface Element {
  start: number;
  end: number;
  tag: string;
  typeArgs: Token[];
  props: Prop[];
  children: (Expression | Token | Element)[];
}

function wordStart(char: string) {
  return /[\p{ID_Start}_$]/u.test(char);
}

function wordPart(char: string) {
  return /[\p{ID_Continue}$]/u.test(char);
}

export class Parser {
  private pos = 0;
  readonly tokens: Token[] = [];
  readonly elements = new Map<number, Element>();
  readonly groups: Token[][] = [];
  readonly comments: Token[] = [];
  readonly parens: { start: number; end: number; tokens: Token[] }[] = [];
  readonly blocks: { start: number; end: number; tokens: Token[] }[] = [];

  constructor(readonly file: string, readonly source: string, private readonly tsx: boolean) {
    this.scan(this.tokens);
  }

  fail(offset: number, code: Code, message: string): never {
    throw new Diagnostic(this.file, this.source, offset, code, message);
  }

  isPropertyKey(token: Token): boolean {
    return this.blocks.some((block) =>
      block.tokens.some((item, index) => item === token &&
        block.tokens[index + 1]?.text === ":" && (index === 0 || block.tokens[index - 1]?.text === ",") &&
        !this.parens.some((param) => param.start > block.start &&
          param.start < token.start && param.end > token.start)));
  }

  auditTypeSyntax() {
    for (const group of this.groups) {
      for (const [i, token] of group.entries()) {
        if (token.kind !== "word" || token.text !== "any") continue;
        const previous = group[i - 1];
        const member = previous?.text === "." || previous?.text === "?.";
        if (!member && !this.isPropertyKey(token)) {
          this.fail(previous?.text === "as" ? previous.start : token.start, 301,
            "explicit any is forbidden in a restricted TSX project");
        }
      }
    }
  }

  private at() {
    return this.source[this.pos] ?? "";
  }

  private starts(text: string) {
    return this.source.startsWith(text, this.pos);
  }

  private space(comments = true) {
    while (this.at()) {
      if (/\s/.test(this.at())) {
        this.pos++;
      } else if (comments && this.starts("//")) {
        const start = this.pos;
        while (this.at() && !/[\n\r\u2028\u2029]/.test(this.at())) this.pos++;
        this.comments.push(this.token("opaque", start));
      } else if (comments && this.starts("/*")) {
        const start = this.pos;
        const end = this.source.indexOf("*/", this.pos + 2);
        this.pos = end < 0 ? this.source.length : end + 2;
        this.comments.push(this.token("opaque", start));
      } else {
        break;
      }
    }
  }

  private token(kind: Token["kind"], start: number): Token {
    return { kind, text: this.source.slice(start, this.pos), start, end: this.pos };
  }

  private quoted(quote: string, interpolate: boolean): Token {
    const start = this.pos++;
    const interpolations: Expression[] = [];
    while (this.at()) {
      if (this.at() === quote) {
        this.pos++;
        break;
      }
      if (this.at() === "\\" && interpolate) {
        this.pos += 2;
      } else if (quote === "`" && this.starts("${")) {
        this.pos++;
        interpolations.push(this.expression());
      } else {
        this.pos++;
      }
    }
    const token = this.token(quote === "`" ? "opaque" : "string", start);
    return interpolations.length ? { ...token, interpolations } : token;
  }

  private regex(): Token | undefined {
    const start = this.pos++;
    let inClass = false;
    while (this.at() && !/[\n\r\u2028\u2029]/.test(this.at())) {
      const char = this.at();
      this.pos++;
      if (char === "\\") {
        this.pos++;
      } else if (char === "[") {
        inClass = true;
      } else if (char === "]") {
        inClass = false;
      } else if (char === "/" && !inClass) {
        while (wordPart(this.at())) this.pos++;
        return this.token("opaque", start);
      }
    }
    this.pos = start;
    return undefined;
  }

  private scan(tokens: Token[], until?: string, typeAngles = false) {
    this.groups.push(tokens);
    if (this.pos === 0 && this.starts("#!")) {
      while (this.at() && !/[\n\r]/.test(this.at())) this.pos++;
    }
    while (true) {
      this.space();
      const char = this.at();
      if (!char || char === until) return;
      const start = this.pos;
      const prev = tokens.at(-1);
      const prefix = !prev || /^(?:[=({\[;,!:?]|=>|return|yield|case|throw|else|do|await|typeof|void|delete|in|instanceof|&&|\|\||\?\?|[+*-])$/.test(prev.text);
      if (char === "'" || char === '"' || char === "`") {
        tokens.push(this.quoted(char, true));
      } else if (
        this.tsx && !typeAngles && (prefix || this.afterControl(tokens)) && char === "<" &&
        (wordStart(this.source[start + 1] ?? "") || this.source[start + 1] === ">") &&
        !/^<[\w$]+\s*(?:,|extends\s+[^=>]|>\s*\([^<>]*?\)\s*=>)/.test(this.source.slice(start))
      ) {
        this.element();
        tokens.push(this.token("opaque", start));
      } else if (char === "/" && (prefix || this.afterControl(tokens))) {
        const regex = this.regex();
        if (regex) tokens.push(regex);
        else this.punct(tokens);
      } else if (wordStart(char) || this.starts("\\u")) {
        const identifier = /^(?:[\p{ID_Start}_$]|\\u(?:[\da-fA-F]{4}|\{[\da-fA-F]+\}))(?:[\p{ID_Continue}$\u200c\u200d]|\\u(?:[\da-fA-F]{4}|\{[\da-fA-F]+\}))*/u.exec(this.source.slice(start));
        if (!identifier) {
          this.punct(tokens);
          continue;
        }
        this.pos += identifier[0].length;
        const token = this.token("word", start);
        tokens.push({ ...token, text: token.text.includes("\\")
          ? stringValue({ ...token, text: '"' + token.text + '"' }) : token.text });
      } else if (/\d/.test(char) || (char === "." && /\d/.test(this.source[start + 1] ?? ""))) {
        const number = /^(?:0[xob][\da-f_]+|(?:\d[\d_]*(?:\.[\d_]*)?|\.[\d_]+)(?:e[+-]?[\d_]+)?)/i.exec(this.source.slice(start));
        this.pos += number![0].length;
        tokens.push(this.token("number", start));
      } else if (char === "(" || char === "[" || char === "{" || (typeAngles && char === "<")) {
        this.punct(tokens);
        const inner: Token[] = [];
        const close = char === "(" ? ")" : char === "[" ? "]" : char === "<" ? ">" : "}";
        this.scan(inner, close, typeAngles);
        for (const token of inner) tokens.push(token);
        if (this.at() === close) this.punct(tokens);
        if (char === "{" && !typeAngles) this.blocks.push({ start, end: this.pos, tokens: inner });
        if (char === "(" && !typeAngles) this.parens.push({ start, end: this.pos, tokens: inner });
      } else {
        this.punct(tokens);
      }
    }
  }

  private afterControl(tokens: Token[]) {
    if (tokens.at(-1)?.text !== ")") return false;
    let depth = 0;
    for (let i = tokens.length - 1; i >= 0; i--) {
      if (tokens[i]?.text === ")") depth++;
      if (tokens[i]?.text === "(" && --depth === 0) {
        return /^(if|while|for|with|switch|catch)$/.test(tokens[i - 1]?.text ?? "");
      }
    }
    return false;
  }

  private punct(tokens: Token[]) {
    const start = this.pos;
    const compound = ["...", "===", "!==", "=>", "?.", "&&", "||", "??", "==", "!=", "<=", ">="].find((p) => this.starts(p));
    this.pos += compound?.length ?? 1;
    tokens.push(this.token("punct", start));
  }

  private expression(): Expression {
    const start = ++this.pos;
    const tokens: Token[] = [];
    this.scan(tokens, "}");
    const end = this.pos++;
    return { start, end, tokens };
  }

  private name() {
    const start = this.pos;
    while (this.at() && /[\w$:\u0080-\uffff.-]/.test(this.at())) this.pos++;
    if (start === this.pos) this.fail(start, 301, "expected a JSX name");
    return this.source.slice(start, this.pos);
  }

  private element(): Element {
    const start = this.pos++;
    const tag = this.at() === ">" ? "" : this.name();
    const typeArgs: Token[] = [];
    const props: Prop[] = [];
    const children: Element["children"] = [];
    if (this.at() === "<") {
      this.pos++;
      this.scan(typeArgs, ">", true);
      this.pos++;
    }
    this.space();
    while (this.at() && !this.starts("/>") && this.at() !== ">") {
      const offset = this.pos;
      if (this.at() === "{") {
        props.push({ name: "...", start: offset, value: this.expression() });
      } else {
        const name = this.name();
        this.space();
        let value: Prop["value"] = null;
        if (this.at() === "=") {
          this.pos++;
          this.space();
          const char = this.at();
          if (char === "{") value = this.expression();
          else if (char === "'" || char === '"') value = this.quoted(char, false);
          else if (char === "<") {
            const node = this.element();
            value = { start: node.start, end: node.end, tokens: [this.token("opaque", node.start)] };
          } else {
            this.fail(this.pos, 301, "expected a JSX attribute value");
          }
        }
        props.push({ name, start: offset, value });
      }
      this.space();
    }
    if (this.starts("/>")) {
      this.pos += 2;
    } else {
      this.pos++;
      while (this.at() && !this.starts("</")) {
        if (this.at() === "<") children.push(this.element());
        else if (this.at() === "{") children.push(this.expression());
        else {
          const begin = this.pos;
          while (this.at() && !/[<{]/.test(this.at())) this.pos++;
          children.push(this.token("string", begin));
        }
      }
      if (!this.starts("</")) this.fail(start, 301, "unclosed JSX element");
      this.pos += 2;
      if (tag && this.name() !== tag) this.fail(this.pos, 301, "mismatched JSX tag");
      this.space(false);
      if (this.at() !== ">") this.fail(this.pos, 301, "expected end of JSX tag");
      this.pos++;
    }
    const node = { start, end: this.pos, tag, typeArgs, props, children };
    this.elements.set(start, node);
    return node;
  }
}

export function stringValue(token: Token): string {
  // Decode JS literals without evaluating source. Bun check has already validated the escapes.
  // Only lowercase `u` and `x` start a code point; `\U0061` is `U0061`.
  return token.text.slice(1, -1).replace(
    /\\(?:u\{([a-fA-F\d]+)\}|u([a-fA-F\d]{4})|x([a-fA-F\d]{2})|(\r\n|[\s\S]))/g,
    (_match, wide: string | undefined, unicode: string | undefined,
      hex: string | undefined, simple: string | undefined) => {
      const digits = wide ?? unicode ?? hex;
      if (digits !== undefined) return String.fromCodePoint(parseInt(digits, 16));
      const escapes: Record<string, string> = {
        n: "\n", r: "\r", t: "\t", b: "\b", f: "\f", v: "\v", "0": "\0",
        "\n": "", "\r": "", "\r\n": "", "\u2028": "", "\u2029": "",
      };
      return escapes[simple!] ?? simple!;
    },
  );
}

export function jsxText(text: string): string {
  const names: Record<string, string> = { amp: "&", lt: "<", gt: ">", quot: '"', apos: "'", nbsp: "\u00a0" };
  return text.replace(/&(#x[\da-f]+|#\d+|\w+);/gi, (all, entity: string) => {
    if (!entity.startsWith("#")) return names[entity] ?? all;
    const hex = entity[1]?.toLowerCase() === "x";
    const cp = parseInt(entity.slice(hex ? 2 : 1), hex ? 16 : 10);
    return cp <= 0x10ffff ? String.fromCodePoint(cp) : all;
  });
}

export function literal(value: Prop["value"]): string | number | boolean | undefined {
  if (!value) return true;
  if (!("tokens" in value)) return jsxText(value.text.slice(1, -1));
  if (value.tokens.length !== 1) return undefined;
  const token = value.tokens[0]!;
  if (token.kind === "string") return stringValue(token);
  if (token.kind === "number") return Number(token.text.replaceAll("_", ""));
  if (token.text === "true" || token.text === "false") return token.text === "true";
  return undefined;
}
