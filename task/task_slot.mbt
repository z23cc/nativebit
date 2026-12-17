///|
/// Owns one background job on the UI thread. The worker must never touch
/// the slot or the MoonBit heap. Both callbacks must be nonblocking and
/// must not reenter the slot.
pub struct TaskSlot[H] {
  priv mut latest : Int32
  priv mut handle : H?
  priv release : (H) -> Unit
}

///|
/// The release callback drops the owner's reference and signals cancellation
/// if the worker is still running. Use defer slot.clear() on window exit.
pub fn[H] TaskSlot::new(release : (H) -> Unit) -> TaskSlot[H] {
  { latest: 0, handle: None, release, }
}

///|
/// Last attempted ticket, initially zero. Clearing does not rewind it.
pub fn[H] TaskSlot::ticket(self : TaskSlot[H]) -> Int32 {
  self.latest
}

///|
/// Start a strictly newer request once, releasing the previous job first.
/// A failed start (None) also consumes its ticket so polling cannot retry it.
pub fn[H] TaskSlot::start(
  self : TaskSlot[H],
  ticket : Int32,
  open : () -> H?,
) -> Unit {
  guard ticket > self.latest else { return }
  self.clear()
  self.latest = ticket
  self.handle = open()
}

///|
/// Borrow only while the ticket is current and before the next clear/start.
pub fn[H] TaskSlot::get(self : TaskSlot[H], ticket : Int32) -> H? {
  if ticket == self.latest {
    self.handle
  } else {
    None
  }
}

///|
/// Release at most once. Pass the originating ticket for a late completion.
pub fn[H] TaskSlot::clear(self : TaskSlot[H], ticket? : Int32) -> Unit {
  if ticket is Some(id) && id != self.latest {
    return
  }
  if self.handle is Some(job) {
    self.handle = None
    (self.release)(job)
  }
}
