///|
let forms : SmokeForms = {
  form: 0,
  title: "",
  secret: None,
  checked: false,
  frozen: false,
}

///|
let driver : @web_signal.SignalWebDriver = @web_signal.SignalWebDriver::new(
  @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(
      contract_version="taskdesk@0.1.0",
      platform="web",
      write_only_fields=["audit_note"],
    ),
    forms~,
  ),
  ax_encoder=encode_ax,
)

///|
#export_name("nb_tsx_mount")
pub fn nb_tsx_mount(templates : String, primary_mod : Int32) -> Int32 {
  driver.set_primary_mod(primary_mod.reinterpret_as_uint())
  driver.mount_bundle(templates)
}

///|
#export_name("nb_tsx_sync_input")
pub fn nb_tsx_sync_input() -> Int32 {
  driver.sync_input()
}

///|
#export_name("nb_tsx_dispatch_activation")
pub fn nb_tsx_dispatch_activation() -> Int32 {
  driver.host().dispatch_activation("copy_text")
}

///|
#export_name("nb_tsx_finish_copy")
pub fn nb_tsx_finish_copy(id : Int32, code : Int32, generation : Int32) -> Unit {
  driver.finish_copy(id, code, generation)
}

///|
let copied : Ref[Int32] = Ref(-1)

///|
#export_name("smoke_copy")
pub fn smoke_copy() -> Unit {
  copied.val = -1
  driver.copy_text("nativebit clipboard probe", success => {
    copied.val = success.to_int()
  })
}

///|
#export_name("smoke_copied")
pub fn smoke_copied() -> Int32 {
  copied.val
}

///|
#export_name("smoke_copy_point")
pub fn smoke_copy_point() -> String {
  let app = driver.host().driver()
  guard app.root() is Some(main) else { return "" }
  let scene = app.scene()
  for node in scene.children_ids(main.id()) {
    if scene.text_of(node) is Some(("Copy text", _)) &&
      scene.presented_rect(node) is Some(rect) {
      return "\{rect.x + rect.w / 2.0},\{rect.y + rect.h / 2.0}"
    }
  }
  ""
}

///|
#export_name("nb_tsx_step")
pub fn nb_tsx_step(w : Float, h : Float, dpr : Float) -> Int32 {
  driver.step(w, h, dpr)
}

///|
#export_name("nb_tsx_stat")
pub fn nb_tsx_stat(kind : Int32) -> Int32 {
  driver.stat(kind)
}

///|
#export_name("nb_tsx_dispose")
pub fn nb_tsx_dispose() -> Int32 {
  driver.dispose()
}

///|
#export_name("nb_tsx_request_work")
pub fn nb_tsx_request_work() -> Unit {
  driver.request_bundle_work()
}

///|
#export_name("nb_tsx_push_window_focus")
pub fn nb_tsx_push_window_focus(focused : Int32) -> Unit {
  driver.host().driver().push_window_focus(focused != 0)
}

///|
#export_name("nb_tsx_push_pointer")
pub fn nb_tsx_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  _mods : Int32,
  _seq : Int32,
) -> Unit {
  driver.push_pointer(x, y, phase, button)
}

///|
#export_name("nb_tsx_push_scroll")
pub fn nb_tsx_push_scroll(
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  now : Double,
) -> Unit {
  driver.push_scroll(x, y, dx, dy, precise, phase, momentum, now)
}

///|
#export_name("nb_tsx_push_key")
pub fn nb_tsx_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  driver.push_key(
    vk, mods, phase, composing, unmod_text, insert_text, id_lo, id_hi,
  )
}

///|
#export_name("nb_tsx_push_ime_marked")
pub fn nb_tsx_push_ime_marked(
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  driver.push_ime_marked(
    text, sel_start, sel_len, clause_start, clause_len, clause_style,
  )
}

///|
#export_name("nb_tsx_push_ime_commit")
pub fn nb_tsx_push_ime_commit(text : String) -> Unit {
  driver.push_ime_commit(text)
}

///|
#export_name("nb_tsx_push_ime_unmark")
pub fn nb_tsx_push_ime_unmark() -> Unit {
  driver.push_ime_unmark()
}

///|
#export_name("nb_tsx_push_paste")
pub fn nb_tsx_push_paste(text : String) -> Unit {
  driver.push_paste(text)
}

///|
#export_name("nb_tsx_push_ax_action")
pub fn nb_tsx_push_ax_action(
  kind : Int32,
  lo : Int32,
  hi : Int32,
  value : String,
) -> Unit {
  driver.push_ax_action(kind, lo, hi, value)
}

///|
#export_name("nb_tsx_font_ready")
pub fn nb_tsx_font_ready() -> Unit {
  driver.font_ready()
}

///|
#export_name("nb_rt_bind_field")
pub fn nb_rt_bind_field(
  scope : Int32,
  parent : Int32,
  form : Int32,
  pointer : String,
  widget : Int32,
) -> Int32 {
  driver.nb_rt_bind_field(scope, parent, form, pointer, widget)
}

