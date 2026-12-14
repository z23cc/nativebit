///|
priv struct WindowEntry[W] {
  id : UInt32
  owner : W
  mut closing : Bool
}

///|
/// One host ledger. IDs come from a strictly increasing, nonzero native
/// allocator so late events cannot address a replacement window.
pub struct WindowGroup[W] {
  priv mut entries : Array[WindowEntry[W]]
  priv release : (W) -> Unit
  priv mut highest : UInt32
  priv mut quit : UInt64
  priv mut stopped : Bool
  priv mut depth : Int32
}

///|
pub fn[W] WindowGroup::new(dispose : (W) -> Unit) -> WindowGroup[W] {
  {
    entries: [],
    release: dispose,
    highest: 0U,
    quit: 0UL,
    stopped: false,
    depth: 0,
  }
}

///|
/// Ownership transfers only when this returns true.
pub fn[W] WindowGroup::add(
  self : WindowGroup[W],
  id : UInt32,
  value : W,
) -> Bool {
  if self.stopped || id <= self.highest || self.depth != 0 {
    return false
  }
  self.entries.push({ id, owner: value, closing: false, })
  self.highest = id
  true
}

///|
pub fn[W] WindowGroup::ids(self : WindowGroup[W]) -> Array[UInt32] {
  [
    for e in self.entries if !e.closing => e.id
  ]
}

///|
pub fn[W] WindowGroup::get(self : WindowGroup[W], id : UInt32) -> W? {
  for e in self.entries {
    if id == e.id && !e.closing {
      return Some(e.owner)
    }
  }
  None
}

///|
/// Remove the address immediately. The host flushes after leaving native tracking.
pub fn[W] WindowGroup::close(self : WindowGroup[W], id : UInt32) -> Bool {
  for e in self.entries {
    if id == e.id && !e.closing {
      e.closing = true
      return true
    }
  }
  false
}

///|
pub fn[W] WindowGroup::quit_token(self : WindowGroup[W]) -> UInt64 {
  self.quit
}

///|
fn[W] WindowGroup::stop(self : WindowGroup[W]) -> Unit {
  self.stopped = true
  for e in self.entries {
    e.closing = true
  }
}

///|
/// Consume one ledger batch in order. Only Events and AxAction are routed.
/// Quit belongs to the group. Other host commands need a separate shell.
/// The batch barrier is acknowledged once even if delivery raises.
pub fn[W] WindowGroup::dispatch(
  self : WindowGroup[W],
  batch : DispatchBatch,
  deliver : (W, DispatchItem) -> Unit raise,
  ack : (UInt64) -> Unit,
) -> Unit raise {
  self.depth += 1
  defer {
    self.depth -= 1
  }
  defer ack(batch.max_barrier_serial)
  for item in batch.items {
    match item {
      Command(AppQuitRequested(token)) if token != 0UL && self.quit == 0UL => {
        self.quit = token
        self.stop()
      }
      Command(_) => ()
      Events(id, events) =>
        if self.get(id) is Some(owner) {
          // Delivery may consume the mutable event buffer.
          let closing = events.any(event => {
            event is Signal(_, _, CloseRequested)
          })
          defer (if closing { ignore(self.close(id)) })
          deliver(owner, item)
        }
      AxAction(id, _) => if self.get(id) is Some(owner) { deliver(owner, item) }
    }
  }
}

///|
/// Release closed owners once. Calls inside dispatch or release are deferred
/// until the host next flushes outside those callbacks.
pub fn[W] WindowGroup::flush(self : WindowGroup[W]) -> Unit {
  if self.depth != 0 {
    return
  }
  self.depth += 1
  defer {
    self.depth -= 1
  }
  while self.entries.any(e => e.closing) {
    let old = self.entries
    self.entries = old.filter(e => !e.closing)
    let retired = old.filter(e => e.closing)
    for e in retired {
      (self.release)(e.owner)
    }
  }
}

///|
pub fn[W] WindowGroup::dispose(self : WindowGroup[W]) -> Unit {
  self.stop()
  self.flush()
}
