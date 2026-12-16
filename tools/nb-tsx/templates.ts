import type { Contract } from "./contract.ts";
import { literal, stringValue } from "./parser.ts";
import type { Element, Parser, Prop, Token } from "./parser.ts";

interface SlotBase { slot_id: string; field: string; style_id: number }
type Slot = SlotBase & (
  { kind: "text"; fallback: string } |
  { kind: "badge"; prefix: string; fallback: string } |
  { kind: "bool_badge"; true_label: string; false_label: string }
);

export interface Template {
  id: string;
  row_height_pt: number;
  style_id: number;
  selected_style_id: number;
  on_click_action?: string;
  slots: Slot[];
}

const identifier = /^[a-zA-Z_$][a-zA-Z0-9_$]*$/;
const templateId = /^[a-zA-Z0-9_-]+$/;

interface Member { key: Token; value: Token[] }

function members(parser: Parser, tokens: Token[], offset: number): Map<string, Member> {
  const result = new Map<string, Member>();
  if (tokens[0]?.text !== "{" || tokens.at(-1)?.text !== "}") {
    parser.fail(offset, 202, "rowTemplate and slot descriptors must be object literals");
  }
  let i = 1;
  while (i < tokens.length - 1) {
    const key = tokens[i++]!;
    if ((key.kind !== "word" && key.kind !== "string") || tokens[i++]?.text !== ":") {
      parser.fail(key.start, 202, "expected a static descriptor property");
    }
    const name = key.kind === "string" ? stringValue(key) : key.text;
    if (result.has(name)) parser.fail(key.start, 202, `duplicate property ${name}`);
    const start = i;
    let depth = 0;
    while (i < tokens.length - 1) {
      const token = tokens[i]!;
      if (depth === 0 && token.text === ",") break;
      if (token.text === "{") depth++;
      if (token.text === "}") depth--;
      i++;
    }
    if (i === start) parser.fail(key.start, 202, "expected a descriptor value");
    result.set(name, { key, value: tokens.slice(start, i) });
    i++;
  }
  return result;
}

function style(value: unknown): value is number {
  return typeof value === "number" && Number.isInteger(value) && value >= 0 && value <= 0x7fffffff;
}

function descriptorSlot(parser: Parser, name: string, member: Member): Slot {
  const properties = members(parser, member.value, member.key.start);
  function get(key: string, fallback?: string | number): string | number {
    const property = properties.get(key);
    if (!property && fallback !== undefined) return fallback;
    const token = property?.value[0];
    if (token?.kind === "string" && property?.value.length === 1) return stringValue(token);
    if (token?.kind === "number" && property?.value.length === 1) return Number(token.text.replaceAll("_", ""));
    parser.fail(token?.start ?? member.key.start, 202, `expected a literal ${key}`);
  }
  function text(key: string, fallback?: string): string {
    const value = get(key, fallback);
    if (typeof value === "string") return value;
    return parser.fail(properties.get(key)?.value[0]?.start ?? member.key.start, 202, `expected string ${key}`);
  }
  const kind = text("kind");
  if (kind !== "text" && kind !== "badge" && kind !== "bool_badge") {
    parser.fail(properties.get("kind")!.value[0]!.start, 202, "unknown row slot kind");
  }
  const field = text("field").replace(/^\$row\./, "");
  const styleId = get("styleId", 0);
  if (!style(styleId)) parser.fail(properties.get("styleId")!.value[0]!.start, 202, "invalid slot style ID");
  const allowed = ["kind", "field", "styleId",
    ...(kind === "bool_badge" ? ["trueLabel", "falseLabel"] : ["fallback"]),
    ...(kind === "badge" ? ["prefix"] : [])];
  for (const [prop, value] of properties) {
    if (!allowed.includes(prop)) parser.fail(value.key.start, 202, `unknown ${kind} slot property ${prop}`);
  }
  const base = { slot_id: name, field, style_id: styleId };
  if (kind === "bool_badge") {
    return { ...base, kind, true_label: text("trueLabel", ""), false_label: text("falseLabel", "") };
  }
  const fallback = text("fallback", "");
  if (kind === "badge") return { ...base, kind, prefix: text("prefix", ""), fallback };
  return { ...base, kind, fallback };
}

