///|
/// What a control may watch besides its own state: time, the pointer or focus being inside a
/// region, the size a node was laid out at, and whether the window has key focus. Installed by
/// the first `timer` or `watch_*` call, so an app that watches nothing links none of this.
priv trait WatchHooks {
  /// The pointer moved or left; `SceneDriver.pointer_at` says where it is.
  fn pointer(Self) -> Unit
  /// Rereads everything against the frame the window just took.
  fn refresh(Self) -> Unit
  /// Brings the hover and focus readers up to date; whether one changed.
  fn sync_state(Self) -> Bool
  /// Brings the layout readers up to date after layout number `pass` of a frame, from 0; whether one
  /// changed and the frame lays out again. It says `false` for good once they cannot come to rest.
  fn sync_layout(Self, Int32) -> Bool
  /// A timer waits for its first frame, or is due.
  fn timers_ready(Self) -> Bool
  fn deadline(Self) -> UInt64?
  fn run_timers(Self) -> Unit
  /// Stops the clock of every running timer until the next frame.
  fn suspend(Self) -> Unit
  fn window_focus(Self, Bool) -> Unit
}

///|
priv enum TimerState {
  Idle
  /// Counts from the next frame. An input handler runs between frames, where the frame clock is
  /// as old as the last one, so a deadline taken there would come early.
  Armed(UInt64)
  Due(UInt64)
  Held(UInt64)
}

///|
/// A one-shot timer from `SceneDriver::timer`, idle until `start`.
struct Timer {
  driver : SceneDriver
  owner : Scope
  mut run : () -> Unit
  mut state : TimerState
  mut held : Bool
}

///|
priv struct WatchCtl {
  mut presses : Signal[UInt32]?
  mut visibility : Visibility?
  driver : SceneDriver
  timers : Array[Timer]
  hovers : Array[() -> Bool]
  mut pointers : Map[UInt64, Bool]?
  focuses : Array[() -> Bool]
  window_rects : Array[() -> Bool]
  layouts : Array[() -> Bool]
  /// The layout loop that is going on, or the last one (`sync_layout`): its number, its pass, the
  /// watched nodes that moved in answer to another one, and in how many passes readers were made.
  mut loops : Int32
  mut pass : Int32
  movers : Map[UInt64, Bool]
  mut batches : Int32
  mut batch_pass : Int32
  /// The node whose reader changed last.
  mut moved : @engine.StableId
  /// The layout readers never came to rest in this frame. They stay as they are until the next one,
  /// so that they do not ask for one frame after another.
  mut held : Bool
  /// Whether a scroll reader is behind the engine and needs a frame to catch up.
  behind : Array[() -> Bool]
  active : Signal[Bool]
  /// The topmost node under the pointer, kept only while someone watches hover.
  mut top : @engine.StableId
  mut reveal : RevealHook?
}

///|
fn SceneDriver::watch_ctl(self : SceneDriver) -> WatchCtl {
  match self.watch_ctl {
    Some(ctl) => ctl
    None => {
      let ctl : WatchCtl = {
        presses: None,
        visibility: None,
        driver: self,
        timers: [],
        hovers: [],
        pointers: None,
        focuses: [],
        window_rects: [],
        layouts: [],
        loops: 0,
        pass: 0,
        movers: Map([]),
        batches: 0,
        batch_pass: -1,
        moved: @engine.StableId::invalid(),
        held: false,
        behind: [],
        active: self.root_scope.signal(self.window_focused),
        top: @engine.StableId::invalid(),
        reveal: None,
      }
      self.watch_ctl = Some(ctl)
      self.watch = Some(ctl as &WatchHooks)
      // The hook holds the driver that holds it, which reference counting never frees.
      self.root_scope.on_cleanup(() => {
        self.watch_ctl = None
        self.watch = None
      })
      ctl
    }
  }
}

///|
fn[T] forget(items : Array[T], item : T) -> Unit {
  if items.search_by(x => physical_equal(x, item)) is Some(i) {
    items.remove(i) |> ignore
    if items.is_empty() {
      items.shrink_to_fit()
    }
  }
}

