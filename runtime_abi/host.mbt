///|
/// `RuntimeHost`: one application instance driven through the 7 lifecycle
/// primitives, and the `nb_rt_*` surface script calls back into.
///
/// Script never holds a MoonBit object: everything it sees is a generational
/// `Int32` from one `HandleTable`, so a late call with a disposed handle is
/// answered `ERR_STALE_HANDLE` and never reaches freed state.
///
/// Three guards are enforced on every entry:
/// - *write gate*: a scene write while a frame is in flight is refused with
///   `ERR_WRITE_GATE_CLOSED` before anything is touched;
/// - *re-entry*: a lifecycle primitive called from inside another (say
///   `flush` from inside `dispatch`), or any call from inside the frame, is
///   refused with `ERR_REENTRANCY`;
/// - *secret boundary*: a `writeOnly` pointer binds only as a secret field,
///   and a secret field only to a `writeOnly` pointer (`ERR_SECRET_BOUNDARY`).

///|
/// Where an instance is in its lifecycle.
#derive(Eq, Debug)
pub(all) enum HostState {
  Created
  Loaded
  Mounted
  Closed
}

///|
/// What `RuntimeHost::flush` did.
#derive(Eq, Debug)
pub(all) enum FlushOutcome {
  /// The frame outcome, and the host's answer when a packet was submitted.
  Frame(@signal.FrameOutcome, @engine.SubmitResult?)
  /// Nothing ran; the ABI error code says why.
  Refused(Int32)
}

///|
priv enum RowSource {
  Rows(Array[RowRecord])
  Synthetic(Int32)
}

///|
priv struct RowRecord {
  key : String
  values : Map[String, String]
}

///|
priv struct ScopeRec {
  scope : @signal.Scope
  /// Parent scope handle, `0` for the application root.
  parent : Int32
  owned : Array[Int32]
}

///|
priv enum FieldValue {
  PlainField(@signal.TextBuffer)
  SecretField(@signal.SecretBuffer)
  CheckField(@signal.Signal[Bool])
}

///|
priv struct FieldRec {
  form : Int32
  pointer : String
  value : FieldValue
  /// The backend value as of the last read or write.
  mut synced : String
  /// What the widget showed at that moment. A widget that shows something
  /// else holds an edit not yet forwarded, and is not reloaded over.
  mut shown : String
}

///|
/// The `style_id` of a node no registered style was applied to: field nodes
/// keep the driver's look and the mount root its own layout until script sets
/// a style. `register_style` rejects negative ids, so this never matches one.
let no_style : Int32 = -1

///|
priv struct NodeRec {
  node : @signal.NodeHandle
  is_text : Bool
  mut text : String
  style_id : @signal.Signal[Int32]
  mut visible : Bool
  field : FieldRec?
  /// The latest click action registered on the node, or `0`.
  mut action_h : Int32
}

///|
priv struct ListRec {
  list : @signal.VirtualListHandle
  template_id : String
  source : @signal.Signal[RowSource]
  selected : @signal.Signal[String]
  fields : Array[String]
}

///|
priv struct ActionRec {
  action_id : Int32
}

///|
priv struct FormRec {
  port_id : Int32
  op_name : String
  secrets : Array[@signal.SecretBuffer]
  /// Port intent id to intent handle.
  intents : Map[Int32, Int32]
  mut plain_status : ((Bool, Bool, Bool, Bool), String)?
}

///|
priv struct IntentRec {
  port_intent : Int32
}

///|
priv enum HostObj {
  ScopeObj(ScopeRec)
  NodeObj(NodeRec)
  ListObj(ListRec)
  ActionObj(ActionRec)
  FormObj(FormRec)
  IntentObj(IntentRec)
}

///|
/// What a driver action id resolves to.
priv enum ActionTarget {
  /// A script action: its name, and the handle whose liveness gates it.
  Script(String, Int32)
  /// A checkbox the host toggles itself, by node handle.
  Toggle(Int32)
  /// A keymap chord: its action name, the keymap handle and its node.
  Chord(String, Int32, Int32)
}

///|
pub struct RuntimeHost {
  priv driver : @signal.SceneDriver
  priv config : HostConfig
  priv forms : &FormPort
  priv table : HandleTable[HostObj]
  priv styles : @signal.StyleRegistry[StyleSpec]
  priv targets : Map[Int32, ActionTarget]
  priv field_by_key : Map[UInt64, Int32]
  priv open_forms : Array[Int32]
  priv mut bundle : &BundlePort?
  priv mut templates : RowTemplateTable?
  priv mut keymaps : Array[KeymapTable]
  priv bindings : Map[Int32, NodeBinding]
  /// The last keymap token handed out; see `RuntimeHost::publish_node`.
  priv mut keymap_tokens : Int32
  priv mut state : HostState
  priv mut root_scope_h : Int32
  priv mut root_node_h : Int32
  priv mut generation : Int32
  priv mut next_action_id : Int32
  priv mut next_field_key : Int32
  priv mut in_call : Bool
  priv mut in_frame : Bool
  priv mut mounting : Bool
  priv mut bundle_calls : Int32
  priv mut stale_drops : Int32
  priv mut bundle_errors : Int32
  priv mut last_bundle_error : Int32
  priv mut platform_out : Array[@signal.HostAction]
}

///|
pub fn RuntimeHost::new(
  driver : @signal.SceneDriver,
  config : HostConfig,
  forms~ : &FormPort = NoForms::new(),
) -> RuntimeHost {
  let styles = @signal.StyleRegistry::new(driver.root_scope())
  styles.set(0, StyleSpec::default())
  {
    driver,
    config,
    forms,
    table: HandleTable::new(),
    styles,
    targets: Map([]),
    field_by_key: Map([]),
    open_forms: [],
    bundle: None,
    templates: None,
    keymaps: [],
    bindings: Map([]),
    keymap_tokens: 0,
    state: Created,
    root_scope_h: 0,
    root_node_h: 0,
    generation: 0,
    next_action_id: 1,
    next_field_key: 0,
    in_call: false,
    in_frame: false,
    mounting: false,
    bundle_calls: 0,
    stale_drops: 0,
    bundle_errors: 0,
    last_bundle_error: OK,
    platform_out: [],
  }
}

///|
pub fn RuntimeHost::driver(self : RuntimeHost) -> @signal.SceneDriver {
  self.driver
}

///|
pub fn RuntimeHost::state(self : RuntimeHost) -> HostState {
  self.state
}

///|
/// The generation script receives with every `dispatch`. It moves on every
/// mount and every root dispose.
pub fn RuntimeHost::generation(self : RuntimeHost) -> Int32 {
  self.generation
}

///|
/// Live entries in the handle table. `0` after `close`.
pub fn RuntimeHost::live_handles(self : RuntimeHost) -> Int32 {
  self.table.live
}

///|
/// Calls into the bundle so far, across all 7 primitives.
pub fn RuntimeHost::bundle_calls(self : RuntimeHost) -> Int32 {
  self.bundle_calls
}

