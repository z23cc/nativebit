import { Parser, stringValue } from "./parser.ts";
import type { Token } from "./parser.ts";

interface Fields {
  readable: Set<string>;
  writeOnly: Set<string>;
  writeOnlyRoot: boolean;
}

type PointerKind = "readable" | "writeOnly" | "unknown";
type ClassifyPointer = (pointer: string) => PointerKind;

export interface Contract extends Fields {
  version: string;
  pointerKind(operation: string | undefined, pointer: string): PointerKind;
}

function contract(version: string, operations: Map<string, ClassifyPointer>): Contract {
  return {
    version,
    readable: new Set(),
    writeOnly: new Set(),
    writeOnlyRoot: false,
    pointerKind(operation, pointer) {
      if (operation !== undefined) return operations.get(operation)?.(pointer) ?? "unknown";
      let kind: PointerKind = "unknown";
      for (const classify of operations.values()) {
        const candidate = classify(pointer);
        if (candidate === "unknown") continue;
        if (kind !== "unknown" && kind !== candidate) return "unknown";
        kind = candidate;
      }
      return kind;
    },
  };
}

function object(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown> : {};
}

function schemaList(value: unknown): readonly unknown[] {
  return Array.isArray(value) ? value : [];
}

function variants(schema: Record<string, unknown>): readonly unknown[] {
  return ["anyOf", "oneOf", "allOf"].flatMap((keyword) => schemaList(schema[keyword]));
}

function marksSecret(raw: unknown): boolean {
  const schema = object(raw);
  return schema["writeOnly"] === true || variants(schema).some(marksSecret);
}

function containsSecret(raw: unknown): boolean {
  if (raw === null || typeof raw !== "object") return false;
  if (Array.isArray(raw)) return raw.some(containsSecret);
  const schema = object(raw);
  return schema["writeOnly"] === true ||
    Object.values(object(schema["properties"])).some(containsSecret) ||
    containsSecret(schema["items"]) || containsSecret(schema["additionalProperties"]) ||
    variants(schema).some(containsSecret);
}

function addSchema(target: Fields, raw: unknown, output: boolean, root = true, onSecretPath = false) {
  const schema = object(raw);
  const secretHere = onSecretPath || marksSecret(schema);
  if (root && secretHere) target.writeOnlyRoot = true;
  for (const variant of variants(schema)) addSchema(target, variant, output, root, secretHere);
  for (const [name, child] of Object.entries(object(schema["properties"]))) {
    if (containsSecret(child)) target.writeOnly.add(name);
    else if (secretHere) target.writeOnly.add(name);
    else if (root || output) target.readable.add(name);
    addSchema(target, child, output, false, secretHere);
  }
  const items = schema["items"];
  for (const item of Array.isArray(items) ? items : [items]) {
    if (item !== undefined) addSchema(target, item, output, false, secretHere);
  }
  if (typeof schema["additionalProperties"] === "object") {
    addSchema(target, schema["additionalProperties"], output, false, secretHere);
  }
}

function pointerParts(pointer: string): string[] | undefined {
  if (pointer === "") return [];
  if (!pointer.startsWith("/") || /~(?![01])/.test(pointer)) return undefined;
  return pointer.slice(1).split("/");
}

function fieldName(part: string): string {
  return part.replaceAll("~1", "/").replaceAll("~0", "~");
}

const arrayIndex = /^(?:0|[1-9][0-9]*)$/;

