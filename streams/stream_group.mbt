///|
#derive(Eq, Debug)
pub(all) enum Update[T, P, E] {
  Data(UInt64, T)
  Progress(P)
  End(Result[Unit, E])
}

///|
#derive(Eq, Debug)
pub(all) enum PostResult {
  Accepted
  Backpressured
  Dropped
  Duplicate
  Gap(UInt64)
}

///|
priv struct Cursor {
  mut accepted : UInt64
  mut ending : Bool
}

///|
/// Owns background handles and a one-update mailbox per active ticket.
/// All calls, including callbacks, run on the owning UI thread. Callbacks
/// must be nonblocking and must not reenter the group.
pub struct StreamGroup[H, T, P, E] {
  priv tasks : @element.TaskGroup[H, Update[T, P, E]]
  priv cursors : Map[Int32, Cursor]
}

///|
pub fn[H, T, P, E] StreamGroup::new(
  capacity : Int32,
  release : (H) -> Unit,
) -> StreamGroup[H, T, P, E] {
  { tasks: @element.TaskGroup::new(capacity, release), cursors: {}, }
}

///|
/// Tickets are positive and strictly increasing across successful starts.
/// For a resumed stream, `after` is the last sequence applied by the consumer.
pub fn[H, T, P, E] StreamGroup::start(
  self : StreamGroup[H, T, P, E],
  ticket : Int32,
  open : () -> H,
  after~ : UInt64 = 0UL,
) -> Bool {
  guard self.tasks.start(ticket, open) else { return false }
  self.cursors[ticket] = { accepted: after, ending: false, }
  true
}

///|
pub fn[H, T, P, E] StreamGroup::active(self : StreamGroup[H, T, P, E]) -> Bool {
  self.tasks.active()
}

///|
/// While the mailbox holds reliable data, retry Backpressured data or end
/// unchanged after polling. Progress is replaceable and can be discarded.
pub fn[H, T, P, E] StreamGroup::post(
  self : StreamGroup[H, T, P, E],
  ticket : Int32,
  update : Update[T, P, E],
) -> PostResult {
  guard self.cursors.get(ticket) is Some(cursor) && !cursor.ending else {
    return Dropped
  }
  let task_update : @element.TaskUpdate[Update[T, P, E]] = match update {
    Data(seq, _) => {
      if seq <= cursor.accepted {
        return Duplicate
      }
      let expected = cursor.accepted + 1UL
      if seq != expected {
        return Gap(expected)
      }
      Event(update)
    }
    Progress(_) => Progress(update)
    End(_) => Complete(update)
  }
  match self.tasks.post_status(ticket, task_update) {
    Accepted => {
      match update {
        Data(seq, _) => cursor.accepted = seq
        Progress(_) => ()
        End(_) => cursor.ending = true
      }
      Accepted
    }
    Backpressured => Backpressured
    Dropped => Dropped
  }
}

///|
/// Delivers at most one update in round-robin order. An end releases the
/// underlying handle before it is returned.
pub fn[H, T, P, E] StreamGroup::poll(
  self : StreamGroup[H, T, P, E],
) -> (Int32, Update[T, P, E])? {
  match self.tasks.poll(0UL) {
    None => None
    Some((ticket, Event(update) | Progress(update))) => Some((ticket, update))
    Some((ticket, Complete(update))) => {
      self.cursors.remove(ticket)
      Some((ticket, update))
    }
  }
}

///|
/// Discards pending updates and retires a live ticket immediately.
pub fn[H, T, P, E] StreamGroup::cancel(
  self : StreamGroup[H, T, P, E],
  ticket : Int32,
) -> Bool {
  guard self.tasks.cancel(ticket) else { return false }
  self.cursors.remove(ticket)
  true
}

///|
pub fn[H, T, P, E] StreamGroup::dispose(self : StreamGroup[H, T, P, E]) -> Unit {
  self.tasks.dispose()
  self.cursors.clear()
}
