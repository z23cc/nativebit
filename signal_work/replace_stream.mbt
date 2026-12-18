///|
priv struct ReplaceSlot {
  epoch : UInt64
  seq : UInt64
  text : String
}

///|
/// Each binding owns one entry in its stream gate.
let replace_stream_id : UInt32 = 0U

///|
/// A latest-wins stream: only the newest admitted payload since the last
/// frame reaches the consumer.
pub struct ReplaceStream {
  priv work : FrameWork
  priv lifetime : @signal.Scope
  priv gate : @engine.StreamGate
  priv mut pending : ReplaceSlot?
}

///|
pub fn FrameWork::bind_replace(
  self : FrameWork,
  owner : @signal.Scope,
  receive : (String) -> Unit,
) -> ReplaceStream? {
  guard self.driver.owns_scope(owner) else { return None }
  let lifetime = owner.child()
  let gate = @engine.StreamGate::new()
  gate.open(replace_stream_id, Replace)
  let stream : ReplaceStream = { work: self, lifetime, gate, pending: None, }
  register_source(self.streams, lifetime, {
    ready: _ => stream.pending is Some(_),
    deadline: () => None,
    run: _ => {
      guard self.driver.owns_scope(lifetime) && stream.pending is Some(slot) else {
        return true
      }
      stream.pending = None
      if stream.gate.admit_drain(replace_stream_id, slot.epoch, slot.seq - 1UL)
        is Accept(_, _) {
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
    self.gate.pre_admit(replace_stream_id, epoch, seq - 1UL) is Accept(_, _) else {
    return Dropped
  }
  if self.pending is Some(old) {
    self.gate.record_replace_drop(replace_stream_id)
    guard epoch > old.epoch || (epoch == old.epoch && seq > old.seq) else {
      return Dropped
    }
  }
  self.pending = Some({ epoch, seq, text, })
  Done
}

///|
pub fn ReplaceStream::cancel(self : ReplaceStream, through : UInt64) -> Unit {
  self.gate.cancel(replace_stream_id, through)
  if self.pending is Some(slot) && slot.epoch <= through {
    self.pending = None
    self.gate.record_canceled_drops(replace_stream_id, 1UL)
  }
}

///|
pub fn ReplaceStream::close(self : ReplaceStream) -> Unit {
  self.lifetime.dispose()
}