///|
/// Accepted-snapshot actions dropped because their owner was disposed.
pub fn RuntimeHost::stale_drops(self : RuntimeHost) -> Int32 {
  self.stale_drops
}

///|
/// Calls into the bundle that returned an error, and the last such code
/// (`0` when none has).
pub fn RuntimeHost::bundle_errors(self : RuntimeHost) -> (Int32, Int32) {
  (self.bundle_errors, self.last_bundle_error)
}

///|
/// Whether the platform owes this host a step: the driver has work (see
/// `SceneDriver::needs_frame`), platform actions are waiting, or a loaded
/// bundle still has to be mounted.
pub fn RuntimeHost::needs_frame(self : RuntimeHost) -> Bool {
  match self.state {
    Closed | Created => false
    Loaded => true
    Mounted => self.driver.needs_frame() || !self.platform_out.is_empty()
  }
}

///|
pub fn RuntimeHost::root_scope(self : RuntimeHost) -> Int32 {
  self.root_scope_h
}

///|
pub fn RuntimeHost::root_node(self : RuntimeHost) -> Int32 {
  self.root_node_h
}

///|
/// The loaded template table, once `load` succeeded.
pub fn RuntimeHost::templates(self : RuntimeHost) -> RowTemplateTable? {
  self.templates
}

///|
/// Registers or replaces a style. Id `0` is the default style.
pub fn RuntimeHost::register_style(
  self : RuntimeHost,
  id : Int32,
  spec : StyleSpec,
) -> Bool {
  guard id >= 0 && self.write_guard() == OK else { return false }
  self.styles.set(id, spec)
  true
}

///|
/// Replaces a group of style IDs together, before any style binding runs.
/// Existing nodes, fields and virtual rows keep their identity and state.
pub fn RuntimeHost::register_styles(
  self : RuntimeHost,
  styles : Array[(Int32, StyleSpec)],
) -> Bool {
  guard self.write_guard() == OK && styles.iter().all(entry => entry.0 >= 0) else {
    return false
  }
  for (id, spec) in styles {
    self.styles.set(id, spec)
  }
  true
}

///|
/// Host actions that are the platform's business: clipboard writes and IME
/// discards. Keymap hits go to script.
pub fn RuntimeHost::take_platform_actions(
  self : RuntimeHost,
) -> Array[@signal.HostAction] {
  let out = self.platform_out
  self.platform_out = []
  out
}

///|
/// The `contractMetaJson` this host hands the bundle at `load`.
pub fn RuntimeHost::contract_meta_json(self : RuntimeHost) -> String {
  let m : Map[String, Json] = Map([])
  m["abi_version"] = Json::number(ABI_VERSION.to_double())
  m["contract_version"] = Json::string(self.config.contract_version)
  m["contract_sha256"] = Json::string(self.config.contract_sha256)
  m["platform"] = Json::string(self.config.platform)
  // The bundle binds keymaps by index into its own manifest; it checks the
  // ids against the table this host loaded.
  if !self.keymaps.is_empty() {
    m["keymaps"] = Json::array(self.keymaps.map(k => Json::string(k.id)))
  }
  Json::object(m).stringify()
}

// ---------------------------------------------------------------------------
// Guards and lookups

///|
fn normalize_rc(rc : Int32) -> Int32 {
  if rc <= 0 {
    rc
  } else {
    ERR_INVALID_ARG
  }
}

///|
/// The common guard of every scene write.
fn RuntimeHost::write_guard(self : RuntimeHost) -> Int32 {
  if self.state is Closed {
    ERR_STALE_HANDLE
  } else if self.in_frame {
    ERR_REENTRANCY
  } else if self.driver.graph().is_write_gate_closed() {
    ERR_WRITE_GATE_CLOSED
  } else {
    OK
  }
}

///|
/// The guard of every lifecycle primitive: none may start inside another, or
/// inside the frame.
fn RuntimeHost::lifecycle_guard(self : RuntimeHost) -> Int32 {
  if self.in_call || self.in_frame {
    ERR_REENTRANCY
  } else {
    OK
  }
}

///|
fn RuntimeHost::scope_rec(self : RuntimeHost, h : Int32) -> ScopeRec? {
  match self.table.get(h) {
    Some(ScopeObj(r)) if !r.scope.is_disposed() => Some(r)
    _ => None
  }
}

///|
fn RuntimeHost::node_rec(self : RuntimeHost, h : Int32) -> NodeRec? {
  match self.table.get(h) {
    Some(NodeObj(r)) if r.node.is_alive() => Some(r)
    _ => None
  }
}

///|
fn RuntimeHost::list_rec(self : RuntimeHost, h : Int32) -> ListRec? {
  match self.table.get(h) {
    Some(ListObj(r)) if r.list.node().is_alive() => Some(r)
    _ => None
  }
}

///|
fn RuntimeHost::form_rec(self : RuntimeHost, h : Int32) -> FormRec? {
  match self.table.get(h) {
    Some(FormObj(r)) => Some(r)
    _ => None
  }
}

///|
/// Whether scope `inner` is `outer` or lies under it.
fn RuntimeHost::scope_within(
  self : RuntimeHost,
  inner : Int32,
  outer : Int32,
) -> Bool {
  let mut cur = inner
  let mut hops = 0
  while cur > 0 && hops < 4096 {
    if cur == outer {
      return true
    }
    match self.scope_rec(cur) {
      Some(r) => cur = r.parent
      None => return false
    }
    hops = hops + 1
  }
  false
}

///|
/// A node may be placed under `parent` from `scope` only when the parent's
/// owner encloses `scope`: then the parent cannot be torn down while the
/// child's scope still holds it.
fn RuntimeHost::check_parent(
  self : RuntimeHost,
  scope : Int32,
  parent : Int32,
) -> Result[(ScopeRec, NodeRec), Int32] {
  guard self.scope_rec(scope) is Some(sr) else { return Err(ERR_STALE_HANDLE) }
  guard self.node_rec(parent) is Some(pr) else { return Err(ERR_STALE_HANDLE) }
  if !self.scope_within(scope, self.table.owner(parent)) {
    return Err(ERR_STALE_HANDLE)
  }
  if pr.node.is_virtual_list() {
    return Err(ERR_INVALID_ARG)
  }
  Ok((sr, pr))
}

///|
fn RuntimeHost::style(self : RuntimeHost, id : Int32) -> StyleSpec? {
  self.styles.peek(id)
}

///|
fn RuntimeHost::style_or_default(self : RuntimeHost, id : Int32) -> StyleSpec {
  self.styles.get(id).unwrap_or_else(StyleSpec::default)
}

///|
fn RuntimeHost::adopt(
  self : RuntimeHost,
  owner : ScopeRec,
  owner_h : Int32,
  obj : HostObj,
) -> Int32 {
  let h = self.table.alloc(obj, owner_h)
  if h > 0 {
    owner.owned.push(h)
    if obj is NodeObj(rec) && rec.style_id.peek() != no_style {
      self.bind_node_style(rec)
    }
  }
  h
}

