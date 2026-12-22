///|
let stale_form_status = "{\"error\":-1}"

///|
pub fn SignalWebDriver::nb_rt_bind_field(
  self : SignalWebDriver,
  scope : Int32,
  parent : Int32,
  form : Int32,
  pointer : String,
  widget : Int32,
) -> Int32 {
  self.host.nb_rt_bind_field(scope, parent, form, pointer, widget)
}

///|
pub fn SignalWebDriver::nb_rt_bind_focus_scope(
  self : SignalWebDriver,
  scope : Int32,
  node : Int32,
  flags : Int32,
) -> Int32 {
  self.host.nb_rt_bind_focus_scope(scope, node, flags)
}

///|
pub fn SignalWebDriver::nb_rt_bind_keymap(
  self : SignalWebDriver,
  scope : Int32,
  node : Int32,
  table : Int32,
) -> Int32 {
  self.host.nb_rt_bind_keymap(scope, node, table)
}

///|
pub fn SignalWebDriver::nb_rt_bind_secret_field(
  self : SignalWebDriver,
  scope : Int32,
  parent : Int32,
  form : Int32,
  pointer : String,
) -> Int32 {
  self.host.nb_rt_bind_secret_field(scope, parent, form, pointer)
}

///|
pub fn SignalWebDriver::nb_rt_close_form(
  self : SignalWebDriver,
  form : Int32,
) -> Int32 {
  let rc = self.host.nb_rt_close_form(form)
  if rc == 0 {
    self.form_statuses.remove(form)
  }
  rc
}

///|
pub fn SignalWebDriver::nb_rt_create_box(
  self : SignalWebDriver,
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  style_id : Int32,
) -> Int32 {
  self.host.nb_rt_create_box(scope, parent, key_lo, key_hi, style_id)
}

///|
pub fn SignalWebDriver::nb_rt_create_text(
  self : SignalWebDriver,
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  text : String,
  style_id : Int32,
) -> Int32 {
  self.host.nb_rt_create_text(scope, parent, key_lo, key_hi, text, style_id)
}

///|
pub fn SignalWebDriver::nb_rt_form_status_json(
  self : SignalWebDriver,
  form : Int32,
) -> String {
  let status = self.host.nb_rt_form_status_json(form)
  if !status.has_prefix("{\"error\":") {
    self.form_statuses[form] = status
  }
  status
}

///|
pub fn SignalWebDriver::nb_rt_mount_vlist(
  self : SignalWebDriver,
  scope : Int32,
  parent : Int32,
  key_lo : Int32,
  key_hi : Int32,
  template_id : String,
  viewport_h : Double,
) -> Int32 {
  self.host.nb_rt_mount_vlist(
    scope, parent, key_lo, key_hi, template_id, viewport_h,
  )
}

///|
pub fn SignalWebDriver::nb_rt_open_form(
  self : SignalWebDriver,
  op_name : String,
  base_revision : String,
  seed_json : String,
) -> Int32 {
  self.host.nb_rt_open_form(op_name, base_revision, seed_json)
}

///|
pub fn SignalWebDriver::nb_rt_register_action(
  self : SignalWebDriver,
  scope : Int32,
  node : Int32,
  name : String,
) -> Int32 {
  self.host.nb_rt_register_action(scope, node, name)
}

///|
pub fn SignalWebDriver::nb_rt_resolve_conflict(
  self : SignalWebDriver,
  form : Int32,
  action : Int32,
) -> Int32 {
  self.host.nb_rt_resolve_conflict(form, action)
}

///|
pub fn SignalWebDriver::nb_rt_resolve_frozen(
  self : SignalWebDriver,
  intent : Int32,
  action : Int32,
) -> Int32 {
  self.host.nb_rt_resolve_frozen(intent, action)
}

///|
pub fn SignalWebDriver::nb_rt_scope_child(
  self : SignalWebDriver,
  parent_scope : Int32,
) -> Int32 {
  self.host.nb_rt_scope_child(parent_scope)
}

///|
pub fn SignalWebDriver::nb_rt_scope_dispose(
  self : SignalWebDriver,
  scope : Int32,
) -> Int32 {
  self.host.nb_rt_scope_dispose(scope)
}

///|
pub fn SignalWebDriver::nb_rt_set_style(
  self : SignalWebDriver,
  node : Int32,
  style_id : Int32,
) -> Int32 {
  self.host.nb_rt_set_style(node, style_id)
}

///|
pub fn SignalWebDriver::nb_rt_set_text(
  self : SignalWebDriver,
  node : Int32,
  text : String,
) -> Int32 {
  self.host.nb_rt_set_text(node, text)
}

///|
pub fn SignalWebDriver::nb_rt_set_visible(
  self : SignalWebDriver,
  node : Int32,
  visible : Int32,
) -> Int32 {
  self.host.nb_rt_set_visible(node, visible)
}

///|
pub fn SignalWebDriver::nb_rt_submit_form(
  self : SignalWebDriver,
  form : Int32,
) -> Int32 {
  self.host.nb_rt_submit_form(form)
}

///|
pub fn SignalWebDriver::nb_rt_vlist_set_rows_json(
  self : SignalWebDriver,
  list : Int32,
  rows_json : String,
) -> Int32 {
  self.host.nb_rt_vlist_set_rows_json(list, rows_json)
}

///|
pub fn SignalWebDriver::nb_rt_vlist_set_selected(
  self : SignalWebDriver,
  list : Int32,
  row_key : String,
) -> Int32 {
  self.host.nb_rt_vlist_set_selected(list, row_key)
}

///|
pub fn SignalWebDriver::nb_rt_vlist_set_synthetic_count(
  self : SignalWebDriver,
  list : Int32,
  count : Int32,
) -> Int32 {
  self.host.nb_rt_vlist_set_synthetic_count(list, count)
}
