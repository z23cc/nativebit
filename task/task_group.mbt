///|
/// Admission result when posting a stream update.
#derive(Eq, Debug)
pub(all) enum StreamPostResult {
  Accepted
  Dropped
  Backpressured
}

///|
/// Progress is replaceable. Event keeps a subscription alive. Complete
/// delivers its last message and releases the handle before returning.
#derive(Eq, Debug)
pub(all) enum TaskUpdate[M] {
  Progress(M)
  Event(M)
  Complete(M)
}

///|
priv struct GroupJob[H, M] {
  ticket : Int32
  handle : H
  timeout : (UInt64, M)?
  mut pending : TaskUpdate[M]?
}

///|
/// A bounded UI-thread owner. Worker threads never enter MoonBit. All
/// callbacks are nonblocking and must not reenter this group.
pub struct TaskGroup[H, M] {
  priv capacity : Int32
  priv release : (H) -> Unit
  priv jobs : Array[GroupJob[H, M]]
  priv mut latest : Int32
  priv mut next : Int32
  priv mut disposed : Bool
}

///|
pub fn[H, M] TaskGroup::new(
  capacity : Int32,
  release : (H) -> Unit,
) -> TaskGroup[H, M] {
  { capacity, release, jobs: [], latest: 0, next: 0, disposed: false, }
}

///|
pub fn[H, M] TaskGroup::active(self : TaskGroup[H, M]) -> Bool {
  !self.jobs.is_empty()
}

///|
/// Snapshot of live tickets in admission order.
pub fn[H, M] TaskGroup::tickets(self : TaskGroup[H, M]) -> Array[Int32] {
  self.jobs.map(job => job.ticket)
}

///|
/// Use positive, strictly increasing tickets across the whole group.
/// A full group does not call open or consume a ticket. timeout contains
/// an absolute monotonic deadline in ms and the final message on expiry.
pub fn[H, M] TaskGroup::start(
  self : TaskGroup[H, M],
  ticket : Int32,
  open : () -> H,
  timeout? : (UInt64, M),
) -> Bool {
  guard !self.disposed &&
    ticket > self.latest &&
    self.jobs.length() < self.capacity else {
    return false
  }
  self.latest = ticket
  self.jobs.push({ ticket, handle: open(), timeout, pending: None, })
  true
}

///|
/// One mailbox per task. A new update can supersede pending progress.
/// A full mailbox, cancelled or unknown ticket returns false.
pub fn[H, M] TaskGroup::post(
  self : TaskGroup[H, M],
  ticket : Int32,
  update : TaskUpdate[M],
) -> Bool {
  self.post_status(ticket, update) is Accepted
}

///|
/// Retry only Backpressured. An already queued terminal update permanently
/// ends admission for this ticket, even before the handle is released.
pub fn[H, M] TaskGroup::post_status(
  self : TaskGroup[H, M],
  ticket : Int32,
  update : TaskUpdate[M],
) -> StreamPostResult {
  for job in self.jobs {
    if job.ticket == ticket {
      match job.pending {
        None | Some(Progress(_)) => {
          job.pending = Some(update)
          return Accepted
        }
        Some(Event(_)) => return Backpressured
        Some(Complete(_)) => return Dropped
      }
    }
  }
  Dropped
}

///|
fn[H, M] TaskGroup::retire(self : TaskGroup[H, M], index : Int32) -> Unit {
  let job = self.jobs.remove(index)
  if index < self.next {
    self.next -= 1
  }
  if self.next >= self.jobs.length() {
    self.next = 0
  }
  (self.release)(job.handle)
}

///|
/// Return at most one update, visiting each handle at most once. A
/// continuously ready subscription yields to the next ticket. Previously
/// accepted events precede timeout, while progress may be dropped.
pub fn[H, M] TaskGroup::poll(
  self : TaskGroup[H, M],
  now_ms : UInt64,
  read? : (H) -> TaskUpdate[M]?,
) -> (Int32, TaskUpdate[M])? {
  let n = self.jobs.length()
  for _ in 0..<n {
    let i = self.next
    self.next = (i + 1) % n
    let job = self.jobs[i]
    let queued = job.pending
    job.pending = None
    let update = if job.timeout is Some((at, msg)) && now_ms >= at {
      match queued {
        Some(Complete(_)) => queued
        Some(Event(_)) => {
          job.pending = Some(Complete(msg))
          queued
        }
        _ => Some(Complete(msg))
      }
    } else if queued is None && read is Some(poll_handle) {
      poll_handle(job.handle)
    } else {
      queued
    }
    if update is Some(value) {
      if value is Complete(_) {
        self.retire(i)
      }
      return Some((job.ticket, value))
    }
  }
  None
}

///|
pub fn[H, M] TaskGroup::cancel(self : TaskGroup[H, M], ticket : Int32) -> Bool {
  guard self.jobs.search_by(job => job.ticket == ticket) is Some(i) else {
    return false
  }
  self.retire(i)
  true
}

///|
/// Discard matching jobs and release their handles, newest first.
pub fn[H, M] TaskGroup::cancel_where(
  self : TaskGroup[H, M],
  matches : (Int32, H) -> Bool,
) -> Unit {
  for i = self.jobs.length() - 1; i >= 0; i = i - 1 {
    let job = self.jobs[i]
    if matches(job.ticket, job.handle) {
      self.retire(i)
    }
  }
}

///|
/// Permanently close the group, discarding all pending messages.
pub fn[H, M] TaskGroup::dispose(self : TaskGroup[H, M]) -> Unit {
  self.disposed = true
  while self.active() {
    self.retire(self.jobs.length() - 1)
  }
}
