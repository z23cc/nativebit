///|
/// The two seams between this package and what it drives.
///
/// `BundlePort` is the script side of the 7 lifecycle primitives (contract
/// §1): QuickJS on the desktop, browser JS on the Web, a MoonBit mock in tests.
/// `FormPort` is the managed form backend (`op_binding/runtime_bridge`), kept
/// behind a trait so this package depends on nothing downstream and the
/// bridge can inject itself without an import cycle.

///|
/// The script half of the lifecycle. Every method returns `0` on success or a
/// negative ABI error code. The host never calls one while another is running.
pub(open) trait BundlePort {
  fn load(Self, contract_meta_json : String) -> Int32
  fn mount(Self, root_scope : Int32, root_node : Int32) -> Int32
  fn dispatch(Self, action_name : String, payload : String, gen : Int32) -> Int32
  fn flush(Self) -> Int32
  fn drain(Self, budget_ms : Int32) -> Int32
  fn dispose(Self, scope : Int32) -> Int32
  fn close(Self) -> Int32
}

///|
/// What the contract says a form pointer is.
#derive(Eq, Debug)
pub(all) enum PointerKind {
  Readable
  WriteOnly
  Unknown
}

///|
/// Non-secret status a `FormPort` reports. This package renders it to the
/// JSON script reads; the port never hands script a string of its own.
#derive(Eq, Debug)
pub(all) struct FormStatus {
  dirty : Bool
  in_flight : Bool
  has_conflict : Bool
  /// The port's id of the frozen intent, or `-1` when there is none.
  frozen_intent : Int32
  /// The frozen idempotency key. Only its masked form leaves this package.
  frozen_key : String
  /// `(RFC 6901 pointer, error code)` pairs.
  field_errors : Array[(String, String)]
  /// Whether the backend still holds a secret value for the form. It is the
  /// authority: when it says `false` (sent, abandoned, reloaded), every
  /// secret buffer of the form is wiped.
  secret_has_value : Bool
  /// The revision a reconciliation read observed, when there is one.
  reconcile_revision : String?
  /// Why the last reconciliation read failed, when it did.
  reconcile_error : String?
}

///|
pub fn FormStatus::idle() -> FormStatus {
  {
    dirty: false,
    in_flight: false,
    has_conflict: false,
    frozen_intent: -1,
    frozen_key: "",
    field_errors: [],
    secret_has_value: false,
    reconcile_revision: None,
    reconcile_error: None,
  }
}

///|
/// The managed form backend. Ids it returns are its own; this package wraps
/// them in generational handles before script sees them.
pub(open) trait FormPort {
  /// Classifies `pointer` of operation `op_name` from the contract.
  fn pointer_kind(Self, op_name : String, pointer : String) -> PointerKind
  /// Opens a form. The host already refused any `seed` with a `writeOnly`
  /// member (`ERR_SECRET_BOUNDARY`) and passes the rest unchanged, so the
  /// port can check it again. Returns a non-negative form id or a negative
  /// ABI error code.
  fn open_form(Self, op_name : String, base_revision : String, seed : Json) -> Int32
  fn close_form(Self, form : Int32) -> Int32
  /// The current readable value of `pointer`, rendered for a text widget.
  /// Bound widgets are reloaded from it whenever the draft is clean.
  fn read_field(Self, form : Int32, pointer : String) -> String
  fn write_field(Self, form : Int32, pointer : String, value : String) -> Unit
  /// Hands over the isolated buffer of a `writeOnly` field. The port reads it
  /// only through `SecretBuffer::with_plaintext`, when it builds a request.
  fn write_secret(
    Self,
    form : Int32,
    pointer : String,
    value : @signal.SecretBuffer,
  ) -> Unit
  fn submit_form(Self, form : Int32) -> Int32
  fn resolve_conflict(Self, form : Int32, action_code : Int32) -> Int32
  fn resolve_frozen(Self, intent : Int32, action_code : Int32) -> Int32
  fn status(Self, form : Int32) -> FormStatus
}

///|
/// A `FormPort` for hosts with no form backend: every form call is refused.
pub struct NoForms {}

///|
pub fn NoForms::new() -> NoForms {
  NoForms::{ }
}

///|
pub impl FormPort for NoForms with fn pointer_kind(_, _, _) {
  Unknown
}

///|
pub impl FormPort for NoForms with fn open_form(_, _, _, _) {
  ERR_INVALID_ARG
}

///|
pub impl FormPort for NoForms with fn close_form(_, _) {
  ERR_INVALID_ARG
}

///|
pub impl FormPort for NoForms with fn read_field(_, _, _) {
  ""
}

///|
pub impl FormPort for NoForms with fn write_field(_, _, _, _) {
  ()
}

///|
pub impl FormPort for NoForms with fn write_secret(_, _, _, _) {
  ()
}

///|
pub impl FormPort for NoForms with fn submit_form(_, _) {
  ERR_INVALID_ARG
}

///|
pub impl FormPort for NoForms with fn resolve_conflict(_, _, _) {
  ERR_INVALID_ARG
}

///|
pub impl FormPort for NoForms with fn resolve_frozen(_, _, _) {
  ERR_INVALID_ARG
}

///|
pub impl FormPort for NoForms with fn status(_, _) {
  FormStatus::idle()
}

///|
/// One entry of the host's style table. Script refers to styles only by id.
#derive(Eq, Debug)
pub(all) struct StyleSpec {
  layout : @engine.LayoutStyle
  paint : @engine.PaintStyle?
  text : @engine.TextStyle
}

///|
pub fn StyleSpec::default() -> StyleSpec {
  {
    layout: @engine.LayoutStyle::default(),
    paint: None,
    text: @engine.TextStyle::default(),
  }
}

///|
/// What the host was built for. `load` checks the bundle's `RowTemplateIR`
/// and the meta it hands the bundle against this.
pub(all) struct HostConfig {
  contract_version : String
  contract_sha256 : String
  /// `"macos"`, `"web"` or `"headless"`.
  platform : String
  /// The contract's `writeOnly` field names; no row template may bind one.
  write_only_fields : Array[String]
  /// Scene key of the application root.
  root_key : UInt64
  /// Mounts the root in place of `SceneDriver::mount_root_in`, with the same arguments
  /// (owner, key, layout). An application whose layers stack above its root passes
  /// `SceneDriver::mount_layered_root_in`; `None` keeps the plain root, so a host that never
  /// asks for layers links none of that code.
  mount_root : ((
    @signal.SceneDriver,
    @signal.Scope,
    UInt64,
    @engine.LayoutStyle,
  ) -> @signal.NodeHandle?)?
}

///|
pub fn HostConfig::new(
  contract_version~ : String,
  contract_sha256~ : String = "",
  platform~ : String = "headless",
  write_only_fields~ : Array[String] = [],
  root_key~ : UInt64 = 0x6E625F726F6F74UL,
  mount_root? : (
    @signal.SceneDriver,
    @signal.Scope,
    UInt64,
    @engine.LayoutStyle,
  ) -> @signal.NodeHandle?,
) -> HostConfig {
  {
    contract_version,
    contract_sha256,
    platform,
    write_only_fields,
    root_key,
    mount_root,
  }
}
