///|
/// `RowTemplateIR` v1 (contract §2): parsed once at `load` into plain data and
/// executed natively, so a scroll or a bucket reuse never calls script.
///
/// Validation is strict on purpose: every object is checked against the exact
/// key set of its kind, so a misspelt key or a field the compiler should never
/// have emitted fails the load instead of silently rendering a fallback.

///|
#derive(Eq, Debug)
pub(all) enum SlotKind {
  Text
  Badge
  BoolBadge
}

///|
#derive(Eq, Debug)
pub(all) struct RowSlot {
  slot_id : String
  kind : SlotKind
  field : String
  fallback : String
  /// `badge` only.
  prefix : String
  /// `bool_badge` only.
  true_label : String
  false_label : String
  style_id : Int32
}

///|
#derive(Eq, Debug)
pub(all) struct RowTemplate {
  id : String
  row_height_pt : Double
  style_id : Int32
  selected_style_id : Int32
  on_click_action : String?
  slots : Array[RowSlot]
}

///|
#derive(Eq, Debug)
pub(all) struct RowTemplateTable {
  contract_version : String
  templates : Array[RowTemplate]
}

///|
pub fn RowTemplateTable::find(
  self : RowTemplateTable,
  id : String,
) -> RowTemplate? {
  for t in self.templates {
    if t.id == id {
      return Some(t)
    }
  }
  None
}

///|
/// Why a template table was refused. `code` maps it onto the ABI.
#derive(Eq, Debug)
pub(all) suberror TemplateError {
  Malformed(String)
  VersionMismatch
  ContractMismatch(String)
  WriteOnlyField(String)
}

///|
pub fn TemplateError::code(self : TemplateError) -> Int32 {
  match self {
    VersionMismatch | ContractMismatch(_) => ERR_CONTRACT_MISMATCH
    WriteOnlyField(_) => ERR_SECRET_BOUNDARY
    Malformed(_) => ERR_INVALID_ARG
  }
}

///|
/// Upper bound on templates and slots, so a hostile table cannot make `load`
/// allocate without limit.
let max_templates : Int32 = 256

///|
let max_slots : Int32 = 32