///|
fn RuntimeHost::alloc_action_id(self : RuntimeHost) -> Int32 {
  let id = self.next_action_id
  self.next_action_id = self.next_action_id + 1
  id
}

///|
fn pack_key(lo : Int32, hi : Int32) -> UInt64 {
  (hi.reinterpret_as_uint().to_uint64() << 32) |
  lo.reinterpret_as_uint().to_uint64()
}

///|
/// Layout of a hidden node: no box, no margin, and a clip, so neither it nor
/// anything under it can be painted or hit.
fn hidden_layout(base : @engine.LayoutStyle) -> @engine.LayoutStyle {
  {
    ..base
    .with_w(Pt(0.0))
    .with_h(Pt(0.0))
    .with_min_w(Pt(0.0))
    .with_min_h(Pt(0.0))
    .with_max_w(Pt(0.0))
    .with_max_h(Pt(0.0)),
    overflow: Clip,
    flex_grow: 0.0,
    flex_shrink: 0.0,
    gap: 0.0,
    border_width: 0.0,
    pad_t: 0.0,
    pad_r: 0.0,
    pad_b: 0.0,
    pad_l: 0.0,
    margin_t: 0.0,
    margin_r: 0.0,
    margin_b: 0.0,
    margin_l: 0.0,
  }
}

///|
fn apply_style(rec : NodeRec, spec : StyleSpec) -> Unit {
  let layout = if rec.visible {
    spec.layout
  } else {
    hidden_layout(spec.layout)
  }
  rec.node.write_layout(layout) |> ignore
  let scene = rec.node.scene()
  scene.set_paint(rec.node.id(), spec.paint) |> ignore
  if rec.is_text {
    scene.set_text_style(rec.node.id(), spec.text) |> ignore
  }
}

///|
fn RuntimeHost::bind_node_style(self : RuntimeHost, rec : NodeRec) -> Unit {
  rec.node
  .scope()
  .effect(() => apply_style(rec, self.style_or_default(rec.style_id.get())))
}

// ---------------------------------------------------------------------------
// Scene & signal functions (contract §3)

///|
pub fn RuntimeHost::nb_rt_scope_child(
  self : RuntimeHost,
  parent : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.scope_rec(parent) is Some(pr) else { return ERR_STALE_HANDLE }
  let rec : ScopeRec = { scope: pr.scope.child(), parent, owned: [], }
  let h = self.adopt(pr, parent, ScopeObj(rec))
  if h <= 0 {
    rec.scope.dispose()
  }
  h
}

///|
/// Disposes a script-owned scope. The root scope belongs to the host and is
/// released only through `dispose` or `close`.
pub fn RuntimeHost::nb_rt_scope_dispose(
  self : RuntimeHost,
  scope : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.scope_rec(scope) is Some(_) else { return ERR_STALE_HANDLE }
  if scope == self.root_scope_h {
    return ERR_INVALID_ARG
  }
  self.dispose_scope(scope)
  OK
}

///|
pub fn RuntimeHost::nb_rt_create_box(
  self : RuntimeHost,
  scope : Int32,
  parent_node : Int32,
  key_lo : Int32,
  key_hi : Int32,
  style_id : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  let (sr, pr) = match self.check_parent(scope, parent_node) {
    Ok(p) => p
    Err(e) => return e
  }
  let key = pack_key(key_lo, key_hi)
  guard key != 0UL else { return ERR_INVALID_ARG }
  guard self.style(style_id) is Some(spec) else { return ERR_INVALID_ARG }
  let node = @signal.NodeHandle::box(
    sr.scope,
    pr.node.scene(),
    key,
    layout=spec.layout,
    paint?=spec.paint,
  )
  pr.node.append(node) |> ignore
  self.adopt(
    sr,
    scope,
    NodeObj({
      node,
      is_text: false,
      text: "",
      style_id: node.scope().signal(style_id),
      visible: true,
      field: None,
      action_h: 0,
    }),
  )
}

///|
/// Longest text a single `nb_rt_create_text` / `nb_rt_set_text` may carry.
let max_text_len : Int32 = 1 << 20

///|
pub fn RuntimeHost::nb_rt_create_text(
  self : RuntimeHost,
  scope : Int32,
  parent_node : Int32,
  key_lo : Int32,
  key_hi : Int32,
  text : String,
  style_id : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  let (sr, pr) = match self.check_parent(scope, parent_node) {
    Ok(p) => p
    Err(e) => return e
  }
  let key = pack_key(key_lo, key_hi)
  guard key != 0UL && text.length() <= max_text_len else {
    return ERR_INVALID_ARG
  }
  guard self.style(style_id) is Some(spec) else { return ERR_INVALID_ARG }
  let node = @signal.NodeHandle::text(
    sr.scope,
    pr.node.scene(),
    key,
    text,
    style=spec.text,
    layout=spec.layout,
    paint?=spec.paint,
  )
  pr.node.append(node) |> ignore
  self.adopt(
    sr,
    scope,
    NodeObj({
      node,
      is_text: true,
      text,
      style_id: node.scope().signal(style_id),
      visible: true,
      field: None,
      action_h: 0,
    }),
  )
}

///|
/// Sets a text leaf's content. An equal write is a no-op, so it costs no
/// frame. Managed fields refuse: their text belongs to their buffer.
pub fn RuntimeHost::nb_rt_set_text(
  self : RuntimeHost,
  node_h : Int32,
  text : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard rec.is_text && rec.field is None && text.length() <= max_text_len else {
    return ERR_INVALID_ARG
  }
  if rec.text != text {
    rec.node.scene().set_text(rec.node.id(), text) |> ignore
    rec.text = text
  }
  OK
}

///|
pub fn RuntimeHost::nb_rt_set_style(
  self : RuntimeHost,
  node_h : Int32,
  style_id : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard self.style(style_id) is Some(spec) else { return ERR_INVALID_ARG }
  let previous = rec.style_id.peek()
  if rec.style_id.set_if_changed(style_id) {
    if previous == no_style {
      self.bind_node_style(rec)
    } else {
      apply_style(rec, spec)
    }
  }
  OK
}

///|
/// Shows or hides a node. A hidden node keeps its identity and bindings but
/// collapses to a clipped empty box, so it neither paints nor hit-tests.
pub fn RuntimeHost::nb_rt_set_visible(
  self : RuntimeHost,
  node_h : Int32,
  visible : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard visible == 0 || visible == 1 else { return ERR_INVALID_ARG }
  guard node_h != self.root_node_h else { return ERR_INVALID_ARG }
  let v = visible == 1
  if rec.visible != v {
    rec.visible = v
    apply_style(
      rec,
      self.style(rec.style_id.peek()).unwrap_or(StyleSpec::default()),
    )
    // Collapsing the box hides it from paint and hit testing; the driver also
    // takes the subtree out of input, so a field in it that holds focus can
    // neither be typed into blind nor keep a composition.
    self.driver.set_hidden(rec.node, !v) |> ignore
    // Keymaps and focus scopes in a hidden subtree leave the scene with it.
    self.publish_all()
  }
  OK
}