export function extractTemplate(parser: Parser, node: Element, contract: Contract): Template {
  const props = new Map(node.props.map((prop) => [prop.name, prop]));
  const get = (name: string) => {
    const prop = props.get(name);
    return prop ? literal(prop.value) : undefined;
  };
  function getStyle(name: string, fallback: number) {
    const prop = props.get(name);
    const value = prop ? get(name) : fallback;
    if (style(value)) return value;
    return parser.fail(prop!.start, 202, `expected static Int32 ${name}`);
  }
  const id = get(props.has("templateId") ? "templateId" : "id");
  const rowHeight = get("rowHeight");
  const viewport = props.get("viewportHeight");
  const height = get("viewportHeight");
  const row = props.get("rowTemplate");
  const value = row?.value;
  if (typeof id !== "string" || !templateId.test(id)) {
    parser.fail((props.get("templateId") ?? props.get("id"))?.start ?? node.start, 202, "invalid row template ID");
  }
  if (typeof rowHeight !== "number" || !Number.isFinite(rowHeight) || rowHeight <= 0) {
    parser.fail(props.get("rowHeight")?.start ?? node.start, 202, "rowHeight must be a positive finite literal");
  }
  if (viewport && (typeof height !== "number" || !Number.isFinite(height) || height <= 0)) {
    parser.fail(viewport.start, 202, "viewportHeight must be a positive finite literal");
  }
  if (!value || !("tokens" in value)) parser.fail(row?.start ?? node.start, 202, "expected literal rowTemplate");
  const slots: Slot[] = [];
  let click: string | undefined;
  for (const [name, entry] of members(parser, value.tokens, value.start)) {
    const token = entry.value[0]!;
    if (name === "onClickAction") {
      if (entry.value.length !== 1 || token.kind !== "string" || !templateId.test(stringValue(token))) {
        parser.fail(token.start, 202, "onClickAction must be a static action name");
      }
      click = stringValue(token);
      continue;
    }
    if (!templateId.test(name)) parser.fail(entry.key.start, 202, "invalid slot ID");
    let slot: Slot;
    if (token.kind === "string" && entry.value.length === 1) {
      const path = stringValue(token);
      if (!path.startsWith("$row.")) parser.fail(token.start, 202, "expected a static $row.field path");
      slot = { slot_id: name, kind: "text", field: path.slice(5), fallback: "", style_id: 0 };
    } else {
      slot = descriptorSlot(parser, name, entry);
    }
    const fieldOffset = token.text === "{"
      ? members(parser, entry.value, token.start).get("field")!.value[0]!.start : token.start;
    if (!identifier.test(slot.field)) parser.fail(fieldOffset, 202, "expected a single static row field");
    if (contract.writeOnlyRoot || contract.writeOnly.has(slot.field)) {
      parser.fail(fieldOffset, 202, `rowTemplate cannot read writeOnly field ${slot.field}`);
    }
    if (!contract.readable.has(slot.field)) parser.fail(fieldOffset, 202, `unknown row field ${slot.field}`);
    slots.push(slot);
  }
  if (slots.length === 0) parser.fail(value.start, 202, "rowTemplate requires at least one slot");
  const styleId = getStyle("styleId", 0);
  return {
    id, row_height_pt: rowHeight, style_id: styleId,
    selected_style_id: getStyle("selectedStyleId", styleId),
    ...(click === undefined ? {} : { on_click_action: click }), slots,
  };
}

export function expressionTokens(prop: Prop): Token[] {
  return prop.value && "tokens" in prop.value ? prop.value.tokens : [];
}