///|
fn is_template_id(s : String) -> Bool {
  if s.is_empty() || s.length() > 64 {
    return false
  }
  for ch in s {
    let c = ch.to_int()
    let ok = (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F ||
      c == 0x2D
    if !ok {
      return false
    }
  }
  true
}

///|
/// A single static identifier: `[A-Za-z_][A-Za-z0-9_]*`. No dots, no paths,
/// no call syntax.
pub fn is_static_identifier(s : String) -> Bool {
  if s.is_empty() || s.length() > 128 {
    return false
  }
  let mut first = true
  for ch in s {
    let c = ch.to_int()
    let alpha = (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F
    let digit = c >= 0x30 && c <= 0x39
    if !(alpha || (digit && !first)) {
      return false
    }
    first = false
  }
  true
}

///|
/// A static action name: an identifier that may also contain `.`, `:` or `-`
/// as namespace separators.
pub fn is_action_name(s : String) -> Bool {
  if s.is_empty() || s.length() > 128 {
    return false
  }
  for ch in s {
    let c = ch.to_int()
    let ok = (c >= 0x30 && c <= 0x39) ||
      (c >= 0x41 && c <= 0x5A) ||
      (c >= 0x61 && c <= 0x7A) ||
      c == 0x5F ||
      c == 0x2D ||
      c == 0x2E ||
      c == 0x3A
    if !ok {
      return false
    }
  }
  true
}

///|
fn check_keys(
  obj : Map[String, Json],
  allowed : Array[String],
  required : Array[String],
  what : String,
) -> Unit raise TemplateError {
  for k, _ in obj {
    if !allowed.contains(k) {
      raise Malformed("unknown key `\{k}` in \{what}")
    }
  }
  for k in required {
    if !obj.contains(k) {
      raise Malformed("missing key `\{k}` in \{what}")
    }
  }
}

///|
fn json_string(v : Json?, what : String) -> String raise TemplateError {
  match v {
    Some(String(s)) => s
    _ => raise Malformed("\{what} must be a string")
  }
}

///|
fn json_opt_string(
  obj : Map[String, Json],
  key : String,
  what : String,
) -> String raise TemplateError {
  match obj.get(key) {
    None => ""
    Some(String(s)) => s
    Some(_) => raise Malformed("\{what}.\{key} must be a string")
  }
}

///|
/// A non-negative integral number that fits an `Int32`.
fn json_style_id(v : Json?, what : String) -> Int32 raise TemplateError {
  match v {
    Some(Number(d, ..)) if d.is_finite() &&
      d >= 0.0 &&
      d <= 2147483647.0 &&
      d.floor() == d => d.to_int()
    _ => raise Malformed("\{what} must be a non-negative integer")
  }
}

///|
fn parse_slot(
  v : Json,
  tid : String,
  write_only : Array[String],
) -> RowSlot raise TemplateError {
  guard v is Object(obj) else {
    raise Malformed("slot of template `\{tid}` must be an object")
  }
  let what = "slot of template `\{tid}`"
  let kind_name = json_string(obj.get("kind"), "\{what}.kind")
  let (kind, allowed) : (SlotKind, Array[String]) = match kind_name {
    "text" => (Text, ["slot_id", "kind", "field", "fallback", "style_id"])
    "badge" =>
      (Badge, ["slot_id", "kind", "field", "fallback", "style_id", "prefix"])
    "bool_badge" =>
      (
        BoolBadge,
        [
          "slot_id", "kind", "field", "fallback", "style_id", "true_label", "false_label",
        ],
      )
    _ =>
      raise Malformed(
        "\{what}.kind `\{kind_name}` is not text, badge or bool_badge",
      )
  }
  check_keys(obj, allowed, ["slot_id", "kind", "field"], what)
  let slot_id = json_string(obj.get("slot_id"), "\{what}.slot_id")
  guard is_static_identifier(slot_id) else {
    raise Malformed("\{what}.slot_id `\{slot_id}` is not an identifier")
  }
  let field = json_string(obj.get("field"), "\{what}.field")
  guard is_static_identifier(field) else {
    raise Malformed(
      "\{what}.field `\{field}` is not a single static identifier",
    )
  }
  if write_only.contains(field) {
    raise WriteOnlyField(field)
  }
  {
    slot_id,
    kind,
    field,
    fallback: json_opt_string(obj, "fallback", what),
    prefix: json_opt_string(obj, "prefix", what),
    true_label: json_opt_string(obj, "true_label", what),
    false_label: json_opt_string(obj, "false_label", what),
    style_id: match obj.get("style_id") {
      None => 0
      v => json_style_id(v, "\{what}.style_id")
    },
  }
}

///|
fn parse_template(
  v : Json,
  write_only : Array[String],
) -> RowTemplate raise TemplateError {
  guard v is Object(obj) else { raise Malformed("template must be an object") }
  check_keys(
    obj,
    [
      "id", "row_height_pt", "style_id", "selected_style_id", "on_click_action",
      "slots",
    ],
    ["id", "row_height_pt", "slots"],
    "template",
  )
  let id = json_string(obj.get("id"), "template.id")
  guard is_template_id(id) else {
    raise Malformed("template.id `\{id}` must match [a-zA-Z0-9_-]+")
  }
  let row_height_pt = match obj.get("row_height_pt") {
    Some(Number(d, ..)) if d.is_finite() && d > 0.0 && d <= 10000.0 => d
    _ =>
      raise Malformed("template `\{id}`.row_height_pt must be finite and > 0")
  }
  let on_click_action = match obj.get("on_click_action") {
    None | Some(Null) => None
    Some(String(s)) if is_action_name(s) => Some(s)
    Some(_) =>
      raise Malformed(
        "template `\{id}`.on_click_action must be a static action name",
      )
  }
  guard obj.get("slots") is Some(Array(raw_slots)) else {
    raise Malformed("template `\{id}`.slots must be an array")
  }
  if raw_slots.length() > max_slots {
    raise Malformed("template `\{id}` has more than \{max_slots} slots")
  }
  let slots : Array[RowSlot] = []
  for s in raw_slots {
    let slot = parse_slot(s, id, write_only)
    for prev in slots {
      if prev.slot_id == slot.slot_id {
        raise Malformed("template `\{id}` repeats slot_id `\{slot.slot_id}`")
      }
    }
    slots.push(slot)
  }
  {
    id,
    row_height_pt,
    style_id: match obj.get("style_id") {
      None => 0
      v => json_style_id(v, "template `\{id}`.style_id")
    },
    selected_style_id: match obj.get("selected_style_id") {
      None => 0
      v => json_style_id(v, "template `\{id}`.selected_style_id")
    },
    on_click_action,
    slots,
  }
}

///|
/// Parses and validates a `RowTemplateIR` v1 document.
///
/// `contract_version` must equal the document's own; `write_only_fields` are
/// the contract's `writeOnly` field names, none of which a slot may bind.
pub fn load_templates(
  json : String,
  contract_version~ : String,
  write_only_fields~ : Array[String] = [],
) -> RowTemplateTable raise TemplateError {
  load_manifest(json, contract_version, write_only_fields).0
}

///|
/// The whole compiler manifest: the row templates and the optional static
/// keymap tables `nb_rt_bind_keymap` indexes.
fn load_manifest(
  json : String,
  contract_version : String,
  write_only_fields : Array[String],
) -> (RowTemplateTable, Array[KeymapTable]) raise TemplateError {
  let root = @json.parse(json, reject_duplicate_keys=true) catch {
    _ => raise Malformed("not valid JSON")
  }
  guard root is Object(obj) else {
    raise Malformed("RowTemplateIR must be an object")
  }
  // The version is checked before the key set, so a future document is
  // reported as a version mismatch rather than as unknown keys.
  match obj.get("version") {
    Some(Number(d, ..)) if d == 1.0 => ()
    Some(Number(_, ..)) => raise VersionMismatch
    _ => raise Malformed("version must be the number 1")
  }
  check_keys(
    obj,
    ["version", "contract_version", "templates", "keymaps"],
    ["version", "contract_version", "templates"],
    "RowTemplateIR",
  )
  let cv = json_string(obj.get("contract_version"), "contract_version")
  if cv != contract_version {
    raise ContractMismatch(cv)
  }
  guard obj.get("templates") is Some(Array(raw)) else {
    raise Malformed("templates must be an array")
  }
  if raw.length() > max_templates {
    raise Malformed("more than \{max_templates} templates")
  }
  let templates : Array[RowTemplate] = []
  for t in raw {
    let tpl = parse_template(t, write_only_fields)
    for prev in templates {
      if prev.id == tpl.id {
        raise Malformed("duplicate template id `\{tpl.id}`")
      }
    }
    templates.push(tpl)
  }
  let keymaps = match obj.get("keymaps") {
    None => []
    Some(v) => parse_keymaps(v)
  }
  ({ contract_version: cv, templates, }, keymaps)
}

///|
/// Checks a `contractMetaJson` document (contract §1) against what this host
/// was built for: `abi_version` must be `1`, `contract_version` must match,
/// and when both sides carry a `contract_sha256` they must match too. An
/// optional `keymaps` lists the loaded keymap ids in table order.
pub fn validate_contract_meta(
  meta_json : String,
  contract_version~ : String,
  contract_sha256~ : String = "",
) -> Int32 {
  let root = @json.parse(meta_json, reject_duplicate_keys=true) catch {
    _ => return ERR_INVALID_ARG
  }
  guard root is Object(obj) else { return ERR_INVALID_ARG }
  for k, v in obj {
    match k {
      "abi_version" | "contract_version" | "contract_sha256" | "platform" => ()
      "keymaps" =>
        if !(v is Array(ids) &&
          ids.iter().all(id => id is String(s) && is_template_id(s))) {
          return ERR_INVALID_ARG
        }
      _ => return ERR_INVALID_ARG
    }
  }
  match obj.get("abi_version") {
    Some(Number(d, ..)) if d == ABI_VERSION.to_double() => ()
    _ => return ERR_CONTRACT_MISMATCH
  }
  guard obj.get("contract_version") is Some(String(cv)) else {
    return ERR_CONTRACT_MISMATCH
  }
  if cv != contract_version {
    return ERR_CONTRACT_MISMATCH
  }
  match obj.get("contract_sha256") {
    None => ()
    Some(String(sha)) =>
      if !sha.is_empty() &&
        !contract_sha256.is_empty() &&
        sha != contract_sha256 {
        return ERR_CONTRACT_MISMATCH
      }
    Some(_) => return ERR_INVALID_ARG
  }
  match obj.get("platform") {
    None => ()
    Some(String("macos" | "web" | "headless")) => ()
    Some(_) => return ERR_INVALID_ARG
  }
  OK
}
