///|
priv struct WorkSource {
  ready : (UInt64) -> Bool
  deadline : () -> UInt64?
  run : (UInt64) -> Bool
}

///|
priv struct FrameTask {
  owner : @signal.Scope
  ready : () -> Bool
  step : () -> Unit
}

///|
/// The opt-in command queue and scheduler for one Signal driver. Everything
/// admitted to it belongs to a live scope in that driver's tree.
pub struct FrameWork {
  priv driver : @signal.SceneDriver
  priv streams : Array[WorkSource]
  priv tasks : Array[WorkSource]
  priv frame_tasks : Array[FrameTask]
  priv commands : Array[PendingCommand]
  priv replies : Array[(PendingCommand, CommandResult)]
  priv mut running : Bool
  priv mut max_append_pending_bytes : Int64
  priv mut append_pending_bytes : Int64
}

///|
pub fn FrameWork::install(driver : @signal.SceneDriver) -> FrameWork? {
  let work : FrameWork = {
    driver,
    streams: [],
    tasks: [],
    frame_tasks: [],
    commands: [],
    replies: [],
    running: false,
    max_append_pending_bytes: 4 * 1024 * 1024,
    append_pending_bytes: 0L,
  }
  if driver.install_frame_work(work) {
    Some(work)
  } else {
    None
  }
}

///|
fn register_source(
  sources : Array[WorkSource],
  owner : @signal.Scope,
  source : WorkSource,
) -> Unit {
  sources.push(source)
  owner.on_cleanup(() => {
    if sources.search_by(value => physical_equal(value, source)) is Some(i) {
      sources.remove(i) |> ignore
    }
  })
}

///|
/// Registers one nonblocking step per visible render while ready. The
/// readiness predicate must be side-effect free.
pub fn FrameWork::on_frame(
  self : FrameWork,
  owner : @signal.Scope,
  ready : () -> Bool,
  step : () -> Unit,
) -> Bool {
  guard self.driver.owns_scope(owner) else { return false }
  let task : FrameTask = { owner, ready, step, }
  self.frame_tasks.push(task)
  owner.on_cleanup(() => {
    if self.frame_tasks.search_by(value => physical_equal(value, task))
      is Some(i) {
      self.frame_tasks.remove(i) |> ignore
    }
  })
  true
}

///|
pub impl @signal.FrameWorkPort for FrameWork with fn ready(self, now, hidden) {
  self.commands
  .iter()
  .any(command => {
    match command.state {
      Queued(_) | AfterLayout(_, _, _) => true
      Dormant => false
    }
  }) ||
  !self.replies.is_empty() ||
  self.streams.iter().any(source => (source.ready)(now)) ||
  self.tasks.iter().any(source => (source.ready)(now)) ||
  (
    !hidden &&
    self.frame_tasks
    .iter()
    .any(task => self.driver.owns_scope(task.owner) && (task.ready)())
  )
}

///|
pub impl @signal.FrameWorkPort for FrameWork with fn deadline(self) {
  let mut next : UInt64? = None
  for source in self.tasks {
    if (source.deadline)() is Some(at) {
      next = Some(next.map(old => old.min(at)).unwrap_or(at))
    }
  }
  next
}

///|
pub impl @signal.FrameWorkPort for FrameWork with fn before_frame(
  self,
  now,
  hidden,
) {
  guard !self.running else { return false }
  self.running = true
  defer {
    self.running = false
  }
  guard self.deliver_replies() && self.finish_batch() else { return false }
  if self.tasks.is_empty() && (hidden || self.frame_tasks.is_empty()) {
    return true
  }
  for source in self.tasks.copy() {
    guard (source.run)(now) else { return false }
  }
  if !hidden {
    for task in self.frame_tasks.copy() {
      if self.driver.owns_scope(task.owner) && (task.ready)() {
        (task.step)()
        guard self.driver.owns_scope(task.owner) else { return false }
      }
    }
  }
  self.finish_batch()
}

///|
pub impl @signal.FrameWorkPort for FrameWork with fn after_layout(self, scene) {
  for command in self.commands {
    if command.state is AfterLayout(key, x, y) &&
      self.driver.owns_scope(command.owner) {
      let id = scene.find_unique_by_key(key)
      let result = if scene.is_scroll_container(id) {
        let x = match x {
          Some(x) => x
          None => scene.scroll_offset_d(id).unwrap_or((0.0, 0.0)).0
        }
        scene.apply_scroll_request(id, x, y) |> ignore
        Done
      } else {
        MissingTarget
      }
      command.state = Dormant
      self.replies.push((command, result))
    }
  }
}

///|
pub impl @signal.FrameWorkPort for FrameWork with fn flush_commands(self) {
  guard !self.running else { return false }
  self.running = true
  defer {
    self.running = false
  }
  self.finish_batch()
}

///|
fn FrameWork::finish_batch(self : FrameWork) -> Bool {
  guard self.run_commands() else { return false }
  self.drain_streams()
}

///|
fn FrameWork::drain_streams(self : FrameWork) -> Bool {
  for source in self.streams.copy() {
    guard (source.run)(0UL) else { return false }
  }
  self.driver.owns_scope(self.driver.root_scope())
}
