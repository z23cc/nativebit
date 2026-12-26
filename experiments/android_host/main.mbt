///|
priv struct App {
  driver : @signal.SceneDriver
  mut layout : @engine.LayoutStyle
  mut page : @signal.NodeHandle?
  mut note_layout : @engine.LayoutStyle
  mut note : @signal.NodeHandle?
  mut count : @signal.Signal[Int32]?
}

///|
priv struct Session {
  app : App
  window : @android.Window
}

///|
/// All entry points run on the render worker, including shutdown.
let sessions : Map[Int32, Session] = Map([])

///|
#export_name("nb_ui_create")
pub fn create(id : Int32) -> Int32 {
  guard id != 0 && !sessions.contains(id) else { return 6 }
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let app : App = {
    driver,
    layout: @engine.LayoutStyle::default(),
    page: None,
    note_layout: @engine.LayoutStyle::default(),
    note: None,
    count: None,
  }
  let runtime = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="daily@1", platform="android"),
  )
  guard runtime.load_static(app) == 0 else { return 6 }
  guard @android.Window::new(id, runtime) is Some(window) else { return 6 }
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
  let wide = width - left - right > height - top - bottom
  let short = wide && Float::from_int(height - top - bottom) / scale < 300.0
  let margin : Float = if short { 4.0 } else if wide { 12.0 } else { 18.0 }
  s.app.note_layout = {
    ..@engine.LayoutStyle::default(),
    direction: if short {
      Row
    } else {
      Column
    },
    align_items: if short {
      Center
    } else {
      Stretch
    },
    gap: 6.0,
    flex_shrink: 0.0,
  }
  if s.app.note is Some(note) {
    note.write_layout(s.app.note_layout) |> ignore
  }
  s.app.layout = {
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0,
    direction: if wide {
      Row
    } else {
      Column
    },
    gap: 16.0,
    pad_l: Float::from_int(left) / scale + margin,
    pad_r: Float::from_int(right) / scale + margin,
    pad_t: Float::from_int(top) / scale + margin,
    pad_b: Float::from_int(bottom) / scale + margin,
  }
  if s.app.page is Some(page) {
    page.write_layout(s.app.layout) |> ignore
  }
  s.window.viewport(width, height, scale, epoch)
  0
}

///|
#export_name("nb_ui_event")
pub fn event(id : Int32, kind : Int32) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  match kind {
    1 => s.window.expose(false)
    2 => s.window.expose(true)
    3 =>
      if s.app.count is Some(counter) {
        counter.set(counter.get() + 1)
      } else {
        return 6
      }
    4 => s.app.driver.cancel_pointer_capture() |> ignore
    5 =>
      s.app.driver.push_ime_unmark(session=s.app.driver.ime_session()) |> ignore
    _ => return 6
  }
  0
}

///|
#export_name("nb_ui_step")
pub fn step(id : Int32, generation : UInt32, nanos : UInt64) -> Int32 {
  guard sessions.get(id) is Some(s) else { return 6 }
  s.window.step(generation, nanos)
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
impl @runtime_abi.BundlePort for App with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispatch(_, _, _, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for App with fn close(_) {
  0
}
