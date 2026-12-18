///|
#derive(Eq, Debug)
pub(all) struct AppendChunk {
  epoch : UInt64
  seq : UInt64
  text : String
  reset : Bool
  missing_before : Bool
}

///|
/// One reliable chunk mailbox per append binding. A gap is reported to both
/// the producer and consumer. The producer can retry after Backpressured.
pub struct AppendStream {
  priv work : FrameWork
  priv owner : @signal.Scope
  priv lifetime : @signal.Scope
  priv mut epoch : UInt64?
  priv mut canceled_through : UInt64?
  priv mut delivered_epoch : UInt64?
  priv mut accepted : UInt64
  priv mut pending : AppendChunk?
}

///|
pub fn FrameWork::bind_append(
  self : FrameWork,
  owner : @signal.Scope,
  receive : (AppendChunk) -> Unit,
) -> AppendStream? {
  guard self.driver.owns_scope(owner) else { return None }
  let lifetime = owner.child()
  let stream : AppendStream = {
    work: self,
    owner,
    lifetime,
    epoch: None,
    canceled_through: None,
    delivered_epoch: None,
    accepted: 0UL,
    pending: None,
  }
  register_source(self.streams, lifetime, {
    ready: _ => stream.pending is Some(_),
    deadline: () => None,
    run: _ => {
      if self.driver.owns_scope(lifetime) && stream.pending is Some(chunk) {
        stream.pending = None
        stream.delivered_epoch = Some(chunk.epoch)
        receive(chunk)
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
/// Posts data on the driver thread. Gap(expected) means the chunk was
/// queued with missing_before set. A higher epoch replaces queued old data.
pub fn AppendStream::post(
  self : AppendStream,
  epoch : UInt64,
  seq : UInt64,
  text : String,
) -> CommandResult {
  guard self.work.driver.owns_scope(self.lifetime) &&
    seq > 0UL &&
    !(self.canceled_through is Some(canceled) && epoch <= canceled) &&
    !(self.epoch is Some(old) && epoch < old) else {
    return Dropped
  }
  if self.epoch != Some(epoch) {
    self.epoch = Some(epoch)
    self.accepted = 0UL
    self.pending = None
  }
  guard seq > self.accepted else { return Dropped }
  guard self.pending is None else { return Backpressured }
  let expected = self.accepted + 1UL
  let missing_before = seq != expected
  self.pending = Some({
    epoch,
    seq,
    text,
    missing_before,
    reset: self.delivered_epoch is Some(old) && old != epoch,
  })
  self.accepted = seq
  if missing_before {
    Gap(expected)
  } else {
    Done
  }
}

///|
pub fn AppendStream::cancel(self : AppendStream, through : UInt64) -> Unit {
  self.canceled_through = Some(
    self.canceled_through.unwrap_or(0UL).max(through),
  )
  if self.pending is Some(chunk) && chunk.epoch <= through {
    self.pending = None
  }
}

///|
pub fn AppendStream::close(self : AppendStream) -> Unit {
  self.lifetime.dispose()
}
