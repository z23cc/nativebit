///|
#derive(Eq, Debug)
pub(all) struct AppendBatch {
  epoch : UInt64
  first_seq : UInt64
  last_seq : UInt64
  text : String
  reset : Bool
  missing_before : Bool
}

///|
priv struct AppendChunk {
  epoch : UInt64
  seq : UInt64
  text : String
}

///|
fn AppendChunk::cost(self : AppendChunk) -> Int64 {
  // Match Elm's UTF-16 payload and 16-byte record charge.
  self.text.length().to_int64() * 2L + 16L
}

///|
pub struct AppendStream {
  priv work : FrameWork
  priv owner : @signal.Scope
  priv lifetime : @signal.Scope
  priv sid : UInt32
  priv mut pending : Array[AppendChunk]
}

///|
/// Caps the queued UTF-16 payload and record bytes across all append bindings.
pub fn FrameWork::set_max_append_pending_bytes(
  self : FrameWork,
  max_bytes : Int32,
) -> Unit {
  if max_bytes >= 0 {
    self.max_append_pending_bytes = max_bytes.to_int64()
  }
}

///|
/// Binds an append stream to `sid` until `owner` or `close` ends it. `None`
/// for a scope this driver does not own or a sid that is already bound.
pub fn FrameWork::bind_append(
  self : FrameWork,
  owner : @signal.Scope,
  sid : UInt32,
  receive : (AppendBatch) -> Unit,
) -> AppendStream? {
  guard self.driver.owns_scope(owner) && !self.bound.contains(sid) else {
    return None
  }
  let lifetime = owner.child()
  let stream : AppendStream = { work: self, owner, lifetime, sid, pending: [], }
  self.bind_sid(lifetime, sid, Append, {
    binding: Append(stream),
    ready: () => !stream.pending.is_empty(),
    run: () => {
      if self.driver.owns_scope(lifetime) && stream.drain() is Some(batch) {
        receive(batch)
        self.driver.owns_scope(lifetime)
      } else {
        true
      }
    },
  })
  lifetime.on_cleanup(() => {
    for chunk in stream.pending {
      self.append_pending_bytes -= chunk.cost()
    }
    stream.pending.clear()
  })
  Some(stream)
}

///|
/// Posts a one-based sequence on the driver thread. Done means the chunk
/// entered the queue. The stream gate commits sequences during drain and reports
/// any gaps to the consumer in missing_before.
pub fn AppendStream::post(
  self : AppendStream,
  epoch : UInt64,
  seq : UInt64,
  text : String,
) -> CommandResult {
  guard self.work.driver.owns_scope(self.lifetime) &&
    seq > 0UL &&
    self.work.gate.pre_admit(self.sid, epoch, seq - 1UL) is Accept(_, _) else {
    return Dropped
  }
  let chunk : AppendChunk = { epoch, seq, text, }
  let cost = chunk.cost()
  guard cost <=
    self.work.max_append_pending_bytes - self.work.append_pending_bytes else {
    return Backpressured
  }
  self.pending.push(chunk)
  self.work.append_pending_bytes += cost
  Done
}

///|
fn AppendStream::drain(self : AppendStream) -> AppendBatch? {
  guard !self.pending.is_empty() else { return None }
  let pending = self.pending
  self.pending = []
  let mut text = StringBuilder()
  let mut epoch = 0UL
  let mut first_seq = 0UL
  let mut last_seq = 0UL
  let mut reset = false
  let mut missing_before = false
  for chunk in pending {
    self.work.append_pending_bytes -= chunk.cost()
    if self.work.gate.admit_drain(self.sid, chunk.epoch, chunk.seq - 1UL)
      is Accept(reset_epoch, missing) {
      if reset_epoch {
        text = StringBuilder()
        reset = true
        missing_before = false
      }
      if first_seq == 0UL || reset_epoch {
        epoch = chunk.epoch
        first_seq = chunk.seq
      }
      last_seq = chunk.seq
      missing_before = missing_before || missing
      text.write_string(chunk.text)
    }
  }
  if first_seq == 0UL {
    None
  } else {
    Some({
      epoch,
      first_seq,
      last_seq,
      text: text.to_string(),
      reset,
      missing_before,
    })
  }
}

///|
pub fn AppendStream::cancel(self : AppendStream, through : UInt64) -> Unit {
  // A closed binding's sid may already belong to a newer binding.
  guard self.work.driver.owns_scope(self.lifetime) else { return }
  self.work.gate.cancel(self.sid, through)
  let kept = []
  for chunk in self.pending {
    if chunk.epoch <= through {
      self.work.append_pending_bytes -= chunk.cost()
    } else {
      kept.push(chunk)
    }
  }
  self.pending = kept
}

///|
pub fn AppendStream::close(self : AppendStream) -> Unit {
  self.lifetime.dispose()
}
