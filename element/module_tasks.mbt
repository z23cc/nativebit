///|
/// One host-side task group per window and channel. Only handles cross
/// the release/read boundary. Neither child state nor a view is retained.
pub struct ModuleTasks[H, M] {
  priv channel : String
  priv group : TaskGroup[(ModuleRef, H), M]
}

///|
pub fn[H, M] ModuleTasks::new(
  channel : String,
  capacity : Int32,
  release : (H) -> Unit,
) -> ModuleTasks[H, M] {
  { channel, group: TaskGroup::new(capacity, pair => release(pair.1)), }
}

///|
/// Synchronize after a model change even if the window is going idle.
/// Drop pending mail before releasing a revoked or ambiguous owner.
pub fn[S, H, M] ModuleTasks::sync(
  self : ModuleTasks[H, M],
  modules : ModuleSet[S],
) -> Unit {
  self.group.cancel_where((ticket, handle) => {
    guard modules.owner(self.channel, ticket.to_uint64()) is Some(live) else {
      return true
    }
    !physical_equal(live.stamp, handle.0.stamp)
  })
}

///|
/// The child must declare Ticket(channel, ticket) before starting work.
/// Tickets increase across the entire channel, including after a close.
pub fn[S, H, M] ModuleTasks::start(
  self : ModuleTasks[H, M],
  modules : ModuleSet[S],
  ticket : Int32,
  open : () -> H,
  timeout? : (UInt64, M),
) -> Bool {
  self.sync(modules)
  guard modules.owner(self.channel, ticket.to_uint64()) is Some(owner) else {
    return false
  }
  self.group.start(ticket, () => (owner, open()), timeout?)
}

///|
pub fn[S, H, M] ModuleTasks::post_status(
  self : ModuleTasks[H, M],
  modules : ModuleSet[S],
  ticket : Int32,
  update : TaskUpdate[M],
) -> StreamPostResult {
  self.sync(modules)
  self.group.post_status(ticket, update)
}

///|
pub fn[S, H, M] ModuleTasks::poll(
  self : ModuleTasks[H, M],
  modules : ModuleSet[S],
  now_ms : UInt64,
  read? : (H) -> TaskUpdate[M]?,
) -> (ModuleRef, Int32, TaskUpdate[M])? {
  self.sync(modules)
  let poll_handle = fn(pair : (ModuleRef, H)) {
    if read is Some(get) {
      get(pair.1)
    } else {
      None
    }
  }
  guard self.group.poll(now_ms, read=poll_handle) is Some((ticket, update)) &&
    modules.owner(self.channel, ticket.to_uint64()) is Some(owner) else {
    return None
  }
  Some((owner, ticket, update))
}

///|
pub fn[H, M] ModuleTasks::tickets(self : ModuleTasks[H, M]) -> Array[Int32] {
  self.group.tickets()
}

///|
pub fn[H, M] ModuleTasks::dispose(self : ModuleTasks[H, M]) -> Unit {
  self.group.dispose()
}
