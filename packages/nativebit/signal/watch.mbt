///|
/// What a control may watch besides its own state: time, the pointer or focus being inside a
/// region, the size a node was laid out at, and whether the window has key focus. Installed by
/// the first `timer` or `watch_*` call, so an app that watches nothing links none of this.
priv trait WatchHooks {
  fn pointer(Self, Float, Float, @engine.PointerPhase) -> Unit
  /// Rereads everything against the frame the window just took.
  fn refresh(Self) -> Unit
  /// Brings the hover and focus readers up to date; whether one changed.
  fn sync_state(Self) -> Bool
  /// Brings the layout readers up to date; whether one changed.
  fn sync_layout(Self) -> Bool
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
  run : () -> Unit
  mut state : TimerState
  mut held : Bool
  mut live : Bool
}

///|
priv struct NodeWatch[T] {
  node : NodeHandle
  value : Signal[T]
}

///|
priv struct WatchCtl {
  driver : SceneDriver
  timers : Array[Timer]
  hovers : Array[NodeWatch[Bool]]
  focuses : Array[NodeWatch[Bool]]
  layouts : Array[NodeWatch[@engine.LayoutRect]]
  active : Signal[Bool]
  /// Where the pointer is, `None` once it left, and the topmost node there.
  mut at : (Float, Float)?
  mut top : @engine.StableId
}

///|
fn SceneDriver::watch_ctl(self : SceneDriver) -> WatchCtl {
  match self.watch_ctl {
    Some(ctl) => ctl
    None => {
      let ctl : WatchCtl = {
        driver: self,
        timers: [],
        hovers: [],
        focuses: [],
        layouts: [],
        active: self.root_scope.signal(self.window_focused),
        at: None,
        top: @engine.StableId::invalid(),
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
/// It belongs to `owner`: disposing that scope stops it for good. The host sleeps until it is due.
/// A hidden window neither counts nor wakes for it; the rest of the delay runs once the window is
/// shown again. It counts on the clock of `set_frame_time_ns`.
pub fn SceneDriver::timer(
  self : SceneDriver,
  owner : Scope,
  run : () -> Unit,
) -> Timer {
  let timer : Timer = {
    driver: self,
    run,
    state: Idle,
    held: false,
    live: !owner.is_disposed(),
  }
  if timer.live {
    let ctl = self.watch_ctl()
    ctl.timers.push(timer)
    owner.on_cleanup(() => {
      timer.live = false
      timer.state = Idle
      forget(ctl.timers, timer)
    })
  }
  timer
}

///|
/// Counts `delay_ms` from now, in place of whatever was left. While paused it only takes the new
/// delay.
pub fn Timer::start(self : Timer, delay_ms : Int32) -> Unit {
  guard self.live else { return }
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
fn[T] SceneDriver::watch_node(
  self : SceneDriver,
  node : NodeHandle,
  items : (WatchCtl) -> Array[NodeWatch[T]],
  initial : T,
) -> () -> T {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return () => initial
  }
  let list = items(self.watch_ctl())
  let entry : NodeWatch[T] = { node, value: node.scope().signal(initial), }
  list.push(entry)
  node.scope().on_cleanup(() => forget(list, entry))
  () => if node.scope().is_disposed() { initial } else { entry.value.get() }
}

///|
/// Whether the pointer is over `node` or anything inside it, painted or not; a reactive read. What
/// covers the node, another layer say, takes the pointer from it.
pub fn SceneDriver::watch_hover(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> Bool {
  self.watch_node(node, ctl => ctl.hovers, false)
}

///|
/// Whether keyboard focus is on `node` or inside it; a reactive read.
pub fn SceneDriver::watch_focus(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> Bool {
  self.watch_node(node, ctl => ctl.focuses, false)
}

///|
/// The rectangle `node` was laid out at, relative to its parent; a reactive read, zero before the
/// first layout. A change reruns its readers and the layout within the same frame, a few times at
/// most, so what a reader changes must not change what it reads.
pub fn SceneDriver::watch_layout(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @engine.LayoutRect {
  self.watch_node(node, ctl => ctl.layouts, @engine.LayoutRect::zero())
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
  self.top = match self.at {
    Some((x, y)) if !self.hovers.is_empty() => {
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
fn WatchCtl::write(
  self : WatchCtl,
  list : Array[NodeWatch[Bool]],
  id : @engine.StableId,
) -> Bool {
  let mut changed = false
  for w in list {
    if w.value.set_if_changed(self.inside(w.node, id)) {
      changed = true
    }
  }
  changed
}

///|
impl WatchHooks for WatchCtl with fn pointer(self, x, y, phase) {
  self.at = if phase is Cancel { None } else { Some((x, y)) }
  self.locate()
  WatchHooks::sync_state(self) |> ignore
}

///|
impl WatchHooks for WatchCtl with fn refresh(self) {
  self.locate()
  WatchHooks::sync_state(self) |> ignore
  WatchHooks::sync_layout(self) |> ignore
}

///|
impl WatchHooks for WatchCtl with fn sync_state(self) {
  let hover = self.write(self.hovers, self.top)
  let focus = self.write(self.focuses, self.driver.owner_focus())
  hover || focus
}

///|
impl WatchHooks for WatchCtl with fn sync_layout(self) {
  let mut changed = false
  for w in self.layouts {
    if self.driver.scene.layout_rect(w.node.id()) is Some(r) &&
      w.value.set_if_changed(r) {
      changed = true
    }
  }
  changed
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
  })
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
    if t.live && t.state is Due(at) && at <= now {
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
