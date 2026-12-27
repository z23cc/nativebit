///|
priv struct Session {
  app : @daily.App
  window : @android.Window
}

///|
/// All entry points run on the render worker, including shutdown.
let sessions : Map[Int32, Session] = Map([])

///|
#export_name("nb_ui_create")
pub fn create(id : Int32) -> Int32 {
  guard id != 0 && !sessions.contains(id) else { return 6 }
  guard @daily.load() is Some((app, runtime)) else { return 6 }
  guard @android.Window::new(id, runtime, scroll_view=() => app.scroll_view())
    is Some(window) else {
    return 6
  }
  sessions[id] = { app, window, }
  0
}

///|
#export_name("nb_ui_view")
pub fn view(
  id : Int32,
  width : Int32,
  height : Int32,
  scale : Float,
  left : Int32,
  top : Int32,
  right : Int32,
  bottom : Int32,
  epoch : UInt32,
) -> Int32 {
  guard sessions.get(id) is Some(s) && width > 0 && height > 0 && scale > 0.0 else {
    return 6
  }
  s.app.insets(width_px=width, scale, left, top, right, bottom)
  s.window.viewport(width, height, scale, epoch)
  0
}

///|
#export_name("nb_ui_touch")
pub fn touch(
  id : Int32,
  kind : Int32,
  seq : UInt32,
  ns : UInt64,
  x : Float,
  y : Float,
  dx : Float,
  dy : Float,
) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  let result = s.window.touch(kind, seq, ns, x, y, dx, dy)
  s.window.sync_editor(false, kind == 2, x, y)
  result
}

///|
#export_name("nb_ui_scroll")
pub fn scroll(id : Int32, delta_pt : Float) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  if s.app.scroll(delta_pt) {
    0
  } else {
    6
  }
}

///|
#export_name("nb_ui_ax_action")
pub fn ax_action(
  id : Int32,
  rev : UInt32,
  packed : UInt64,
  kind : Int32,
  value : String,
  start : Int32,
  end : Int32,
) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  s.window.ax_action(rev, packed, kind, value, start, end)
}

///|
#export_name("nb_ui_event")
pub fn event(id : Int32, kind : Int32) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  match kind {
    1 => s.window.expose(false)
    2 => s.window.expose(true)
    3 => if !s.app.increment() { return 6 }
    4 => s.app.driver().cancel_pointer_capture() |> ignore
    5 =>
      s.app.driver().push_ime_unmark(session=s.app.driver().ime_session())
      |> ignore
    10 | 11 => s.window.accessibility(kind == 10)
    _ => return 6
  }
  s.window.sync_editor(false, false, 0, 0)
  0
}

///|
#export_name("nb_ui_step")
pub fn step(id : Int32, generation : UInt32, nanos : UInt64) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  let code = s.window.step(generation, nanos)
  s.window.sync_editor(code == 0, false, 0, 0)
  code
}

///|
#export_name("nb_ui_wait")
pub fn wait(id : Int32) -> Int32 {
  guard sessions.get(id) is Some(s) else { return -1 }
  s.window.wait_ms()
}

///|
#export_name("nb_ui_close")
pub fn close(id : Int32) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  sessions.remove(id)
  s.window.close()
}

///|
#export_name("nb_ui_edit")
pub fn edit(
  id : Int32,
  session : UInt32,
  text : String,
  start : Int32,
  end : Int32,
  from : Int32,
  to : Int32,
  replace_start : Int32,
  replace_end : Int32,
) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  s.window.edit(session, text, start, end, from, to, replace_start, replace_end)
}