///|
/// Registers `action_name` on a node. A click, Space or AX press on it — as
/// the last accepted frame showed it — dispatches `(action_name, "", gen)`.
pub fn RuntimeHost::nb_rt_register_action(
  self : RuntimeHost,
  scope : Int32,
  node_h : Int32,
  action_name : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.scope_rec(scope) is Some(sr) else { return ERR_STALE_HANDLE }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard is_action_name(action_name) else { return ERR_INVALID_ARG }
  // The registration must not outlive its node: `scope` has to be the node's
  // owner or lie under it, so disposing the owner takes the registration too.
  guard self.scope_within(scope, self.table.owner(node_h)) else {
    return ERR_STALE_HANDLE
  }
  guard rec.field is None else { return ERR_INVALID_ARG }
  guard !(self.bindings.get(node_h) is Some({ keymap: Some(k), .. }) &&
    self.table.is_live(k.h)) else {
    return ERR_INVALID_ARG
  }
  let action_id = self.alloc_action_id()
  let h = self.adopt(sr, scope, ActionObj({ action_id, }))
  if h <= 0 {
    return h
  }
  if !self.driver.register_action(rec.node, action_id) {
    self.release_handle(h)
    return ERR_INVALID_ARG
  }
  // An action node is a control: a click, Tab or AX focus lands on it, and
  // Space then activates it.
  make_focusable(rec.node)
  self.targets[action_id] = Script(action_name, h)
  rec.action_h = h
  h
}

