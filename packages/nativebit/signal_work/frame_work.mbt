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
  while_hidden : Bool
}

///|
/// A live stream bound to a sid.
pub(all) enum StreamBinding {
  Append(AppendStream)
  Replace(ReplaceStream)
}

///|
priv struct BoundStream {
  binding : StreamBinding
  ready : () -> Bool
  run : () -> Bool
}

///|
/// The opt-in command queue and scheduler for one Signal driver. Everything
/// admitted to it belongs to a live scope in that driver's tree.
pub struct FrameWork {
  priv driver : @signal.SceneDriver
  /// One gate for every sid-bound stream, Append and Replace alike.
  priv gate : @engine.StreamGate
  priv bound : Map[UInt32, BoundStream]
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
    gate: @engine.StreamGate::new(),
    bound: {},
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
// Array::remove leaves the vacated slot reachable. A middle removal shifts
// the last live item into it. When removing that last item, release its
// copies in the spare capacity too, without reordering the survivors.
fn[T] remove_owned(items : Array[T], index : Int32) -> Unit {
  items.remove(index) |> ignore
  if items.is_empty() {
    items.shrink_to_fit()
  } else if index == items.length() {
    items.release_unused(placeholder=items[index - 1])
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
      remove_owned(sources, i)
    }
  })
}

///|
/// Binds `source` to `sid` for the lifetime of `lifetime`. The cleanup only
/// removes the entry it added, so an old binding never unbinds a newer one.
fn FrameWork::bind_sid(
  self : FrameWork,
  lifetime : @signal.Scope,
  sid : UInt32,
  mode : @engine.StreamMode,
  source : BoundStream,
) -> Unit {
  self.gate.open(sid, mode)
  self.bound[sid] = source
  lifetime.on_cleanup(() => {
    if self.bound.get(sid) is Some(current) && physical_equal(current, source) {
      self.bound.remove(sid)
      self.gate.close(sid)
    }
  })
}

///|
/// The live Append or Replace binding for `sid`.
pub fn FrameWork::stream(self : FrameWork, sid : UInt32) -> StreamBinding? {
  self.bound.get(sid).map(source => source.binding)
}

///|
fn FrameWork::bound_ready(self : FrameWork) -> Bool {
  for _, source in self.bound {
    if (source.ready)() {
      return true
    }
  }
  false
}

///|
/// Registers one nonblocking step per visible render while ready. The
/// readiness predicate must be side-effect free. With `while_hidden`, the step
/// also runs while the window is hidden, in turns that draw nothing.
pub fn FrameWork::on_frame(
  self : FrameWork,
  owner : @signal.Scope,
  ready : () -> Bool,
  step : () -> Unit,
  while_hidden~ : Bool = false,
) -> Bool {
  guard self.driver.owns_scope(owner) else { return false }
  let task : FrameTask = { owner, ready, step, while_hidden, }
  self.frame_tasks.push(task)
  owner.on_cleanup(() => {
    if self.frame_tasks.search_by(value => physical_equal(value, task))
      is Some(i) {
      remove_owned(self.frame_tasks, i)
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
  self.bound_ready() ||
  self.streams.iter().any(source => (source.ready)(now)) ||
  self.tasks.iter().any(source => (source.ready)(now)) ||
  self.frame_tasks
  .iter()
  .any(task => {
    (task.while_hidden || !hidden) &&
    self.driver.owns_scope(task.owner) &&
    (task.ready)()
  })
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
  let runs = (task : FrameTask) => task.while_hidden || !hidden
  if self.tasks.is_empty() && !self.frame_tasks.iter().any(runs) {
    return true
  }
  for source in self.tasks.copy() {
    guard (source.run)(now) else { return false }
  }
  let mut stepped = false
  for task in self.frame_tasks.copy() {
    if runs(task) && self.driver.owns_scope(task.owner) && (task.ready)() {
      stepped = true
      (task.step)()
      guard self.driver.owns_scope(task.owner) else { return false }
    }
  }
  // Streams get a second delivery only after a frame task ran, as in Elm.
  if stepped {
    self.finish_batch()
  } else {
    self.run_commands()
  }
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
/// Runs commands only: streams are delivered at the frame boundary, so a post
/// made from an input callback reaches the app in the next frame.
pub impl @signal.FrameWorkPort for FrameWork with fn flush_commands(self) {
  guard !self.running else { return false }
  self.running = true
  defer {
    self.running = false
  }
  self.run_commands()
}

///|
fn FrameWork::finish_batch(self : FrameWork) -> Bool {
  guard self.run_commands() else { return false }
  self.drain_streams()
}

///|
/// Delivers sid-bound streams in ascending sid order, taking each sid's
/// pending data when its turn comes: a post to a sid already passed waits for
/// the next boundary. Stream groups follow in registration order.
fn FrameWork::drain_streams(self : FrameWork) -> Bool {
  for sid in self.gate.sorted_stream_ids() {
    if self.bound.get(sid) is Some(source) && (source.ready)() {
      guard (source.run)() else { return false }
    }
  }
  for source in self.streams.copy() {
    guard (source.run)(0UL) else { return false }
  }
  self.driver.owns_scope(self.driver.root_scope())
}

///|
/// Drop and gap totals across the streams still open on this work's gate.
pub fn FrameWork::stream_stats(self : FrameWork) -> @engine.StreamGateStats {
  self.gate.total_stats()
}