///|
/// A timer that calls `run` once after each `start`, as application code at the start of a frame.
/// It belongs to `owner`: disposing that scope or one around it stops it for good and lets go of
/// `run`, so `run` may hold the timer it belongs to. The host sleeps until it is due. A hidden
/// window neither counts nor wakes for it; the rest of the delay runs once the window is shown
/// again. It counts on the clock of `set_frame_time_ns`.
pub fn SceneDriver::timer(
  self : SceneDriver,
  owner : Scope,
  run : () -> Unit,
) -> Timer {
  let timer : Timer = { driver: self, owner, run, state: Idle, held: false, }
  if owner.is_disposed() {
    timer.run = () => ()
  } else {
    let ctl = self.watch_ctl()
    ctl.timers.push(timer)
    owner.on_cleanup(() => {
      timer.run = () => ()
      timer.state = Idle
      forget(ctl.timers, timer)
    })
  }
  timer
}

///|
/// Whether the owner and every scope around it are live. A scope is marked disposed before its
/// children and cleanups go, one by one, and any of those may draw a frame.
fn Timer::is_live(self : Timer) -> Bool {
  for cursor = Some(self.owner); cursor is Some(s); cursor = s.parent {
    if s.disposed {
      return false
    }
  }
  true
}

///|
/// Counts `delay_ms` from now, in place of whatever was left. While paused it only takes the new
/// delay.
pub fn Timer::start(self : Timer, delay_ms : Int32) -> Unit {
  guard self.is_live() else { return }
  let ms = delay_ms.max(0).to_uint64()
  self.state = if self.held { Held(ms) } else { Armed(ms) }
}

///|
pub fn Timer::stop(self : Timer) -> Unit {
  self.state = Idle
}

///|
/// A paused timer keeps what is left of its delay until it is let go.
pub fn Timer::set_paused(self : Timer, paused : Bool) -> Unit {
  self.held = paused
  match (self.state, paused) {
    (Armed(left), true) => self.state = Held(left)
    (Due(at), true) => self.state = Held(left_until(at, self.driver.frame_ms()))
    (Held(left), false) => self.state = Armed(left)
    _ => ()
  }
}

///|
/// Whether a delay was started and `run` has not been called for it, paused or not.
pub fn Timer::is_pending(self : Timer) -> Bool {
  !(self.state is Idle)
}

///|
fn left_until(at : UInt64, now : UInt64) -> UInt64 {
  if at > now {
    at - now
  } else {
    0UL
  }
}

///|
/// A reader that starts from what `now` reads and, once the node is gone, says `gone` to readers
/// that outlive it.
fn[T : Eq] SceneDriver::watch_node(
  self : SceneDriver,
  node : NodeHandle,
  items : (WatchCtl) -> Array[() -> Bool],
  now : (WatchCtl) -> T?,
  gone : T,
) -> () -> T {
  guard self.owns_node(node) else { return () => gone }
  let ctl = self.watch_ctl()
  let list = items(ctl)
  let value = node.scope().signal(now(ctl).unwrap_or(gone))
  let key = pack_id(node.id())
  let (made_in, batch) = ctl.count_batch()
  let update = () => {
    guard now(ctl) is Some(next) && value.set_if_changed(next) else {
      return false
    }
    ctl.moved = node.id()
    if ctl.pass > 0 && (made_in != ctl.loops || batch <= batches_max) {
      ctl.movers[key] = true
    }
    true
  }
  list.push(update)
  node
  .scope()
  .on_cleanup(() => {
    ctl.movers.remove(key)
    forget(list, update)
    value.set_if_changed(gone) |> ignore
  })
  () => if node.scope().is_disposed() { gone } else { value.get() }
}

