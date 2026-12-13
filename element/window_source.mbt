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
  priv mut poll : ((S) -> SourcePoll[M])?
}

///|
pub fn[S, M] WindowSource::new(
  poll : (S) -> SourcePoll[M],
) -> WindowSource[S, M] {
  { poll: Some(poll), }
}

///|
/// Cap an indefinite or longer OS wait without delaying input or frame deadlines.
pub fn[S, M] WindowSource::cap_wait_ms(
  self : WindowSource[S, M],
  wait_ms : Int32,
) -> Int32 {
  if self.poll is Some(_) && (wait_ms < 0 || wait_ms > 16) {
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
  guard self.poll is Some(poll) else { return false }
  guard !rt.is_disposed() else {
    self.poll = None
    return false
  }
  let event = poll(rt.state())
  guard !rt.is_disposed() else {
    self.poll = None
    return false
  }
  match event {
    Waiting => false
    Finished => {
      self.poll = None
      false
    }
    Message(msg) => {
      rt.dispatch_msg(msg)
      true
    }
  }
}