function schemaPointer(raw: unknown, path: readonly string[], onSecretPath = false): PointerKind {
  if (typeof raw !== "object" || raw === null || Array.isArray(raw)) return "unknown";
  const schema = object(raw);
  const secretHere = onSecretPath || marksSecret(schema);
  if (path.length === 0) return secretHere || containsSecret(schema) ? "writeOnly" : "readable";

  const [part, ...rest] = path;
  const key = fieldName(part!);
  const properties = object(schema["properties"]);
  const items = schema["items"];
  const mapValue = schema["additionalProperties"];
  let direct: PointerKind = "unknown";
  if (Object.hasOwn(properties, key)) {
    direct = schemaPointer(properties[key], rest, secretHere);
  } else if (items !== undefined && arrayIndex.test(key)) {
    direct = schemaPointer(Array.isArray(items) ? items[Number(key)] : items, rest, secretHere);
  } else if (typeof mapValue === "object" && mapValue !== null) {
    // The generated wildcard exposes a secret map value as a whole.
    if (secretHere || containsSecret(mapValue)) direct = rest.length === 0 ? "writeOnly" : "unknown";
    else direct = schemaPointer(mapValue, rest);
  }
  for (const variant of variants(schema)) {
    const kind = schemaPointer(variant, path, secretHere);
    if (kind === "writeOnly") return kind;
    if (direct === "unknown") direct = kind;
  }
  return direct;
}

export function fromIr(raw: unknown): Contract {
  const ir = object(raw);
  const service = object(ir["service"]);
  const title = service["title"];
  const version = service["version"];
  const ops = ir["operations"];
  if (ir["ir_version"] !== 1 || typeof title !== "string" || !title ||
    typeof version !== "string" || !version || !Array.isArray(ops)) {
    throw new Error("expected WebBit Contract IR v1 with service.title, service.version and operations");
  }
  const operations = new Map<string, ClassifyPointer>();
  const result = contract(`${title}@${version}`, operations);
  for (const rawOp of ops) {
    const op = object(rawOp);
    const input = op["input_schema"];
    if (typeof op["name"] !== "string" || input === null ||
      typeof input !== "object" || Array.isArray(input)) {
      throw new Error("invalid WebBit Contract IR operation");
    }
    operations.set(op["name"], (pointer) => {
      const path = pointerParts(pointer);
      if (!path) return "unknown";
      if (path.length === 0) return marksSecret(input) ? "writeOnly" : "unknown";
      return schemaPointer(input, path);
    });
    addSchema(result, input, false);
    addSchema(result, op["output_schema"], true);
  }
  return result;
}

function typeEnd(tokens: readonly Token[], start: number): number {
  let depth = 0;
  for (let i = start; i < tokens.length; i++) {
    const token = tokens[i]!;
    if (token.kind !== "punct") continue;
    if (depth === 0 && (token.text === ";" || token.text === "}")) return i;
    if (["{", "(", "[", "<"].includes(token.text)) depth++;
    if (["}", ")", "]", ">"].includes(token.text)) depth--;
  }
  return tokens.length;
}

function typeMembers(tokens: readonly Token[], start: number) {
  const members: { name: string | undefined; type: Token[] }[] = [];
  if (tokens[start]?.text !== "{") return members;
  for (let i = start + 1; i < tokens.length && tokens[i]?.text !== "}";) {
    if (tokens[i]?.text === "readonly") i++;
    const key = tokens[i++];
    if (!key) break;
    let name: string | undefined;
    if (key.text === "[") {
      while (i < tokens.length && tokens[i]?.text !== "]") i++;
      i++;
    } else {
      name = key.kind === "string" ? stringValue(key) : key.text;
    }
    if (tokens[i]?.text === "?") i++;
    if (tokens[i]?.text !== ":") break;
    const end = typeEnd(tokens, i + 1);
    members.push({ name, type: tokens.slice(i + 1, end) });
    i = tokens[end]?.text === ";" ? end + 1 : end;
  }
  return members;
}

function addOutputFields(target: Fields, type: readonly Token[], aliases: Map<string, Token[]>, seen: Set<string>) {
  for (const [i, token] of type.entries()) {
    if (token.text === "{") {
      for (const member of typeMembers(type, i)) {
        if (member.name !== undefined) target.readable.add(member.name);
      }
    }
    if (token.kind !== "word" || type[i + 1]?.text === ":" || type[i + 1]?.text === "?") continue;
    const alias = aliases.get(token.text);
    if (!alias || seen.has(token.text)) continue;
    seen.add(token.text);
    addOutputFields(target, alias, aliases, seen);
  }
}

