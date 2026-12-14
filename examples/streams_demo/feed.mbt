///|
extern "C" fn worker_start(
  after : Int32,
  count : Int32,
  interval_us : Int32,
) -> Int64 = "nb_log_start"

///|
extern "C" fn worker_ready_seq(handle : Int64) -> Int32 = "nb_log_ready_seq"

///|
extern "C" fn worker_take(handle : Int64) -> Bytes = "nb_log_take"

///|
extern "C" fn worker_cancel(handle : Int64) -> Unit = "nb_log_cancel"

///|
extern "C" fn smoke_wait() -> Unit = "nb_log_smoke_wait"

///|
let chunk_count : UInt64 = 144UL

///|
priv struct Feed {
  tasks : @streams.StreamGroup[Int64, Bytes, Unit, String]
  interval_us : Int32
  mut decoder : @streams.Utf8Decoder
  mut ticket : Int32
  mut handle : Int64
}

///|
fn Feed::new(interval_us : Int32) -> Feed {
  {
    tasks: @streams.StreamGroup::new(1, worker_cancel),
    interval_us,
    decoder: @streams.Utf8Decoder::new(64),
    ticket: 0,
    handle: 0L,
  }
}

///|
fn Feed::stop(self : Feed) -> Unit {
  if self.handle != 0L {
    ignore(self.tasks.cancel(self.ticket))
    self.handle = 0L
  }
}

///|
fn Feed::poll(self : Feed, state : State) -> @element.SourcePoll[Msg] {
  guard state.mode is Running else {
    self.stop()
    return Waiting
  }
  if self.handle == 0L {
    if state.cursor == 0UL {
      self.decoder = @streams.Utf8Decoder::new(64)
    }
    let handle = worker_start(
      state.cursor.to_int(),
      chunk_count.to_int(),
      self.interval_us,
    )
    if handle == 0L {
      return Message(Failed("Could not start the log worker"))
    }
    let ticket = self.ticket + 1
    guard self.tasks.start(ticket, () => handle, after=state.cursor) else {
      worker_cancel(handle)
      return Message(Failed("Could not admit the log stream"))
    }
    self.ticket = ticket
    self.handle = handle
  }
  let update : @streams.Update[Bytes, Unit, String] = if state.cursor ==
    chunk_count {
    End(Ok(()))
  } else {
    let seq = worker_ready_seq(self.handle)
    if seq == 0 {
      return Waiting
    }
    Data(seq.to_uint64(), worker_take(self.handle))
  }
  // This adapter posts once per turn and drains before returning, so the
  // mailbox is always empty when taking the next native chunk.
  guard self.tasks.post(self.ticket, update) is Accepted else {
    self.stop()
    return Message(Failed("Could not deliver the next log chunk"))
  }
  match self.tasks.poll() {
    Some((_, Data(seq, bytes))) =>
      Message(Append(seq, self.decoder.push(bytes))) catch {
        _ => {
          self.stop()
          Message(Failed("The log worker sent invalid UTF-8"))
        }
      }
    Some((_, End(result))) => {
      self.handle = 0L
      match result {
        Err(message) => Message(Failed(message))
        Ok(_) =>
          try {
            self.decoder.finish()
            Message(Ended)
          } catch {
            _ => Message(Failed("The log ended inside a UTF-8 character"))
          }
      }
    }
    Some((_, Progress(_))) | None => Waiting
  }
}
