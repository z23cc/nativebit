///|
pub struct ScopedTasks[H, M] {
  priv lifetime : @signal.Scope
  priv group : @task.TaskGroup[H, M]
  priv deadlines : Map[Int32, UInt64]
  priv mail : Map[Int32, Unit]
  priv mut woken : Bool
}

///|
/// Opens a UI-thread task group. Open, read, and release callbacks follow
/// TaskGroup's non-reentrancy contract. Receive runs after polling, so it
/// may cancel tickets or dispose the owner's scope.
pub fn[H, M] FrameWork::tasks(
  self : FrameWork,
  owner : @signal.Scope,
  capacity : Int32,
  release : (H) -> Unit,
  receive : (Int32, @task.TaskUpdate[M]) -> Unit,
  read? : (H) -> @task.TaskUpdate[M]?,
) -> ScopedTasks[H, M]? {
  guard self.driver.owns_scope(owner) else { return None }
  let lifetime = owner.child()
  let tasks : ScopedTasks[H, M] = {
    lifetime,
    group: @task.TaskGroup::new(capacity, release),
    deadlines: {},
    mail: {},
    woken: false,
  }
  register_source(self.tasks, lifetime, {
    ready: now => {
      tasks.woken ||
      !tasks.mail.is_empty() ||
      (tasks.deadline() is Some(at) && now >= at)
    },
    deadline: () => tasks.deadline(),
    run: now => {
      guard self.driver.owns_scope(lifetime) else { return true }
      tasks.woken = false
      if tasks.group.poll(now, read?) is Some((ticket, update)) {
        tasks.mail.remove(ticket)
        tasks.woken = read is Some(_) && tasks.group.active()
        if update is Complete(_) {
          tasks.deadlines.remove(ticket)
        }
        if self.driver.owns_scope(lifetime) {
          receive(ticket, update)
          return self.driver.owns_scope(lifetime)
        }
        return false
      }
      true
    },
  })
  lifetime.on_cleanup(() => {
    tasks.deadlines.clear()
    tasks.mail.clear()
    tasks.group.dispose()
  })
  Some(tasks)
}

///|
fn[H, M] ScopedTasks::deadline(self : ScopedTasks[H, M]) -> UInt64? {
  let mut deadline : UInt64? = None
  for _, at in self.deadlines {
    deadline = Some(deadline.map(old => old.min(at)).unwrap_or(at))
  }
  deadline
}

///|
pub fn[H, M] ScopedTasks::start(
  self : ScopedTasks[H, M],
  ticket : Int32,
  open : () -> H,
  timeout? : (UInt64, M),
) -> Bool {
  guard !self.lifetime.is_disposed() && self.group.start(ticket, open, timeout?) else {
    return false
  }
  if timeout is Some((at, _)) {
    self.deadlines[ticket] = at
  }
  self.woken = true
  true
}

///|
pub fn[H, M] ScopedTasks::post(
  self : ScopedTasks[H, M],
  ticket : Int32,
  update : @task.TaskUpdate[M],
) -> @task.StreamPostResult {
  guard !self.lifetime.is_disposed() else { return Dropped }
  let result = self.group.post_status(ticket, update)
  if result is Accepted {
    self.mail[ticket] = ()
  }
  result
}

///|
/// Schedules a read pass after the host receives an external readiness event.
pub fn[H, M] ScopedTasks::wake(self : ScopedTasks[H, M]) -> Unit {
  self.woken = self.group.active()
}

///|
pub fn[H, M] ScopedTasks::cancel(
  self : ScopedTasks[H, M],
  ticket : Int32,
) -> Bool {
  self.deadlines.remove(ticket)
  self.mail.remove(ticket)
  let canceled = self.group.cancel(ticket)
  self.woken = self.woken && self.group.active()
  canceled
}

///|
pub fn[H, M] ScopedTasks::close(self : ScopedTasks[H, M]) -> Unit {
  self.lifetime.dispose()
}

///|
pub struct ScopedSlot[H] {
  priv owner : @signal.Scope
  priv slot : @task.TaskSlot[H]
}

///|
pub fn[H] ScopedSlot::new(
  owner : @signal.Scope,
  release : (H) -> Unit,
) -> ScopedSlot[H] {
  let slot = @task.TaskSlot::new(release)
  owner.on_cleanup(() => slot.clear())
  { owner, slot, }
}

///|
pub fn[H] ScopedSlot::start(
  self : ScopedSlot[H],
  ticket : Int32,
  open : () -> H?,
) -> Unit {
  if !self.owner.is_disposed() {
    self.slot.start(ticket, open)
  }
}

///|
pub fn[H] ScopedSlot::get(self : ScopedSlot[H], ticket : Int32) -> H? {
  if self.owner.is_disposed() {
    None
  } else {
    self.slot.get(ticket)
  }
}

///|
pub fn[H] ScopedSlot::clear(self : ScopedSlot[H], ticket? : Int32) -> Unit {
  self.slot.clear(ticket?)
}
