import { Parser, stringValue } from "./parser.ts";

interface Fields {
  readable: Set<string>;
  writeOnly: Set<string>;
  writeOnlyRoot: boolean;
}

export interface Contract extends Fields {
  version: string;
}

function fields(): Fields {
  return { readable: new Set(), writeOnly: new Set(), writeOnlyRoot: false };
}

function object(value: unknown): Record<string, unknown> {
  return value !== null && typeof value === "object" && !Array.isArray(value)
    ? value as Record<string, unknown> : {};
}

function containsSecret(raw: unknown): boolean {
  const schema = object(raw);
  return schema["writeOnly"] === true ||
    Object.values(object(schema["properties"])).some(containsSecret) ||
    containsMemberSecret(schema["items"]) ||
    containsMemberSecret(schema["additionalProperties"]) ||
    (Array.isArray(schema["anyOf"]) && schema["anyOf"].some(containsSecret));
}

function containsMemberSecret(raw: unknown): boolean {
  return raw !== null && typeof raw === "object" && containsSecret(raw);
}

function addSchema(target: Fields, raw: unknown) {
  const schema = object(raw);
  if (schema["writeOnly"] === true) target.writeOnlyRoot = true;
  if (Array.isArray(schema["anyOf"])) {
    for (const variant of schema["anyOf"]) addSchema(target, variant);
  }
  for (const [name, child] of Object.entries(object(schema["properties"]))) {
    if (containsSecret(child)) target.writeOnly.add(name);
    else target.readable.add(name);
  }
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
  const result = { ...fields(), version: `${title}@${version}` };
  for (const rawOp of ops) {
    const op = object(rawOp);
    if (typeof op["name"] !== "string" || op["input_schema"] === null ||
      typeof op["input_schema"] !== "object" || Array.isArray(op["input_schema"])) {
      throw new Error("invalid WebBit Contract IR operation");
    }
    addSchema(result, op["input_schema"]);
    addSchema(result, op["output_schema"]);
  }
  return result;
}

export function fromGenerated(file: string, source: string, version: string): Contract {
  const parser = new Parser(file, source, false);
  const result = { ...fields(), version };
  const tokens = parser.tokens;
  const start = tokens.findIndex((t, i) =>
    t.text === "interface" && tokens[i + 1]?.text === "Operations" &&
    tokens[i + 2]?.text === "{");
  if (start < 0) parser.fail(0, 202, "expected generated Operations interface");
  let depth = 0;
  for (let i = start + 2; i < tokens.length; i++) {
    const token = tokens[i]!;
    if (token.text === "{") depth++;
    if (token.text === "}" && --depth === 0) break;
    const secret = token.text === "writeOnlyPointer";
    if (depth !== 2 || (!secret && token.text !== "readablePointer") ||
      tokens[i + 1]?.text !== ":") continue;
    const target = secret ? result.writeOnly : result.readable;
    let j = i + 2;
    let expectValue = true;
    while (tokens[j] && tokens[j]!.text !== ";") {
      const value = tokens[j++]!;
      if (!expectValue && value.text === "|") {
        expectValue = true;
        continue;
      }
      if (!expectValue || (value.kind !== "string" && value.kind !== "opaque" &&
        value.text !== "never")) parser.fail(value.start, 202, "invalid generated pointer union");
      expectValue = false;
      const pointer = value.kind === "string" ? stringValue(value) : value.text.slice(1, -1);
      if (secret && value.kind === "string" && pointer === "") result.writeOnlyRoot = true;
      const first = pointer.split("/")[1];
      if (first === undefined) continue;
      if (first.includes("${")) {
        if (secret) result.writeOnlyRoot = true;
        continue;
      }
      if (secret || (value.kind === "string" && pointer === "/" + first)) {
        target.add(first.replaceAll("~1", "/").replaceAll("~0", "~"));
      }
    }
    if (expectValue || !tokens[j]) parser.fail(token.start, 202, "invalid generated pointer union");
    i = j;
  }
  return result;
}
