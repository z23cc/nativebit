///|
let entry : @web_signal.SignalWebExtEntry[@wb_app.Workbench] = @web_signal.SignalWebExtEntry::new(
  wb => wb.host(),
  wb => wb.ext(),
)

///|
// beforeStep runs before init as well as before each subsequent frame.
let motion_preference : Ref[Bool] = Ref(false)

///|
#export_name("nb_wb_set_reduced_motion")
pub fn nb_wb_set_reduced_motion(reduced : Int32) -> Unit {
  motion_preference.val = reduced != 0
  if entry.entry().app() is Some(wb) {
    wb.ext().set_reduced_motion(motion_preference.val)
  }
}

///|
#export_name("nb_wb_reduced_motion")
pub fn nb_wb_reduced_motion() -> Int32 {
  guard entry.entry().app() is Some(wb) else { return 0 }
  wb.ext().reduced_motion().to_int()
}

///|
/// Debug stats `5` composing, `6` dark, `7` palette open and `8` list scroll x10 as of the last
/// accepted frame, with that frame's count: the Elm entry changed its state and drew it in the
/// same step, so a page that sees a stat change can rely on the frame (and its AX tree) showing it.
let presented : FixedArray[Int32] = [0, 0, 0, 0, -1]

///|
fn snapshot_presented() -> Unit {
  guard entry.entry().app() is Some(wb) else { return }
  let frames = entry.stat(0)
  guard frames != presented[4] else { return }
  presented[4] = frames
  presented[0] = entry.stat(5)
  presented[1] = wb.dark().to_int()
  presented[2] = wb.palette_open().to_int()
  let scene = wb.driver().scene()
  let list = if wb.var_vl_mode() {
    @wb_app.wb_var_vl_key
  } else {
    @wb_app.wb_vl_key
  }
  presented[3] = match scene.scroll_offset_d(scene.find_by_key(list)) {
    Some((_, y)) => (y * 10.0).to_int()
    None => 0
  }
}

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  entry.entry().protocol_version(index)
}

///|
#export_name("nb_wb_init")
pub fn nb_wb_init(
  vw : Float,
  vh : Float,
  dpr : Float,
  primary_mod : Int32,
  shell_caps : Int32,
  demo_surface_id : Int32,
  demo_surface_gen : Int32,
) -> Int32 {
  let surface : @engine.SurfaceRef = if demo_surface_id > 0 {
    {
      id: demo_surface_id.reinterpret_as_uint(),
      gen: demo_surface_gen.reinterpret_as_uint(),
    }
  } else {
    @engine.SurfaceRef::invalid()
  }
  presented[4] = -1
  let rc = entry.init(vw, vh, dpr, primary_mod, shell_caps, () => {
    let wb = @wb_app.Workbench::load(
      platform="web",
      width=vw,
      height=vh,
      safe_left=0.0,
      unified_titlebar=false,
      primary_mod=primary_mod.reinterpret_as_uint(),
      surface~,
    )
    wb.ext().set_reduced_motion(motion_preference.val)
    wb
  })
  snapshot_presented()
  rc
}

///|
#export_name("nb_wb_sync_input")
pub fn nb_wb_sync_input(now_ms : Double) -> Int32 {
  entry.entry().sync_input(now_ms)
}

///|
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  let rc = entry.step(now_ms, vw, vh, dpr)
  snapshot_presented()
  rc
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  entry.needs_frame()
}

///|
#export_name("nb_wb_input_settled")
pub fn nb_wb_input_settled() -> Int32 {
  entry.entry().input_settled()
}

///|
#export_name("nb_wb_dispose")
pub fn nb_wb_dispose() -> Int32 {
  entry.dispose()
}

///|
#export_name("nb_wb_push_window_focus")
pub fn nb_wb_push_window_focus(focused : Int32) -> Unit {
  entry.entry().push_window_focus(focused != 0)
}

///|
#export_name("nb_wb_push_pointer")
pub fn nb_wb_push_pointer(
  x : Float,
  y : Float,
  phase : Int32,
  button : Int32,
  mods : Int32,
  seq : Int32,
) -> Unit {
  entry.entry().push_pointer(x, y, phase, button, mods, seq)
}

///|
#export_name("nb_wb_push_scroll")
pub fn nb_wb_push_scroll(
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
  precise : Int32,
  phase : Int32,
  momentum : Int32,
  mods : Int32,
) -> Unit {
  entry.entry().push_scroll(x, y, dx, dy, precise, phase, momentum, mods)
}

///|
#export_name("nb_wb_push_key")
pub fn nb_wb_push_key(
  vk : Int32,
  mods : Int32,
  phase : Int32,
  composing : Int32,
  unmod_text : String,
  insert_text : String,
  id_lo : Int32,
  id_hi : Int32,
) -> Int32 {
  entry
  .entry()
  .push_key(vk, mods, phase, composing, unmod_text, insert_text, id_lo, id_hi)
}

///|
#export_name("nb_wb_push_ime_marked")
pub fn nb_wb_push_ime_marked(
  text : String,
  sel_start : Int32,
  sel_len : Int32,
  clause_start : Int32,
  clause_len : Int32,
  clause_style : Int32,
) -> Unit {
  entry
  .entry()
  .push_ime_marked(
    text, sel_start, sel_len, clause_start, clause_len, clause_style,
  )
}

///|
#export_name("nb_wb_push_ime_commit")
pub fn nb_wb_push_ime_commit(text : String) -> Unit {
  entry.entry().push_ime_commit(text)
}

///|
#export_name("nb_wb_push_ime_unmark")
pub fn nb_wb_push_ime_unmark() -> Unit {
  entry.entry().push_ime_unmark()
}

///|
#export_name("nb_wb_push_paste")
pub fn nb_wb_push_paste(text : String) -> Unit {
  entry.entry().push_paste(text)
}

///|
#export_name("nb_wb_push_clip")
pub fn nb_wb_push_clip(text : String, html : String, bare : Int32) -> Unit {
  entry.entry().push_paste(text, html~, bare=bare != 0)
}

///|
#export_name("nb_wb_takes_html")
pub fn nb_wb_takes_html() -> Int32 {
  entry.entry().takes_html().to_int()
}

///|
#export_name("nb_wb_push_ax_action")
pub fn nb_wb_push_ax_action(
  action_kind : Int32,
  ax_rev : Int32,
  id_lo : Int32,
  id_hi : Int32,
  value : String,
) -> Unit {
  entry.entry().push_ax_action(action_kind, ax_rev, id_lo, id_hi, value)
}

///|
#export_name("nb_wb_finish_copy")
pub fn nb_wb_finish_copy(
  lo : Int32,
  hi : Int32,
  code : Int32,
  generation : Int32,
) -> Unit {
  entry.entry().finish_copy(lo, hi, code, generation)
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  entry.entry().font_ready()
}

///|
#export_name("nb_wb_surface_dirty")
pub fn nb_wb_surface_dirty() -> Unit {
  entry.surface_dirty()
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  match kind {
    5 | 6 | 7 | 8 => presented[kind - 5]
    _ => entry.stat(kind)
  }
}

///|
#export_name("nb_wb_debug_last_clipboard")
pub fn nb_wb_debug_last_clipboard() -> String {
  entry.last_clipboard()
}

///|
#export_name("nb_wb_run_script")
pub fn nb_wb_run_script(name : String) -> String {
  "disabled in browser production bundle (\{name}); run via apps/workbench_app tests"
}
