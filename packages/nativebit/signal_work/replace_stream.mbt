///|
priv struct ReplaceSlot {
  epoch : UInt64
  seq : UInt64
  text : String
}

///|
/// A latest-wins stream: only the newest admitted payload since the last
/// frame reaches the consumer.
pub struct ReplaceStream {
  priv work : FrameWork
  priv lifetime : @signal.Scope
  priv sid : UInt32
  priv mut pending : ReplaceSlot?
}

///|
/// Binds a replace stream to `sid` until `owner` or `close` ends it. `None`
/// for a scope this driver does not own or a sid that is already bound.
pub fn FrameWork::bind_replace(
  self : FrameWork,
  owner : @signal.Scope,
  sid : UInt32,
  receive : (String) -> Unit,
) -> ReplaceStream? {
  guard self.driver.owns_scope(owner) && !self.bound.contains(sid) else {
    return None
  }
  let lifetime = owner.child()
  let stream : ReplaceStream = { work: self, lifetime, sid, pending: None, }
  self.bind_sid(lifetime, sid, Replace, {
    binding: Replace(stream),
    ready: () => stream.pending is Some(_),
    run: () => {
      guard self.driver.owns_scope(lifetime) && stream.pending is Some(slot) else {
        return true
      }
      stream.pending = None
      if self.gate.admit_drain(sid, slot.epoch, slot.seq - 1UL) is Accept(_, _) {
        receive(slot.text)
        self.driver.owns_scope(lifetime)
      } else {
        true
      }
    },
  })
  lifetime.on_cleanup(() => stream.pending = None)
  Some(stream)
}

///|
/// Posts a one-based sequence on the driver thread. Done means the payload is
/// now the one the next frame delivers; an older or equal one is Dropped.
pub fn ReplaceStream::post(
  self : ReplaceStream,
  epoch : UInt64,
  seq : UInt64,
  text : String,
) -> CommandResult {
  guard self.work.driver.owns_scope(self.lifetime) &&
    seq > 0UL &&
    self.work.gate.pre_admit(self.sid, epoch, seq - 1UL) is Accept(_, _) else {
    return Dropped
  }
  if self.pending is Some(old) {
    self.work.gate.record_replace_drop(self.sid)
    guard epoch > old.epoch || (epoch == old.epoch && seq > old.seq) else {
      return Dropped
    }
  }
  self.pending = Some({ epoch, seq, text, })
  Done
}

///|
pub fn ReplaceStream::cancel(self : ReplaceStream, through : UInt64) -> Unit {
  // A closed binding's sid may already belong to a newer binding.
  guard self.work.driver.owns_scope(self.lifetime) else { return }
  self.work.gate.cancel(self.sid, through)
  if self.pending is Some(slot) && slot.epoch <= through {
    self.pending = None
    self.work.gate.record_canceled_drops(self.sid, 1UL)
  }
}

///|
pub fn ReplaceStream::close(self : ReplaceStream) -> Unit {
  self.lifetime.dispose()
}
