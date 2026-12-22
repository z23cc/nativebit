///|
/// Reading demand must not start a clock. A file still in the OS/browser has
/// nothing to do here until the host posts its next message.
pub fn frame_task(s : State) -> Msg? {
  if s.batch is Some(batch) {
    if batch.queue.is_empty() {
      None
    } else {
      Some(AdvanceImport)
    }
  } else if s.search is Some(_) {
    Some(AdvanceSearch)
  } else if s.sort is Some(_) {
    Some(AdvanceSort)
  } else {
    None
  }
}

///|
/// Only the application update batches units of work. The runtime still
/// delivers at most one task message, after input, per displayed frame.
/// The work limit also bounds a coarsened or stalled host clock.
fn timed_update(s : State, msg : Msg, now_ms : () -> Double) -> State {
  let (limit, budget) = match msg {
    AdvanceSearch if s.search is Some(_) => (16, 2.0)
    AdvanceSort if s.sort is Some(_) => (128, 3.0)
    AdvanceImport if s.batch is Some(b) && !b.queue.is_empty() => (16, 2.0)
    _ => return update(s, msg)
  }
  let until = now_ms() + budget
  let mut next = s
  for _ in 0..<limit {
    next = update(next, msg)
    if frame_task(next) is None || now_ms() >= until {
      break
    }
  }
  next
}