///|
#export_name("nb_rt_bind_secret_field")
pub fn nb_rt_bind_secret_field(
  scope : Int32,
  parent : Int32,
  form : Int32,
  pointer : String,
) -> Int32 {
  driver.nb_rt_bind_secret_field(scope, parent, form, pointer)
}

///|
#export_name("nb_rt_close_form")
pub fn nb_rt_close_form(form : Int32) -> Int32 {
  driver.nb_rt_close_form(form)
}

///|
#export_name("nb_rt_create_box")
pub fn nb_rt_create_box(
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  style_id : Int32,
) -> Int32 {
  driver.nb_rt_create_box(scope, parent, key_lo, key_hi, style_id)
}

///|
#export_name("nb_rt_create_text")
pub fn nb_rt_create_text(
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  text : String,
  style_id : Int32,
) -> Int32 {
  driver.nb_rt_create_text(scope, parent, key_lo, key_hi, text, style_id)
}

///|
#export_name("nb_rt_form_status_json")
pub fn nb_rt_form_status_json(form : Int32) -> String {
  driver.nb_rt_form_status_json(form)
}

///|
#export_name("nb_rt_mount_vlist")
pub fn nb_rt_mount_vlist(
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  template_id : String,
  viewport_h : Double,
) -> Int32 {
  driver.nb_rt_mount_vlist(
    scope, parent, key_lo, key_hi, template_id, viewport_h,
  )
}

///|
#export_name("nb_rt_open_form")
pub fn nb_rt_open_form(
  op_name : String,
  base_revision : String,
  seed_json : String,
) -> Int32 {
  driver.nb_rt_open_form(op_name, base_revision, seed_json)
}

///|
#export_name("nb_rt_bind_focus_scope")
pub fn nb_rt_bind_focus_scope(
  scope : Int32,
  node : Int32,
  flags : Int32,
) -> Int32 {
  driver.nb_rt_bind_focus_scope(scope, node, flags)
}

///|
#export_name("nb_rt_bind_keymap")
pub fn nb_rt_bind_keymap(scope : Int32, node : Int32, table : Int32) -> Int32 {
  driver.nb_rt_bind_keymap(scope, node, table)
}

///|
#export_name("nb_rt_register_action")
pub fn nb_rt_register_action(
  scope : Int32,
  node : Int32,
  name : String,
) -> Int32 {
  driver.nb_rt_register_action(scope, node, name)
}

///|
#export_name("nb_rt_resolve_conflict")
pub fn nb_rt_resolve_conflict(form : Int32, action : Int32) -> Int32 {
  driver.nb_rt_resolve_conflict(form, action)
}

///|
#export_name("nb_rt_resolve_frozen")
pub fn nb_rt_resolve_frozen(intent : Int32, action : Int32) -> Int32 {
  driver.nb_rt_resolve_frozen(intent, action)
}

///|
#export_name("nb_rt_scope_child")
pub fn nb_rt_scope_child(parent_scope : Int32) -> Int32 {
  driver.nb_rt_scope_child(parent_scope)
}

///|
#export_name("nb_rt_scope_dispose")
pub fn nb_rt_scope_dispose(scope : Int32) -> Int32 {
  driver.nb_rt_scope_dispose(scope)
}

///|
#export_name("nb_rt_set_style")
pub fn nb_rt_set_style(node : Int32, style_id : Int32) -> Int32 {
  driver.nb_rt_set_style(node, style_id)
}

///|
#export_name("nb_rt_set_text")
pub fn nb_rt_set_text(node : Int32, text : String) -> Int32 {
  driver.nb_rt_set_text(node, text)
}

///|
#export_name("nb_rt_set_visible")
pub fn nb_rt_set_visible(node : Int32, visible : Int32) -> Int32 {
  driver.nb_rt_set_visible(node, visible)
}

///|
#export_name("nb_rt_submit_form")
pub fn nb_rt_submit_form(form : Int32) -> Int32 {
  driver.nb_rt_submit_form(form)
}

///|
#export_name("nb_rt_vlist_set_rows_json")
pub fn nb_rt_vlist_set_rows_json(list : Int32, rows_json : String) -> Int32 {
  driver.nb_rt_vlist_set_rows_json(list, rows_json)
}

///|
#export_name("nb_rt_vlist_set_selected")
pub fn nb_rt_vlist_set_selected(list : Int32, row_key : String) -> Int32 {
  driver.nb_rt_vlist_set_selected(list, row_key)
}

///|
#export_name("nb_rt_vlist_set_synthetic_count")
pub fn nb_rt_vlist_set_synthetic_count(list : Int32, count : Int32) -> Int32 {
  driver.nb_rt_vlist_set_synthetic_count(list, count)
}

///|
#export_name("smoke_set_frozen")
pub fn smoke_set_frozen(on : Bool) -> Unit {
  forms.frozen = on
}
