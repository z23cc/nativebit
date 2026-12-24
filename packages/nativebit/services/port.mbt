///|
pub(all) enum Status {
  Available
  Unsupported
  NeedsPackage
}

///|
pub(all) enum Failure {
  Absent(Status)
  Invalid
  Blocked
  Locked
  Refused
  Cancelled
  Busy
  Closed
  Os(Int32)
}

///|
pub(all) struct Op[Q, R] {
  status : () -> Status
  call : (Q, (Result[R, Failure]) -> Unit) -> () -> Unit
}

///|
pub(all) struct Events[E] {
  listen : ((E) -> Unit) -> () -> Unit
}

///|
pub fn[Q, R] Op::absent(reason~ : Status = Unsupported) -> Op[Q, R] {
  {
    status: () => reason,
    call: (_, done) => {
      done(Err(Absent(reason)))
      () => ()
    },
  }
}

///|
/// One UI-owned generation. Cancellation drops captures but keeps the slot
/// reserved until the worker returns, so the native FIFO cannot overflow.
struct Pump {
  pending : Map[Int32, Ref[((Int32) -> Unit)?]]
  mut serial : Int32
  mut closed : Bool
}

///|
pub fn Pump::new() -> Pump {
  { pending: Map([]), serial: 0, closed: false, }
}

///|
pub fn[R] Pump::submit(
  self : Pump,
  start : (Int32) -> Unit,
  decode : (Int32) -> Result[R, Failure],
  done : (Result[R, Failure]) -> Unit,
) -> () -> Unit {
  if self.closed || self.pending.length() >= 64 {
    done(Err(if self.closed { Closed } else { Busy }))
    return () => ()
  }
  self.serial += 1
  while self.serial == 0 || self.pending.contains(self.serial) {
    self.serial += 1
  }
  let slot = Ref(Some(code => done(decode(code))))
  self.pending[self.serial] = slot
  start(self.serial)
  () => slot.val = None
}

///|
/// Release capacity before posting. A closed window can discard the posted task.
pub fn Pump::finish(
  self : Pump,
  ticket : Int32,
  code : Int32,
  post~ : (() -> Unit) -> Unit = f => f(),
) -> Unit {
  if self.pending.get(ticket) is Some(slot) {
    self.pending.remove(ticket)
    post(() => {
      if !self.closed && slot.val is Some(f) {
        slot.val = None
        f(code)
      }
    })
  }
}

///|
pub fn Pump::close(self : Pump) -> Unit {
  self.closed = true
  for slot in self.pending.values() {
    slot.val = None
  }
  self.pending.clear()
}
