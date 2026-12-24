///|
pub enum AsyncState[T, E] {
  Idle
  Loading(T?, Double?)
  Ready(T)
  Failed(E, T?)
}

///|
struct AsyncValue[T, E] {
  owner : Scope
  state : Signal[AsyncState[T, E]]
  refresh : Signal[Unit]
  mut current : Load[T, E]?
}

///|
struct Load[T, E] {
  mut target : (AsyncValue[T, E], Node)?
  mut cancel : (() -> Unit)?
  mut cancelled : Bool
}

///|
/// Invalidate the handle before calling application code, even when cancellation
/// immediately delivers a final result. Never track reads from cancellation.
fn[T, E] AsyncValue::cancel(self : AsyncValue[T, E]) -> Unit {
  if self.current is Some(run) {
    self.current = None
    run.target = None
    run.cancelled = true
    if run.cancel is Some(stop) {
      run.cancel = None
      self.owner.graph.untrack(stop)
    }
  }
}

///|
fn[T, E] AsyncState::last(self : AsyncState[T, E]) -> T? {
  match self {
    Idle => None
    Loading(last, _) | Failed(_, last) => last
    Ready(value) => Some(value)
  }
}

///|
/// Reads made synchronously in start are the load's dependencies.
/// Call skip when there is no source, or finish once with a result.
pub fn[T, E] Scope::async_value(
  self : Scope,
  start : (Load[T, E]) -> Unit,
) -> AsyncValue[T, E] {
  let value : AsyncValue[T, E] = {
    owner: self,
    state: self.signal(Idle),
    refresh: self.signal(()),
    current: None,
  }
  self.on_cleanup(() => value.cancel())
  self.effect(() => {
    value.refresh.get()
    guard self.graph.current_observer() is Some(node) else { return }
    value.cancel()
    guard !self.disposed else { return }
    let run = { target: Some((value, node)), cancel: None, cancelled: false, }
    value.current = Some(run)
    value.state.set(Loading(value.state.peek().last(), None))
    start(run)
  })
  value
}

///|
pub fn[T, E] AsyncValue::get(self : AsyncValue[T, E]) -> AsyncState[T, E] {
  self.state.get()
}

///|
/// Queue one restart at the next flush, just like a source change.
pub fn[T, E] AsyncValue::refetch(self : AsyncValue[T, E]) -> Unit {
  if !self.owner.disposed {
    self.refresh.set(())
  }
}

///|
pub fn[T, E] AsyncValue::set(self : AsyncValue[T, E], value : T) -> Unit {
  if !self.owner.disposed {
    self.state.set(Ready(value))
    self.cancel()
  }
}

///|
/// Source writes and refetch invalidate a reply immediately, before the
/// queued restart. Pull only upstream memos to resolve a possible change.
fn[T, E] Load::active(self : Load[T, E]) -> AsyncValue[T, E]? {
  guard self.target is Some((value, node)) && !node.disposed else {
    return None
  }
  if node.state is Check {
    for source in node.sources.copy() {
      if source.owner is Some(memo) {
        memo.settle() |> ignore
      }
    }
  }
  if node.state is Dirty || value.owner.disposed || self.target is None {
    None
  } else {
    Some(value)
  }
}

///|
/// Register one cancellation hook. A late registration after cancellation
/// releases the operation immediately.
pub fn[T, E] Load::on_cancel(self : Load[T, E], stop : () -> Unit) -> Unit {
  if self.cancelled {
    stop()
  } else if self.target is Some(_) {
    self.cancel = Some(stop)
  }
}

///|
pub fn[T, E] Load::progress(self : Load[T, E], fraction : Double) -> Unit {
  if fraction.is_finite() && self.active() is Some(value) {
    value.state.set(
      Loading(value.state.peek().last(), Some(fraction.clamp(min=0.0, max=1.0))),
    )
  }
}

///|
fn[T, E] Load::complete(self : Load[T, E], result : Result[T, E]?) -> Unit {
  guard self.active() is Some(value) else { return }
  self.target = None
  self.cancel = None
  value.current = None
  value.state.set(
    match result {
      None => Idle
      Some(Ok(data)) => Ready(data)
      Some(Err(error)) => Failed(error, value.state.peek().last())
    },
  )
}

///|
pub fn[T, E] Load::finish(self : Load[T, E], result : Result[T, E]) -> Unit {
  self.complete(Some(result))
}

///|
/// No selection. Clear the previous value and wait for a dependency change.
pub fn[T, E] Load::skip(self : Load[T, E]) -> Unit {
  self.complete(None)
}
