///|
using @wb_app {type WorkbenchState, type WorkbenchMsg}

///|
let driver : @web.WebDriver[WorkbenchState, WorkbenchMsg] = @web.WebDriver::new(
  on_viewport=(rt, w_px, h_px, scale) => {
    let state = rt.state()
    if state.w_px != w_px || state.h_px != h_px || state.scale != scale {
      rt.dispatch_msg(SetViewportOnly(w_px, h_px, scale))
    }
  },
  after_input=rt => rt.set_clear_color(rt.state().theme().bg_surface),
)

///|
#export_name("nb_wb_protocol_version")
pub fn nb_wb_protocol_version(index : Int32) -> Int32 {
  @web.protocol_version(index)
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
  driver.init(dpr, primary_mod, shell_caps, scale => {
    let mut state = WorkbenchState::initial(
      w_px=(vw * scale).to_int(),
      h_px=(vh * scale).to_int(),
      scale~,
      safe_left=0.0,
      unified_titlebar=false,
      primary_mod=primary_mod.reinterpret_as_uint(),
    )
    if demo_surface_id > 0 {
      state = {
        ..state,
        surface_shared_ref: {
          id: demo_surface_id.reinterpret_as_uint(),
          gen: demo_surface_gen.reinterpret_as_uint(),
        },
      }
    }
    @element.Runtime::new(
      @wb_app.workbench_app(),
      state,
      vw,
      vh,
      scale,
      clear_color=state.theme().bg_surface,
    )
  })
}

///|
#export_name("nb_wb_sync_input")
pub fn nb_wb_sync_input(now_ms : Double) -> Int32 {
  driver.sync_input(now_ms)
}

///|
#export_name("nb_wb_step")
pub fn nb_wb_step(
  now_ms : Double,
  vw : Float,
  vh : Float,
  dpr : Float,
) -> Int32 {
  driver.step(now_ms, vw, vh, dpr)
}

///|
#export_name("nb_wb_needs_frame")
pub fn nb_wb_needs_frame() -> Int32 {
  driver.needs_frame()
}

///|
#export_name("nb_wb_dispose")
pub fn nb_wb_dispose() -> Int32 {
  driver.dispose()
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
  driver.push_pointer(x, y, phase, button, mods, seq)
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
  driver.push_scroll(x, y, dx, dy, precise, phase, momentum, mods)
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
) -> Unit {
  driver.push_key(vk, mods, phase, composing, unmod_text, insert_text)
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
  driver.push_ime_marked(
    text, sel_start, sel_len, clause_start, clause_len, clause_style,
  )
}

///|
#export_name("nb_wb_push_ime_commit")
pub fn nb_wb_push_ime_commit(text : String) -> Unit {
  driver.push_ime_commit(text)
}

///|
#export_name("nb_wb_push_ime_unmark")
pub fn nb_wb_push_ime_unmark() -> Unit {
  driver.push_ime_unmark()
}

///|
#export_name("nb_wb_push_paste")
pub fn nb_wb_push_paste(text : String) -> Unit {
  driver.push_paste(text)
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
  driver.push_ax_action(action_kind, ax_rev, id_lo, id_hi, value)
}

///|
#export_name("nb_wb_font_ready")
pub fn nb_wb_font_ready() -> Unit {
  driver.font_ready()
}

///|
#export_name("nb_wb_surface_dirty")
pub fn nb_wb_surface_dirty() -> Unit {
  driver.surface_dirty()
}

///|
#export_name("nb_wb_debug_stat")
pub fn nb_wb_debug_stat(kind : Int32) -> Int32 {
  guard driver.runtime() is Some(rt) else { return 0 }
  match kind {
    6 => rt.state().dark.to_int()
    7 => rt.state().palette.open.to_int()
    8 => {
      let scene = rt.scene()
      let list = if rt.state().var_vl_mode {
        @wb_app.wb_var_vl_key
      } else {
        @wb_app.wb_vl_key
      }
      match scene.scroll_offset_d(scene.find_by_key(list)) {
        Some((_, y)) => (y * 10.0).to_int()
        None => 0
      }
    }
    _ => driver.stat(kind)
  }
}

///|
#export_name("nb_wb_debug_last_clipboard")
pub fn nb_wb_debug_last_clipboard() -> String {
  driver.last_clipboard()
}

///|
#export_name("nb_wb_run_script")
pub fn nb_wb_run_script(name : String) -> String {
  "disabled in browser production bundle (\{name}); run via examples/workbench_app tests"
}
