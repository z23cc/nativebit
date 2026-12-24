///|
#derive(Eq, Debug)
pub(all) enum ClipboardResult {
  Done
  Denied
  Unavailable
}

///|
/// Optional frame work attached by the application. It runs on the driver
/// thread and can stop a batch by returning false.
pub(open) trait FrameWorkPort {
  fn ready(Self, UInt64, Bool) -> Bool
  fn deadline(Self) -> UInt64?
  fn before_frame(Self, UInt64, Bool) -> Bool
  fn after_layout(Self, @engine.Scene) -> Unit
  fn flush_commands(Self) -> Bool
}

///|
pub fn SceneDriver::install_frame_work(
  self : SceneDriver,
  work : &FrameWorkPort,
) -> Bool {
  guard self.frame_work is None && !self.root_scope.is_disposed() else {
    return false
  }
  self.frame_work = Some(work)
  self.root_scope.on_cleanup(() => self.frame_work = None)
  true
}

///|
pub fn SceneDriver::set_frame_time(self : SceneDriver, now_ms : UInt64) -> Unit {
  self.frame_ns = now_ms * 1_000_000UL
}

///|
/// The same clock from a host that keeps nanoseconds. Frame tasks still read
/// whole milliseconds; discrete-wheel inertia reads the clock as given.
pub fn SceneDriver::set_frame_time_ns(
  self : SceneDriver,
  now_ns : UInt64,
) -> Unit {
  self.frame_ns = now_ns
}

///|
/// The host frame clock, in the milliseconds that `set_frame_time` takes.
pub fn SceneDriver::frame_ms(self : SceneDriver) -> UInt64 {
  self.frame_ns / 1_000_000UL
}

///|
/// `false` is the window being shown: it repaints even with no hide before it,
/// as a Windows restore reports.
///
/// A hidden window never holds a frame in flight: hiding retires one
/// (`retire_in_flight`), so nothing waits on a `Retry` resend that a hidden
/// window would never get, and showing it again stages a whole new frame.
pub fn SceneDriver::set_occluded(self : SceneDriver, occluded : Bool) -> Unit {
  if !occluded {
    self.exposed()
  }
  self.occluded = occluded
  if occluded {
    if self.pictures is Some(b) {
      for w in b.works {
        (w.suspend)()
      }
    }
    if self.watch is Some(w) {
      w.suspend()
    }
    self.retire_in_flight() |> ignore
    self.end_exits()
  }
}

///|
/// Whether the host reported the window hidden. A hidden window is sent no
/// packet and holds none in flight until it is shown again.
pub fn SceneDriver::is_occluded(self : SceneDriver) -> Bool {
  self.occluded
}

///|
/// Bounds the host wait using the same monotonic milliseconds as set_frame_time.
/// A negative current wait means there is no other deadline.
pub fn SceneDriver::work_wait_ms(
  self : SceneDriver,
  now_ms : UInt64,
  current : Int32,
) -> Int32 {
  guard self.has_live_root() else { return current }
  let work = match self.frame_work {
    Some(work) => work.deadline()
    None => None
  }
  let timer = match self.watch {
    Some(w) if !self.paused() => w.deadline()
    _ => None
  }
  let deadline = match (work, timer) {
    (Some(a), Some(b)) => a.min(b)
    (Some(at), None) | (None, Some(at)) => at
    (None, None) => return current
  }
  let delay = if deadline > now_ms { deadline - now_ms } else { 0UL }
  let bounded = delay.min(2_147_483_647UL).to_int()
  if current < 0 {
    bounded
  } else {
    current.min(bounded)
  }
}

///|
fn SceneDriver::frame_work_ready(self : SceneDriver) -> Bool {
  self.frame_work is Some(work) &&
  !self.root_scope.is_disposed() &&
  work.ready(self.frame_ms(), self.paused())
}

///|
fn SceneDriver::run_frame_work(self : SceneDriver) -> Bool {
  match self.frame_work {
    Some(work) =>
      !self.root_scope.is_disposed() &&
      work.before_frame(self.frame_ms(), self.paused())
    None => true
  }
}

///|
/// Drives commands from an input boundary, including browser user activation.
/// Streams, frame tasks and post-layout work stay at the render boundary, so
/// a stream posted from an input callback is delivered in the next frame.
pub fn SceneDriver::flush_commands(self : SceneDriver) -> Bool {
  match self.frame_work {
    Some(work) if self.phase is Idle =>
      !self.root_scope.is_disposed() && work.flush_commands()
    _ => true
  }
}

///|
pub fn SceneDriver::set_clipboard_writer(
  self : SceneDriver,
  writer : ((String, (ClipboardResult) -> Unit) -> Unit)?,
) -> Unit {
  self.clipboard_writer = writer
}

///|
pub fn SceneDriver::request_copy(
  self : SceneDriver,
  text : String,
  done : (ClipboardResult) -> Unit,
) -> Unit {
  match self.clipboard_writer {
    Some(write) => write(text, done)
    None => done(Unavailable)
  }
}

///|
/// Checks lexical ownership, including the driver's own root scope.
pub fn SceneDriver::owns_scope(self : SceneDriver, scope : Scope) -> Bool {
  self.root_scope.owns(scope)
}

///|
fn SceneDriver::has_live_root(self : SceneDriver) -> Bool {
  self.root is Some(_) && !self.root_scope.is_disposed()
}
