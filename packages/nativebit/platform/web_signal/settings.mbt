///|
fn window_op(op : Int32, text : String) -> Int32 = "host" "window_op"

///|
/// Requires connectWindow. Fullscreen requests need user activation and
/// settle asynchronously. Read full_screen again after the host wakes.
pub fn[A] SignalWebEntry::configure(
  self : SignalWebEntry[A],
  option : @signal_desktop.WindowSetting,
) -> Unit raise @signal_desktop.WindowError {
  guard self.web is Some(_) || self.in_init else { raise WindowClosed }
  let ok = match option {
    Title(title) => window_op(2, title)
    FullScreen(on) => window_op(if on { 1 } else { 0 }, "")
    _ => raise Unsupported
  }
  guard ok == 1 else { raise Unsupported }
}

///|
pub fn[A] SignalWebEntry::full_screen(
  self : SignalWebEntry[A],
) -> Bool raise @signal_desktop.WindowError {
  guard self.web is Some(_) || self.in_init else { raise WindowClosed }
  let state = window_op(3, "")
  guard state >= 0 else { raise Unsupported }
  state == 1
}

///|
/// Unknown before the first keyboard event or after the window lost focus.
pub fn[A] SignalWebEntry::caps_lock(self : SignalWebEntry[A]) -> Bool? {
  guard self.web is Some(_) || self.in_init else { return None }
  match window_op(32, "") {
    0 => Some(false)
    1 => Some(true)
    _ => None
  }
}
