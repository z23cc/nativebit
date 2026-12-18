///|
pub struct ScopedStreams[H, T, P, E] {
  priv lifetime : @signal.Scope
  priv group : @streams.StreamGroup[H, T, P, E]
  priv mail : Map[Int32, Unit]
}

///|
/// Opens a group of streams owned by a scope. Receive runs after polling,
/// and disposing the binding from receive stops the current frame batch.
pub fn[H, T, P, E] FrameWork::streams(
  self : FrameWork,
  owner : @signal.Scope,
  capacity : Int32,
  release : (H) -> Unit,
  receive : (Int32, @streams.Update[T, P, E]) -> Unit,
) -> ScopedStreams[H, T, P, E]? {
  guard self.driver.owns_scope(owner) else { return None }
  let lifetime = owner.child()
  let streams : ScopedStreams[H, T, P, E] = {
    lifetime,
    group: @streams.StreamGroup::new(capacity, release),
    mail: {},
  }
  register_source(self.streams, lifetime, {
    ready: _ => !streams.mail.is_empty(),
    deadline: () => None,
    run: _ => {
      for _ in 0..<streams.mail.length() {
        guard self.driver.owns_scope(lifetime) &&
          streams.group.poll() is Some((ticket, update)) else {
          break
        }
        streams.mail.remove(ticket)
        if self.driver.owns_scope(lifetime) {
          receive(ticket, update)
        }
        guard self.driver.owns_scope(lifetime) else { return false }
      }
      true
    },
  })
  lifetime.on_cleanup(() => {
    streams.mail.clear()
    streams.group.dispose()
  })
  Some(streams)
}

///|
pub fn[H, T, P, E] ScopedStreams::start(
  self : ScopedStreams[H, T, P, E],
  ticket : Int32,
  open : () -> H,
  after~ : UInt64 = 0UL,
) -> Bool {
  !self.lifetime.is_disposed() && self.group.start(ticket, open, after~)
}

///|
/// Posts a decoded host update on the driver thread.
pub fn[H, T, P, E] ScopedStreams::post(
  self : ScopedStreams[H, T, P, E],
  ticket : Int32,
  update : @streams.Update[T, P, E],
) -> @streams.PostResult {
  guard !self.lifetime.is_disposed() else { return Dropped }
  let result = self.group.post(ticket, update)
  if result is Accepted {
    self.mail[ticket] = ()
  }
  result
}

///|
pub fn[H, T, P, E] ScopedStreams::cancel(
  self : ScopedStreams[H, T, P, E],
  ticket : Int32,
) -> Bool {
  self.mail.remove(ticket)
  self.group.cancel(ticket)
}

///|
pub fn[H, T, P, E] ScopedStreams::close(
  self : ScopedStreams[H, T, P, E],
) -> Unit {
  self.lifetime.dispose()
}
