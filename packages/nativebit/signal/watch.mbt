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
  owner : Scope
  mut run : () -> Unit
  mut state : TimerState
  mut held : Bool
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
  positions : Array[() -> Bool]
  hovers : Array[NodeWatch[Bool]]
  focuses : Array[NodeWatch[Bool]]
  window_rects : Array[NodeWatch[@nb.Rect]]
  layouts : Array[NodeWatch[@engine.LayoutRect]]
  active : Signal[Bool]
  /// The topmost node under the pointer, kept only while someone watches hover.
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
        positions: [],
        hovers: [],
        focuses: [],
        window_rects: [],
        layouts: [],
        active: self.root_scope.signal(self.window_focused),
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
  items : (WatchCtl) -> Array[NodeWatch[T]],
  now : (WatchCtl) -> T,
  gone : T,
) -> () -> T {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return () => gone
  }
  let ctl = self.watch_ctl()
  let list = items(ctl)
  let entry : NodeWatch[T] = { node, value: node.scope().signal(now(ctl)), }
  list.push(entry)
  node
  .scope()
  .on_cleanup(() => {
    forget(list, entry)
    // Runs before the signal lets go of its readers, which is registered above.
    entry.value.set_if_changed(gone) |> ignore
  })
  () => if node.scope().is_disposed() { gone } else { entry.value.get() }
}

///|
/// Whether the pointer is over `node` or anything inside it, painted or not; a reactive read. What
/// covers the node, another layer say, takes the pointer from it. False once the node is gone.
pub fn SceneDriver::watch_hover(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> Bool {
  self.watch_node(
    node,
    ctl => ctl.hovers,
    ctl => {
      if ctl.hovers.is_empty() {
        ctl.locate()
      }
      ctl.inside(node, ctl.top)
    },
    false,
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
    ctl => ctl.inside(node, self.owner_focus()),
    false,
  )
}

///|
/// The rectangle `node` was laid out at, relative to its parent; a reactive read, zero before the
/// first layout and once the node is gone. A change reruns its readers and the layout within the
/// same frame, a few times at most, so what a reader changes must not change what it reads.
pub fn SceneDriver::watch_layout(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @engine.LayoutRect {
  let zero = @engine.LayoutRect::zero()
  self.watch_node(
    node,
    ctl => ctl.layouts,
    _ => self.scene.layout_rect(node.id()).unwrap_or(zero),
    zero,
  )
}

///|
/// Where `node` is in the window; a reactive read that follows its ancestors and their scrolling.
pub fn SceneDriver::watch_window_rect(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> @nb.Rect {
  let zero = @nb.Rect::zero()
  self.watch_node(
    node,
    ctl => ctl.window_rects,
    _ => self.scene.abs_rect(node.id()).unwrap_or(zero),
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
  WatchHooks::sync_layout(self) |> ignore
}

///|
impl WatchHooks for WatchCtl with fn sync_state(self) {
  let hover = self.write(self.hovers, self.top)
  let focus = self.write(self.focuses, self.driver.owner_focus())
  let mut changed = hover || focus
  for update in self.positions {
    changed = update() || changed
  }
  changed
}

///|
impl WatchHooks for WatchCtl with fn sync_layout(self) {
  let mut changed = false
  for w in self.window_rects {
    if self.driver.scene.abs_rect(w.node.id()) is Some(r) &&
      w.value.set_if_changed(r) {
      changed = true
    }
  }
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
/// The pointer in local points, absent outside the node or behind a layer.
pub fn SceneDriver::watch_pointer(
  self : SceneDriver,
  node : NodeHandle,
) -> () -> (Float, Float)? {
  let inside = self.watch_hover(node)
  let sc = node.scope()
  guard !sc.is_disposed() && physical_equal(self.scene, node.scene()) else {
    return () => None
  }
  let ctl = self.watch_ctl()
  let point : Signal[(Float, Float)?] = sc.signal(None)
  let update = () => {
    let coords = if inside() &&
      self.pointer_at is Some((x, y)) &&
      self.scene.abs_rect(node.id()) is Some(r) {
      Some((x - r.x, y - r.y))
    } else {
      None
    }
    point.set_if_changed(coords)
  }
  sc.graph().untrack(update) |> ignore
  ctl.positions.push(update)
  sc.on_cleanup(() => {
    forget(ctl.positions, update)
    point.set(None)
  })
  () => point.get()
}