type Part = { literal: string } | "index" | "key";

function pointerUnion(parser: Parser, type: readonly Token[]): Part[][] {
  const pointers: Part[][] = [];
  const syntax = type[0]?.text === "|" ? type.slice(1) : type;
  if (syntax.length === 1 && syntax[0]?.text === "never") return pointers;
  if (syntax.length % 2 !== 1) parser.fail(type[0]?.start ?? 0, 202, "invalid generated pointer union");
  for (const [i, token] of syntax.entries()) {
    if (i % 2 === 1 && token.text === "|") continue;
    if (i % 2 === 0 && token.kind === "string") {
      const parts = pointerParts(stringValue(token));
      if (parts) {
        pointers.push(parts.map((literal) => ({ literal })));
        continue;
      }
    }
    if (i % 2 === 0 && token.kind === "opaque" && token.text.startsWith("`/")) {
      const parts = token.text.slice(2, -1).split("/").map((part): Part => {
        if (part === "${number}") return "index";
        if (part === "${string}") return "key";
        if (Array.from(part.matchAll(/\\[\s\S]|\$\{/g)).some(([match]) => match === "${")) {
          parser.fail(token.start, 202, "invalid generated pointer template");
        }
        return { literal: stringValue({ ...token, text: "`" + part + "`" }) };
      });
      pointers.push(parts);
      continue;
    }
    parser.fail(token.start, 202, "invalid generated pointer union");
  }
  return pointers;
}

function matchesPointer(pattern: readonly Part[], path: readonly string[]): boolean {
  return pattern.length === path.length && pattern.every((part, i) =>
    part === "index" ? arrayIndex.test(path[i]!) : part === "key" || part.literal === path[i]);
}

export function fromGenerated(file: string, source: string, version: string): Contract {
  const parser = new Parser(file, source, false);
  const tokens = parser.tokens;
  const start = tokens.findIndex((t, i) =>
    t.text === "interface" && tokens[i + 1]?.text === "Operations" &&
    tokens[i + 2]?.text === "{");
  if (start < 0) parser.fail(0, 202, "expected generated Operations interface");

  const aliases = new Map<string, Token[]>();
  for (const [i, token] of tokens.entries()) {
    const name = tokens[i + 1];
    if (token.text === "type" && name?.kind === "word" && tokens[i + 2]?.text === "=") {
      aliases.set(name.text, tokens.slice(i + 3, typeEnd(tokens, i + 3)));
    }
  }

  const operations = new Map<string, ClassifyPointer>();
  const result = contract(version, operations);
  for (const op of typeMembers(tokens, start + 2)) {
    if (op.name === undefined) continue;
    const members = new Map(typeMembers(op.type, 0).map(({ name, type }) => [name, type]));
    const output = members.get("output");
    if (output) addOutputFields(result, output, aliases, new Set());
    const readType = members.get("readablePointer");
    const secretType = members.get("writeOnlyPointer");
    const readable = readType ? pointerUnion(parser, readType) : [];
    const writeOnly = secretType ? pointerUnion(parser, secretType) : [];

    for (const parts of readable) {
      const first = parts[0];
      if (parts.length === 1 && typeof first === "object") result.readable.add(fieldName(first.literal));
    }
    for (const parts of writeOnly) {
      if (typeof parts[0] !== "object") result.writeOnlyRoot = true;
      for (const part of parts) {
        if (typeof part === "object") result.writeOnly.add(fieldName(part.literal));
      }
    }
    operations.set(op.name, (pointer) => {
      const path = pointerParts(pointer);
      if (!path) return "unknown";
      if (writeOnly.some((pattern) => matchesPointer(pattern, path))) return "writeOnly";
      return readable.some((pattern) => matchesPointer(pattern, path)) ? "readable" : "unknown";
    });
  }
  return result;
}