///|
/// Whether the pointer is over `node` or anything inside it, painted or not; a reactive read. What
/// covers the node, another layer say, takes the pointer from it. False once the node is gone.
pub fn SceneDriver::watch_hover(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> Bool {
  self.watch_hit(node, false, (_, inside) => inside)
}

///|
/// Track one projection of the accepted hit. A boolean reader does not
/// invalidate when the pointer moves between two points inside the node.
fn[T : Eq] SceneDriver::watch_hit(
  self : SceneDriver,
  node : NodeHandle,
  gone : T,
  read : (WatchCtl, Bool) -> T,
) -> () -> T {
  self.watch_node(
    node,
    ctl => {
      if ctl.hovers.is_empty() {
        ctl.locate()
      }
      ctl.hovers
    },
    ctl => Some(read(ctl, ctl.inside(node, ctl.top))),
    gone,
  )
}

///|
/// Whether keyboard focus is on `node` or inside it; a reactive read. False once the node is gone.
pub fn SceneDriver::watch_focus(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> Bool {
  self.watch_node(
    node,
    ctl => ctl.focuses,
    ctl => Some(ctl.inside(node, self.owner_focus())),
    false,
  )
}

///|
/// The rectangle `node` was laid out at, relative to its parent; a reactive read, zero before the
/// first layout and once the node is gone. A change reruns its readers and the layout within the
/// same frame, so a line of nodes that each follow the one before is in place in the frame that
/// shows it. A node must not follow itself: when the layout does not come to rest, the frame shows
/// the last one, the reader keeps the value before it, and the mistake is reported
/// (`FaultCode::LayoutNeverEnds`).
pub fn SceneDriver::watch_layout(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @engine.LayoutRect {
  let zero = @engine.LayoutRect::zero()
  self.watch_node(
    node,
    ctl => ctl.layouts,
    _ => self.scene.layout_rect(node.id()),
    zero,
  )
}

///|
/// Where `node` is in the window; a reactive read that follows its ancestors, their scrolling and
/// their transforms, past what a spring animates.
pub fn SceneDriver::watch_window_rect(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @nb.Rect {
  let zero = @nb.Rect::zero()
  self.watch_node(
    node,
    ctl => ctl.window_rects,
    _ => self.scene.window_rect(node.id()),
    zero,
  )
}

///|
/// Whether the window has key focus; a reactive read.
pub fn SceneDriver::window_active(self : SceneDriver) -> Bool {
  guard !self.root_scope.is_disposed() else { return self.window_focused }
  self.watch_ctl().active.get()
}

///|
/// Whether `id` is `node` or lies inside it, in the live tree.
fn WatchCtl::inside(
  self : WatchCtl,
  node : NodeHandle,
  id : @engine.StableId,
) -> Bool {
  guard id.is_present() && self.driver.scene.is_valid(id) else { return false }
  let key = pack_id(node.id())
  self.driver.scene.ax_live_is_hidden(id, p => pack_id(engine_unpack(p)) == key)
}

///|
fn WatchCtl::locate(self : WatchCtl) -> Unit {
  self.top = match self.driver.pointer_at {
    Some((x, y)) => {
      let id = self.driver.hit_accepted(x, y, false)
      if id.is_present() && self.driver.layer_ok(id) {
        id
      } else {
        @engine.StableId::invalid()
      }
    }
    _ => @engine.StableId::invalid()
  }
}

///|
fn sync_watches(list : Array[() -> Bool]) -> Bool {
  let mut changed = false
  for update in list {
    changed = update() || changed
  }
  changed
}

///|
impl WatchHooks for WatchCtl with fn pointer(self) {
  if !self.hovers.is_empty() {
    self.locate()
  }
  WatchHooks::sync_state(self) |> ignore
}

///|
impl WatchHooks for WatchCtl with fn refresh(self) {
  if !self.hovers.is_empty() {
    self.locate()
  }
  WatchHooks::sync_state(self) |> ignore
  if !self.held {
    self.read_layout() |> ignore
  }
}

///|
impl WatchHooks for WatchCtl with fn sync_state(self) {
  let hover = sync_watches(self.hovers)
  sync_watches(self.focuses) || hover
}

///|
fn WatchCtl::read_layout(self : WatchCtl) -> Bool {
  let moved = sync_watches(self.window_rects)
  sync_watches(self.layouts) || moved
}

///|
/// How often a node may move because of its own reader within one frame, before it has to be still.
let layout_passes : Int32 = 8

///|
/// In how many passes new readers may be made that earn the layout more of them. A mistake that makes
/// one in every pass would go on for ever.
let batches_max : Int32 = 64

///|
/// Notes that a reader is made. Returns the loop and which of the passes that make some it is.
fn WatchCtl::count_batch(self : WatchCtl) -> (Int32, Int32) {
  if self.batch_pass != self.pass {
    self.batch_pass = self.pass
    self.batches += 1
  }
  (self.loops, self.batches)
}

///|
/// Watched nodes that follow each other in a line come to rest one per pass, so a line of any length
/// has settled after as many passes as nodes have moved in answer to another one, which is any move
/// past the first pass; a node that has gone meanwhile left the pass that made the next one. What
/// still moves then moves itself.
impl WatchHooks for WatchCtl with fn sync_layout(self, pass) {
  if pass == 0 {
    self.held = false
    self.moved = @engine.StableId::invalid()
    self.loops += 1
    self.movers.clear()
    self.batches = 0
    self.batch_pass = -1
  }
  self.pass = pass
  guard !self.held && self.read_layout() else { return false }
  let earned = self.movers.length() + self.batches.min(batches_max)
  if pass + 1 >= layout_passes + earned {
    self.held = true
    self.driver.graph.report(
      Fault::new(
        LayoutNeverEnds,
        node?=if self.moved.is_present() { Some(self.moved) } else { None },
      ),
    )
  }
  true
}

///|
impl WatchHooks for WatchCtl with fn timers_ready(self) {
  let now = self.driver.frame_ms()
  self.timers
  .iter()
  .any(t => {
    match t.state {
      Armed(_) => true
      Due(at) => at <= now
      Idle | Held(_) => false
    }
  }) ||
  self.behind.iter().any(f => f())
}

///|
impl WatchHooks for WatchCtl with fn deadline(self) {
  let mut next : UInt64? = None
  for t in self.timers {
    if t.state is Due(at) {
      next = Some(next.map(old => old.min(at)).unwrap_or(at))
    }
  }
  next
}

///|
impl WatchHooks for WatchCtl with fn run_timers(self) {
  let now = self.driver.frame_ms()
  for t in self.timers.copy() {
    if t.state is Due(at) && at <= now && t.is_live() {
      t.state = Idle
      self.driver.invoke_app(t.run)
    }
  }
  for t in self.timers {
    if t.state is Armed(left) {
      t.state = Due(now + left)
    }
  }
}

///|
impl WatchHooks for WatchCtl with fn suspend(self) {
  if self.visibility is Some(v) {
    v.epoch += 1
  }
  let now = self.driver.frame_ms()
  for t in self.timers {
    if t.state is Due(at) {
      t.state = Armed(left_until(at, now))
    }
  }
}

///|
impl WatchHooks for WatchCtl with fn window_focus(self, focused) {
  self.active.set_if_changed(focused) |> ignore
}

///|
/// The pointer from the node's top left corner, in the node's own points as the accepted frame
/// shows it, zoomed or not; absent outside the node or behind a layer.
pub fn SceneDriver::watch_pointer(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> (Float, Float)? {
  if self.owns_node(node) {
    let ctl = self.watch_ctl()
    let nodes = match ctl.pointers {
      Some(nodes) => nodes
      None => {
        let nodes = Map([])
        ctl.pointers = Some(nodes)
        nodes
      }
    }
    let key = pack_id(node.id())
    if !nodes.contains(key) {
      nodes[key] = true
      node.scope().on_cleanup(() => nodes.remove(key))
    }
  }
  self.watch_hit(node, None, (_, inside) => {
    if inside &&
      self.pointer_at is Some((x, y)) &&
      self.scene.accepted_node(node.id()) is Some(at) {
      Some(at.local_point(x, y))
    } else {
      None
    }
  })
}

///|
/// A reactive counter for pointer presses and keys in this window.
/// Reading it never takes an event away from its target.
pub fn SceneDriver::watch_presses(self : SceneDriver) -> () -> UInt32 {
  let ctl = self.watch_ctl()
  let count = ctl.presses.unwrap_or_else(() => self.root_scope.signal(0U))
  ctl.presses = Some(count)
  () => count.get()
}

///|
fn SceneDriver::note_press(self : SceneDriver) -> Unit {
  if self.watch_ctl is Some({ presses: Some(count), .. }) {
    count.set(count.peek() + 1U)
  }
}
