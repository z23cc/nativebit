///|
/// Waiting leaves the window clean. Finished detaches the source permanently.
pub(all) enum SourcePoll[M] {
  Waiting
  Message(M)
  Finished
}

///|
/// A single window's nonblocking inbox. Only the UI thread calls poll.
/// The owner must dispose external resources when the window exits early.
pub struct WindowSource[S, M] {
  priv mut callbacks : ((S) -> SourcePoll[M], () -> Bool)?
}

///|
/// An optional demand check disables timer wakes between jobs. The source
/// still runs after OS input, so it can start work on a click or a drop.
pub fn[S, M] WindowSource::new(
  poll : (S) -> SourcePoll[M],
  active~ : () -> Bool = () => true,
) -> WindowSource[S, M] {
  { callbacks: Some((poll, active)), }
}

///|
/// Cap an indefinite or longer OS wait without delaying input or frame deadlines.
pub fn[S, M] WindowSource::cap_wait_ms(
  self : WindowSource[S, M],
  wait_ms : Int32,
) -> Int32 {
  if self.callbacks is Some((_, active)) &&
    (wait_ms < 0 || wait_ms > 16) &&
    active() {
    16
  } else {
    wait_ms
  }
}

///|
/// Poll once after queued input. Only a delivered message requests a frame.
pub fn[S, M] WindowSource::pump(
  self : WindowSource[S, M],
  rt : Runtime[S, M],
) -> Bool {
  guard self.callbacks is Some((poll, _)) else { return false }
  guard !rt.is_disposed() else {
    self.callbacks = None
    return false
  }
  let event = poll(rt.state())
  guard !rt.is_disposed() else {
    self.callbacks = None
    return false
  }
  match event {
    Waiting => false
    Finished => {
      self.callbacks = None
      false
    }
    Message(msg) => {
      rt.dispatch_msg(msg)
      true
    }
  }
}