///|
/// Enables a registered action or leaves it visible and disabled. The
/// Scene's disabled flag gates pointer, keyboard and accessibility input.
pub fn RuntimeHost::set_action_enabled(
  self : RuntimeHost,
  node_h : Int32,
  enabled : Bool,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.node_rec(node_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard rec.action_h > 0 else { return ERR_INVALID_ARG }
  let scene = rec.node.scene()
  let flags = scene.control_flags_of(rec.node.id())
  let flags = if enabled {
    flags & (0xFFFFFFFFU ^ @engine.ctrl_disabled)
  } else {
    flags | @engine.ctrl_disabled
  }
  scene.set_control_flags(rec.node.id(), flags) |> ignore
  OK
}

///|
fn make_focusable(node : @signal.NodeHandle) -> Unit {
  let scene = node.scene()
  scene.set_control_flags(
    node.id(),
    scene.control_flags_of(node.id()) | @engine.ctrl_focusable,
  )
  |> ignore
}

///|
/// Longest row key and selected key accepted.
let max_row_key_len : Int32 = 1024

///|
/// Upper bound on a synthetic or JSON row count.
let max_rows : Int32 = 10_000_000

///|
fn row_count(src : RowSource) -> Int32 {
  match src {
    Rows(a) => a.length()
    Synthetic(n) => n
  }
}

///|
fn row_key(src : RowSource, idx : Int32) -> String {
  match src {
    Rows(a) => if idx >= 0 && idx < a.length() { a[idx].key } else { "" }
    Synthetic(n) => if idx >= 0 && idx < n { "syn-\{idx}" } else { "" }
  }
}

///|
/// Deterministic synthetic data, generated per mounted row on demand so a
/// 100,000-row list allocates nothing per row it does not show.
fn synthetic_value(field : String, kind : SlotKind, idx : Int32) -> String {
  match kind {
    Text => "\{field} \{idx}"
    Badge => (idx % 4).to_string()
    BoolBadge => if idx % 3 == 0 { "true" } else { "false" }
  }
}

///|
fn slot_text(src : RowSource, idx : Int32, slot : RowSlot) -> String {
  let v : String? = match src {
    Rows(a) =>
      if idx >= 0 && idx < a.length() {
        a[idx].values.get(slot.field)
      } else {
        None
      }
    Synthetic(n) =>
      if idx >= 0 && idx < n {
        Some(synthetic_value(slot.field, slot.kind, idx))
      } else {
        None
      }
  }
  match slot.kind {
    Text => v.unwrap_or(slot.fallback)
    Badge =>
      match v {
        Some(s) if !s.is_empty() => slot.prefix + s
        _ => slot.fallback
      }
    BoolBadge =>
      match v {
        Some("true") => slot.true_label
        Some(_) => slot.false_label
        None => slot.fallback
      }
  }
}

///|
fn for_mounted_row(
  list : @signal.VirtualListHandle,
  visit : (Int32, @engine.StableId) -> Unit,
) -> Unit {
  let (first, end) = list.window()
  for idx in first..<end {
    if list.row_id(idx) is Some(row) {
      visit(idx, row)
    }
  }
}

///|
fn row_style_id(
  tpl : RowTemplate,
  src : RowSource,
  idx : Int32,
  key : String,
) -> Int32 {
  if tpl.style_id != tpl.selected_style_id &&
    !key.is_empty() &&
    key == row_key(src, idx) {
    tpl.selected_style_id
  } else {
    tpl.style_id
  }
}

///|
fn RuntimeHost::bind_mounted_rows(
  self : RuntimeHost,
  list : @signal.VirtualListHandle,
  tpl : RowTemplate,
  source : @signal.Signal[RowSource],
  selected : @signal.Signal[String],
) -> Unit {
  // New rows read the current values when they mount. Only revisit the
  // committed window when its data, selection or styles change.
  let sc = list.owner()
  let scene = list.node().scene()
  fn slots(row : @engine.StableId) -> Array[@engine.StableId] {
    guard scene.children_ids(row) is [inner] else { return [] }
    scene.children_ids(inner)
  }
  sc.effect(() => {
    let src = source.get()
    for_mounted_row(list, (idx, row) => {
      let ids = slots(row)
      guard ids.length() == tpl.slots.length() else { return }
      for i, slot in tpl.slots {
        scene.set_text(ids[i], slot_text(src, idx, slot)) |> ignore
      }
    })
  })
  sc.effect(() => {
    let normal = self.style_or_default(tpl.style_id).paint
    let key = if tpl.style_id == tpl.selected_style_id {
      ""
    } else {
      selected.get()
    }
    let highlight = if key.is_empty() {
      normal
    } else {
      self.style_or_default(tpl.selected_style_id).paint
    }
    let src = if key.is_empty() { source.peek() } else { source.get() }
    for_mounted_row(list, (idx, row) => {
      let paint = if row_style_id(tpl, src, idx, key) == tpl.style_id {
        normal
      } else {
        highlight
      }
      scene.set_paint(row, paint) |> ignore
    })
  })
  for i, slot in tpl.slots {
    sc.effect(() => {
      let spec = self.style_or_default(slot.style_id)
      for_mounted_row(list, (_, row) => {
        guard slots(row).get(i) is Some(id) else { return }
        scene.set_layout(id, spec.layout) |> ignore
        scene.set_paint(id, spec.paint) |> ignore
        scene.set_text_style(id, spec.text) |> ignore
      })
    })
  }
}

///|
/// Builds one row of a template list. Runs inside the list's window commit —
/// in MoonBit, with no call into script — whenever a row enters the window.
fn RuntimeHost::render_row(
  self : RuntimeHost,
  rsc : @signal.Scope,
  row : @signal.NodeHandle,
  idx : Int32,
  tpl : RowTemplate,
  source : @signal.Signal[RowSource],
  selected : @signal.Signal[String],
  action_id : Int32,
) -> Unit {
  let scene = row.scene()
  let src = source.peek()
  let style_id = row_style_id(tpl, src, idx, selected.peek())
  if self.style(style_id) is Some({ paint: Some(paint), .. }) {
    scene.set_paint(row.id(), Some(paint)) |> ignore
  }
  let row_key_base = row.key()
  let inner = @signal.NodeHandle::box(
    rsc,
    scene,
    @signal.virtual_list_row_key(row_key_base, 0),
    layout={
      ..@engine.LayoutStyle::default(),
      direction: Row,
      align_items: Center,
      flex_grow: 1.0,
      gap: 8.0,
    },
  )
  row.append(inner) |> ignore
  for i, slot in tpl.slots {
    let spec = self.style(slot.style_id).unwrap_or_else(StyleSpec::default)
    let t = @signal.NodeHandle::text(
      rsc,
      scene,
      @signal.virtual_list_row_key(row_key_base, i + 1),
      slot_text(src, idx, slot),
      style=spec.text,
      layout=spec.layout,
      paint?=spec.paint,
    )
    inner.append(t) |> ignore
  }
  if action_id > 0 {
    self.driver.register_action(row, action_id, payload=() => {
      row_key(source.get(), idx)
    })
    |> ignore
  }
}

///|
/// Mounts a template-driven `VirtualList`. Rows are rendered natively from
/// the loaded `RowTemplateIR`; scrolling and bucket reuse never call script.
pub fn RuntimeHost::nb_rt_mount_vlist(
  self : RuntimeHost,
  scope : Int32,
  parent_node : Int32,
  key_lo : Int32,
  key_hi : Int32,
  template_id : String,
  viewport_h : Double,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  let (sr, pr) = match self.check_parent(scope, parent_node) {
    Ok(p) => p
    Err(e) => return e
  }
  let key = pack_key(key_lo, key_hi)
  guard key != 0UL else { return ERR_INVALID_ARG }
  guard viewport_h.is_finite() && viewport_h > 0.0 && viewport_h <= 100000.0 else {
    return ERR_INVALID_ARG
  }
  guard self.templates is Some(table) else { return ERR_CONTRACT_MISMATCH }
  guard table.find(template_id) is Some(tpl) else { return ERR_INVALID_ARG }
  let sc = sr.scope
  let source : @signal.Signal[RowSource] = sc.signal(Synthetic(0))
  let selected : @signal.Signal[String] = sc.signal("")
  let action_id = if tpl.on_click_action is Some(_) {
    self.alloc_action_id()
  } else {
    -1
  }
  let list = @signal.mount_virtual_list(
    sc,
    pr.node,
    key,
    row_h=tpl.row_height_pt,
    viewport_h~,
    () => row_count(source.get()),
    (rsc, row, idx) => {
      self.render_row(rsc, row, idx, tpl, source, selected, action_id)
    },
  )
  self.bind_mounted_rows(list, tpl, source, selected)
  self.driver.track_virtual_list(list)
  // The list container takes focus for its rows: a click on a row focuses
  // it, and Up/Down then move the cursor.
  make_focusable(list.node())
  let h = self.adopt(
    sr,
    scope,
    ListObj({
      list,
      template_id,
      source,
      selected,
      fields: tpl.slots.map(s => s.field),
    }),
  )
  if h > 0 && tpl.on_click_action is Some(name) {
    self.targets[action_id] = Script(name, h)
  }
  h
}

///|
fn json_scalar_text(v : Json) -> String? {
  match v {
    String(s) => Some(s)
    True => Some("true")
    False => Some("false")
    Number(d, ..) =>
      if d.is_finite() && d.floor() == d && d.abs() < 9007199254740992.0 {
        Some(d.to_int64().to_string())
      } else if d.is_finite() {
        Some(d.to_string())
      } else {
        None
      }
    _ => None
  }
}

///|
/// Every live `VirtualList` handle, in ascending slot order. A host whose
/// bundle mounts its lists through a binding it cannot observe (QuickJS
/// binds `nb_rt_*` straight to the host) finds them here.
pub fn RuntimeHost::vlist_handles(self : RuntimeHost) -> Array[Int32] {
  let out = []
  self.table.each_live(h => if self.list_rec(h) is Some(_) { out.push(h) })
  out
}

///|
/// The live list mounted from `template_id`, the lowest slot first when
/// several are (slots are reused, so this is not mount order). `None` once
/// its scope is disposed.
pub fn RuntimeHost::vlist_handle_by_template(
  self : RuntimeHost,
  template_id : String,
) -> Int32? {
  self.table.find_live(obj => {
    obj is ListObj(rec) &&
    rec.template_id == template_id &&
    rec.list.node().is_alive()
  })
}

///|
/// The live text node script created with `style_id`, the lowest slot first
/// when several are. A host can own the text of a node script mounted with a
/// style only it uses. `None` once its scope is disposed.
pub fn RuntimeHost::text_handle_by_style(
  self : RuntimeHost,
  style_id : Int32,
) -> Int32? {
  self.node_handle_by_style(style_id, is_text=true)
}

///|
/// The live box mounted with `style_id`, following the same slot order as
/// text discovery.
pub fn RuntimeHost::box_handle_by_style(
  self : RuntimeHost,
  style_id : Int32,
) -> Int32? {
  self.node_handle_by_style(style_id, is_text=false)
}

///|
fn RuntimeHost::node_handle_by_style(
  self : RuntimeHost,
  style_id : Int32,
  is_text~ : Bool,
) -> Int32? {
  self.table.find_live(obj => {
    obj is NodeObj(rec) &&
    rec.is_text == is_text &&
    rec.field is None &&
    rec.style_id.peek() == style_id &&
    rec.node.is_alive()
  })
}

///|
/// Replaces a list's rows: a JSON array of objects, each with an `"id"`
/// (string or integer) that becomes its `stable_row_key`. Only the fields the
/// template reads are kept. Ids must be unique.
pub fn RuntimeHost::nb_rt_vlist_set_rows_json(
  self : RuntimeHost,
  vl_h : Int32,
  rows_json : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(vl_h) is Some(rec) else { return ERR_STALE_HANDLE }
  let root = @json.parse(rows_json, reject_duplicate_keys=true) catch {
    _ => return ERR_INVALID_ARG
  }
  guard root is Array(items) && items.length() <= max_rows else {
    return ERR_INVALID_ARG
  }
  let rows : Array[RowRecord] = Array(capacity=items.length())
  let seen : Map[String, Bool] = Map([])
  for item in items {
    guard item is Object(obj) else { return ERR_INVALID_ARG }
    let key = match obj.get("id") {
      Some(String(s)) if !s.is_empty() && s.length() <= max_row_key_len => s
      Some(Number(d, ..)) if d.is_finite() &&
        d.floor() == d &&
        d.abs() < 9007199254740992.0 => d.to_int64().to_string()
      _ => return ERR_INVALID_ARG
    }
    if seen.contains(key) {
      return ERR_INVALID_ARG
    }
    seen[key] = true
    let values : Map[String, String] = Map([])
    for f in rec.fields {
      if obj.get(f) is Some(v) && json_scalar_text(v) is Some(s) {
        values[f] = s
      }
    }
    rows.push({ key, values, })
  }
  rec.source.set(Rows(rows))
  OK
}

///|
/// Switches a list to `count` generated rows (the 100,000-row stress mode).
pub fn RuntimeHost::nb_rt_vlist_set_synthetic_count(
  self : RuntimeHost,
  vl_h : Int32,
  count : Int32,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(vl_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard count >= 0 && count <= max_rows else { return ERR_INVALID_ARG }
  if rec.source.peek() is Synthetic(n) && n == count {
    return OK
  }
  rec.source.set(Synthetic(count))
  OK
}

///|
/// Resizes a mounted list from the host's layout, in logical points.
pub fn RuntimeHost::set_vlist_viewport_height(
  self : RuntimeHost,
  list_h : Int32,
  height : Double,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(list_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard height.is_finite() && height > 0.0 && height <= 100000.0 else {
    return ERR_INVALID_ARG
  }
  if rec.list.set_viewport_h(height) {
    OK
  } else {
    ERR_STALE_HANDLE
  }
}

///|
/// Marks the row with `row_key` selected (`""` clears). Only the rows whose
/// selection state changes repaint.
pub fn RuntimeHost::nb_rt_vlist_set_selected(
  self : RuntimeHost,
  vl_h : Int32,
  row_key : String,
) -> Int32 {
  let g = self.write_guard()
  if g != OK {
    return g
  }
  guard self.list_rec(vl_h) is Some(rec) else { return ERR_STALE_HANDLE }
  guard row_key.length() <= max_row_key_len else { return ERR_INVALID_ARG }
  rec.selected.set_if_changed(row_key) |> ignore
  OK
}

// ---------------------------------------------------------------------------
// Dispose: the 4-step order (plan §4, primitive 6)

///|
/// Every handle in `scope`'s subtree, the scope itself last.
fn RuntimeHost::collect_subtree(
  self : RuntimeHost,
  scope : Int32,
  out : Array[Int32],
) -> Unit {
  guard self.table.get(scope) is Some(ScopeObj(rec)) else { return }
  for h in rec.owned {
    match self.table.get(h) {
      Some(ScopeObj(_)) => self.collect_subtree(h, out)
      Some(_) => out.push(h)
      None => ()
    }
  }
  out.push(scope)
}

///|
fn RuntimeHost::release_handle(self : RuntimeHost, h : Int32) -> Unit {
  let idx = handle_index(h)
  if self.table.invalidate(h) is Some(_) {
    self.table.release_index(idx)
  }
}

///|
/// 1. invalidate every handle's generation, so a late callback is stale;
/// 2. revoke what listens on them: action targets and field routes;
/// 3. unlink the scope from its parent and dispose it, which detaches and
///    frees its scene nodes, effects and driver registrations;
/// 4. clear the handle table entries.
fn RuntimeHost::dispose_scope(self : RuntimeHost, scope : Int32) -> Unit {
  let handles : Array[Int32] = []
  self.collect_subtree(scope, handles)
  if handles.is_empty() {
    return
  }
  // 1.
  let objs : Array[(Int32, HostObj)] = []
  for h in handles {
    let idx = handle_index(h)
    if self.table.invalidate(h) is Some(obj) {
      objs.push((idx, obj))
    }
  }
  // 2. Step 1 made every disposed handle stale, so one liveness sweep finds
  // every action target and field route that hung off them.
  for entry in objs {
    if entry.1 is ActionObj(a) {
      self.targets.remove(a.action_id)
    }
  }
  let dead_targets : Array[Int32] = []
  for id, t in self.targets {
    let gate = match t {
      Script(_, owner) => owner
      Toggle(node_h) => node_h
      Chord(_, owner, _) => owner
    }
    if !self.table.is_live(gate) {
      dead_targets.push(id)
    }
  }
  for id in dead_targets {
    self.targets.remove(id)
  }
  let dead_fields : Array[UInt64] = []
  for k, node_h in self.field_by_key {
    if !self.table.is_live(node_h) {
      dead_fields.push(k)
    }
  }
  for k in dead_fields {
    self.field_by_key.remove(k)
  }
  // A binding whose owner went is taken out of the scene, unless a later
  // owner holds it.
  self.publish_all()
  // 3.
  let root = objs[objs.length() - 1].1
  if root is ScopeObj(rec) {
    if rec.parent > 0 && self.table.get(rec.parent) is Some(ScopeObj(p)) {
      if p.owned.search(scope) is Some(i) {
        p.owned.remove(i) |> ignore
      }
    }
    rec.scope.dispose()
  }
  // 4.
  for entry in objs {
    self.table.release_index(entry.0)
  }
  if scope == self.root_scope_h {
    self.root_scope_h = 0
    self.root_node_h = 0
    self.generation = self.generation + 1
    if self.state is Mounted {
      self.state = Loaded
    }
  }
}

// ---------------------------------------------------------------------------
// Lifecycle (contract §1)

///|
fn RuntimeHost::call_bundle(
  self : RuntimeHost,
  f : (&BundlePort) -> Int32,
) -> Int32 {
  guard self.bundle is Some(b) else { return ERR_INVALID_ARG }
  self.in_call = true
  self.bundle_calls = self.bundle_calls + 1
  let rc = f(b)
  self.in_call = false
  if rc != OK {
    self.bundle_errors = self.bundle_errors + 1
    self.last_bundle_error = normalize_rc(rc)
  }
  rc
}

///|
/// Primitive 1. Validates `row_templates_json` against the host contract,
/// then hands the bundle its `contractMetaJson`. Any failure leaves the host
/// in `Created` with nothing mounted.
pub fn RuntimeHost::load(
  self : RuntimeHost,
  bundle : &BundlePort,
  row_templates_json : String,
) -> Int32 {
  let g = self.begin_load()
  if g != OK {
    return g
  }
  let (table, keymaps) = load_manifest(
    row_templates_json,
    self.config.contract_version,
    self.config.write_only_fields,
  ) catch {
    e => return e.code()
  }
  self.finish_load(bundle, table, keymaps)
}

///|
/// Primitive 1 for a native app that ships no compiler manifest: loads the
/// bundle with no row templates and no keymaps under the host's contract
/// version, exactly as `load` does for an empty manifest. A bundle that comes
/// with a manifest (TSX, QuickJS) must use `load`, because this entry
/// validates nothing external.
pub fn RuntimeHost::load_static(
  self : RuntimeHost,
  bundle : &BundlePort,
) -> Int32 {
  let g = self.begin_load()
  if g != OK {
    return g
  }
  self.finish_load(
    bundle,
    { contract_version: self.config.contract_version, templates: [], },
    [],
  )
}

///|
fn RuntimeHost::begin_load(self : RuntimeHost) -> Int32 {
  let g = self.lifecycle_guard()
  if g != OK {
    return g
  }
  match self.state {
    Created => OK
    Closed => ERR_STALE_HANDLE
    _ => ERR_INVALID_ARG
  }
}

///|
fn RuntimeHost::finish_load(
  self : RuntimeHost,
  bundle : &BundlePort,
  table : RowTemplateTable,
  keymaps : Array[KeymapTable],
) -> Int32 {
  self.bundle = Some(bundle)
  self.templates = Some(table)
  self.keymaps = keymaps
  let rc = normalize_rc(
    self.call_bundle(b => b.load(self.contract_meta_json())),
  )
  if rc != OK {
    self.bundle = None
    self.templates = None
    self.keymaps = []
    return rc
  }
  self.state = Loaded
  OK
}

///|
/// Primitive 2. Opens a fresh root scope and root node and lets the bundle
/// run its setup once. A failing mount discards the whole generation.
pub fn RuntimeHost::mount(self : RuntimeHost) -> Int32 {
  let g = self.lifecycle_guard()
  if g != OK {
    return g
  }
  guard self.state is Loaded else { return ERR_INVALID_ARG }
  guard !self.driver.graph().is_write_gate_closed() else {
    return ERR_WRITE_GATE_CLOSED
  }
  let sc = self.driver.root_scope().child()
  let root_rec : ScopeRec = { scope: sc, parent: 0, owned: [], }
  let scope_h = self.table.alloc(ScopeObj(root_rec), 0)
  if scope_h <= 0 {
    sc.dispose()
    return scope_h
  }
  // The root fills the viewport and stacks its children full width, so a
  // list or a form placed straight under it gets a usable box.
  let root_layout : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
    align_items: Stretch,
  }
  let mounted = match self.config.mount_root {
    Some(f) => f(self.driver, sc, self.config.root_key, root_layout)
    None =>
      self.driver.mount_root_in(sc, self.config.root_key, layout=root_layout)
  }
  guard mounted is Some(node) else {
    self.release_handle(scope_h)
    sc.dispose()
    return ERR_WRITE_GATE_CLOSED
  }
  let node_h = self.adopt(
    root_rec,
    scope_h,
    NodeObj({
      node,
      is_text: false,
      text: "",
      style_id: node.scope().signal(no_style),
      visible: true,
      field: None,
      action_h: 0,
    }),
  )
  self.root_scope_h = scope_h
  self.root_node_h = node_h
  self.generation = self.generation + 1
  self.state = Mounted
  self.mounting = true
  let rc = normalize_rc(self.call_bundle(b => b.mount(scope_h, node_h)))
  self.mounting = false
  if rc != OK {
    self.dispose_scope(scope_h)
    return rc
  }
  OK
}

///|
/// Dispatches the queued batch in order when it contains the named action.
/// The web host uses this inside a trusted input event for an action that
/// needs transient browser activation.
pub fn RuntimeHost::dispatch_activation(
  self : RuntimeHost,
  name : String,
) -> Int32 {
  let pending = self.driver.has_pending_action(action => {
    match action {
      Invoke(id, _, _) =>
        self.targets.get(id) is Some(Script(target, owner)) &&
        target == name &&
        self.table.is_live(owner)
      Command(cmd, scope, slot) if scope == tsx_command_scope =>
        self.targets.get(cmd.reinterpret_as_int())
        is Some(Chord(target, h, node)) &&
        target == name &&
        self.chord_live(h, node, slot)
      _ => false
    }
  })
  if pending {
    self.dispatch_pending()
  } else {
    0
  }
}

///|
/// Primitive 3. Takes the actions the driver resolved from the last accepted
/// frame and hands script the discrete ones. Returns how many reached the
/// bundle, the first error a `dispatch` returned, or `ERR_REENTRANCY`.
///
/// While a frame is held in flight nothing is taken: script would only meet a
/// closed write gate, so the actions wait for the gate to reopen.
///
/// An action whose owner was disposed after that frame is dropped here: its
/// generation is gone. Text edits go to the form backend, toggles are applied
/// natively, and everything else is left for the platform to take. Forms are
/// synchronised once the batch is through.
pub fn RuntimeHost::dispatch_pending(self : RuntimeHost) -> Int32 {
  let g = self.lifecycle_guard()
  if g != OK {
    return g
  }
  if self.driver.graph().is_write_gate_closed() {
    return 0
  }
  let actions = self.driver.take_actions()
  if actions.is_empty() {
    self.sync_forms()
    return 0
  }
  let mut n = 0
  let mut err = OK
  let run_script = (name : String, payload : String, owner : Int32) => {
    if self.state is Mounted && self.table.is_live(owner) {
      let gen = self.generation
      let rc = normalize_rc(
        self.call_bundle(b => b.dispatch(name, payload, gen)),
      )
      if rc != OK && err == OK {
        err = rc
      }
      n = n + 1
    } else {
      self.stale_drops = self.stale_drops + 1
    }
  }
  for a in actions {
    match a {
      Invoke(id, payload, _) =>
        match self.targets.get(id) {
          Some(Script(name, owner)) => run_script(name, payload, owner)
          Some(Toggle(node_h)) => self.toggle_check(node_h)
          Some(Chord(_)) | None => self.stale_drops = self.stale_drops + 1
        }
      // A script keymap hit: `nb_rt_bind_keymap` made each command an action
      // id, and the slot is the token its chords were shown with. One that
      // no longer answers is dropped; it never reaches the platform. Any
      // other scope is a native keymap's, and the platform's.
      Command(cmd, scope, slot) if scope == tsx_command_scope =>
        match self.targets.get(cmd.reinterpret_as_int()) {
          Some(Chord(name, h, node_h)) if self.chord_live(h, node_h, slot) =>
            run_script(name, "", h)
          _ => self.stale_drops = self.stale_drops + 1
        }
      TextEdited(key) => self.forward_edit(key)
      other => self.platform_out.push(other)
    }
  }
  self.sync_forms()
  if err != OK {
    err
  } else {
    n
  }
}

///|
/// Primitive 4. Lets the bundle flush its pending writes, then stages, submits
/// and settles one frame. `submit` hands the packet to the platform; without
/// it the frame is accepted directly (headless).
///
/// A frame a `Retry` left in flight is resent as is, and script is not asked
/// to flush: its writes would be refused by the closed gate anyway. A hidden
/// window holds no frame in flight (`SceneDriver::set_occluded`).
///
/// `submit` gets the staged packet's base bytes. A driver with a
/// `FrameExtHook` installed is flushed with `flush_ext`.
pub fn[T : @engine.TextLayoutPort] RuntimeHost::flush(
  self : RuntimeHost,
  shaper : T,
  submit? : (FixedArray[Byte]) -> @engine.SubmitResult,
  viewport_w? : Float,
  viewport_h? : Float,
  scale~ : Float = 1.0,
  clear_color~ : @nb.Color = @nb.Color::rgb(0, 0, 0),
) -> FlushOutcome {
  let g = self.lifecycle_guard()
  if g != OK {
    return Refused(g)
  }
  guard self.state is Mounted else { return Refused(ERR_INVALID_ARG) }
  if self.driver.phase() is InFlight {
    guard self.driver.staged_packet() is Some(bytes) else {
      return Refused(ERR_WRITE_GATE_CLOSED)
    }
    self.in_frame = true
    let res = match submit {
      Some(f) => f(bytes)
      None => Accepted
    }
    self.driver.on_submit_result(res)
    self.in_frame = false
    return Frame(HeldForRetry, Some(res))
  }
  // The bundle flushes against the size this frame draws at.
  let (cw, ch) = self.driver.viewport()
  self.driver.set_viewport(viewport_w.unwrap_or(cw), viewport_h.unwrap_or(ch))
  let rc = normalize_rc(self.call_bundle(b => b.flush()))
  if rc != OK {
    return Refused(rc)
  }
  // Fields bound since the last sync show their backend state, AX included,
  // in the very frame that first draws them.
  self.sync_forms()
  let (vw, vh) = self.driver.viewport()
  self.in_frame = true
  let outcome = self.driver.begin_frame(vw, vh, scale, clear_color, shaper)
  let res = if outcome is Staged(_) {
    let r = match (submit, self.driver.staged_packet()) {
      (Some(f), Some(bytes)) => f(bytes)
      _ => Accepted
    }
    self.driver.on_submit_result(r)
    Some(r)
  } else {
    None
  }
  self.in_frame = false
  Frame(outcome, res)
}

///|
/// `flush` through the driver's extension entries (`begin_frame_ext`,
/// `on_submit_result_ext`); `flush` itself links none of them. `submit` still
/// gets the base bytes; a host that sends extended packets reads the same
/// frozen packet from `SceneDriver::staged_ext_packet`, on a resend too.
pub fn[T : @engine.TextLayoutPort] RuntimeHost::flush_ext(
  self : RuntimeHost,
  shaper : T,
  submit? : (FixedArray[Byte]) -> @engine.SubmitResult,
  viewport_w? : Float,
  viewport_h? : Float,
  scale~ : Float = 1.0,
  clear_color~ : @nb.Color = @nb.Color::rgb(0, 0, 0),
) -> FlushOutcome {
  let g = self.lifecycle_guard()
  if g != OK {
    return Refused(g)
  }
  guard self.state is Mounted else { return Refused(ERR_INVALID_ARG) }
  if self.driver.phase() is InFlight {
    guard self.driver.staged_packet() is Some(bytes) else {
      return Refused(ERR_WRITE_GATE_CLOSED)
    }
    self.in_frame = true
    let res = match submit {
      Some(f) => f(bytes)
      None => Accepted
    }
    self.driver.on_submit_result_ext(res)
    self.in_frame = false
    return Frame(HeldForRetry, Some(res))
  }
  // The bundle flushes against the size this frame draws at.
  let (cw, ch) = self.driver.viewport()
  self.driver.set_viewport(viewport_w.unwrap_or(cw), viewport_h.unwrap_or(ch))
  let rc = normalize_rc(self.call_bundle(b => b.flush()))
  if rc != OK {
    return Refused(rc)
  }
  // Fields bound since the last sync show their backend state, AX included,
  // in the very frame that first draws them.
  self.sync_forms()
  let (vw, vh) = self.driver.viewport()
  self.in_frame = true
  let outcome = self.driver.begin_frame_ext(vw, vh, scale, clear_color, shaper)
  let res = if outcome is Staged(_) {
    let r = match (submit, self.driver.staged_packet()) {
      (Some(f), Some(bytes)) => f(bytes)
      _ => Accepted
    }
    self.driver.on_submit_result_ext(r)
    Some(r)
  } else {
    None
  }
  self.in_frame = false
  Frame(outcome, res)
}

///|
/// Primitive 5. Lets the bundle settle bounded async work, then brings the
/// managed forms in line with their backend.
///
/// Deferred while a frame is held in flight: settled work would write into a
/// closed gate and lose the result to `ERR_WRITE_GATE_CLOSED`. It runs on the
/// first step after the gate reopens.
pub fn RuntimeHost::drain(self : RuntimeHost, budget_ms : Int32) -> Int32 {
  let g = self.lifecycle_guard()
  if g != OK {
    return g
  }
  guard self.state is (Loaded | Mounted) else { return ERR_INVALID_ARG }
  guard budget_ms >= 0 else { return ERR_INVALID_ARG }
  if self.driver.graph().is_write_gate_closed() {
    return OK
  }
  let rc = normalize_rc(self.call_bundle(b => b.drain(budget_ms)))
  self.sync_forms()
  rc
}

///|
/// Primitive 6. Releases `scope` on the host side first — generation, then
/// listeners, then parent link, then the handle table — and only then tells
/// the bundle, so nothing it does in response can reach the freed scope.
pub fn RuntimeHost::dispose(self : RuntimeHost, scope : Int32) -> Int32 {
  let g = self.lifecycle_guard()
  if g != OK {
    return g
  }
  guard self.scope_rec(scope) is Some(_) else { return ERR_STALE_HANDLE }
  self.dispose_scope(scope)
  if self.bundle is Some(_) {
    normalize_rc(self.call_bundle(b => b.dispose(scope)))
  } else {
    OK
  }
}

///|
/// Primitive 7. Disposes the root, closes every open form, lets the bundle
/// release its references and empties the handle table.
pub fn RuntimeHost::close(self : RuntimeHost) -> Int32 {
  let g = self.lifecycle_guard()
  if g != OK {
    return g
  }
  if self.state is Closed {
    return OK
  }
  if self.root_scope_h > 0 {
    self.dispose_scope(self.root_scope_h)
  }
  for h in self.open_forms.copy() {
    self.close_form_handle(h)
  }
  self.open_forms.clear()
  let rc = if self.bundle is Some(_) {
    normalize_rc(self.call_bundle(b => b.close()))
  } else {
    OK
  }
  self.bundle = None
  self.templates = None
  self.keymaps = []
  self.bindings.clear()
  self.targets.clear()
  self.field_by_key.clear()
  self.platform_out.clear()
  self.driver.take_actions() |> ignore
  self.state = Closed
  rc
}
