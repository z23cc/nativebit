///|
/// The browser can arm a timer from this delay after an idle step.
pub fn SignalWebDriver::wait_ms(
  self : SignalWebDriver,
  now_ms : UInt64,
) -> Int32 {
  self.driver().set_frame_time(now_ms)
  if self.needs_frame() {
    0
  } else {
    self.driver().work_wait_ms(now_ms, -1)
  }
}

///|
pub fn SignalWebDriver::set_occluded(
  self : SignalWebDriver,
  hidden : Bool,
) -> Unit {
  self.driver().set_occluded(hidden)
}
