///|
pub(all) struct ScreenPort {
  watch : (Int64, UInt32) -> ScreenSession?
}

///|
pub(all) struct ScreenSession {
  pick : (Int32, Int32, Bool) -> Unit
  stop : () -> Unit
  changed : () -> Bool
  read : (Int32) -> Int32
  source : (Int32, Int32) -> FrameSource
  close : () -> Unit
}

///|
struct Screen(Camera)

///|
pub fn Screen::state(self : Screen) -> CameraState {
  self.0.state()
}

///|
pub fn Screen::frames(self : Screen) -> FrameSource? {
  self.0.frames()
}

///|
pub fn Screen::stop(self : Screen) -> Unit {
  self.0.stop()
}

///|
/// Call from a user gesture. Every request requires a new system selection.
pub fn Screen::pick(
  self : Screen,
  longest_side~ : Int32 = 1920,
  fps~ : Int32 = 30,
  cursor~ : Bool = true,
) -> Unit {
  self.0.request("", longest_side, longest_side, fps, cursor)
}

///|
/// Share camera validation, polling, resize and scope cleanup. A screen has
/// no device list and its only per-request flag controls the pointer.
pub fn SceneDriver::watch_screen(
  d : SceneDriver,
  sc : Scope,
  port : ScreenPort,
) -> Screen {
  Screen(
    d.watch_camera(sc, {
      watch: (app, win) => {
        guard (port.watch)(app, win) is Some(s) else { return None }
        Some({
          open: (_, side, _, rate, cursor) => (s.pick)(side, rate, cursor),
          stop: s.stop,
          changed: s.changed,
          read: i => if i == 4 { 0 } else { (s.read)(i) },
          text: _ => "",
          source: s.source,
          close: s.close,
        })
      },
    }),
  )
}
