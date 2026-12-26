///|
pub(all) enum ScrollAlign {
  Nearest
  Start
  Center
  End
}

///|
/// How many frames in a row an effect may ask for by moving a watched scroll, on top of one for
/// each reader. A chain that ends cannot be told from one that never does, so this is far past what
/// a real one takes and still well under a second.
let scroll_echo_max : Int32 = 32

///|
priv struct ScrollHook {
  readers : Array[Scroll]
  groups : Map[(Int32, UInt32), Array[Scroll]]
  /// The frames in a row that nothing but such an effect asked for.
  mut echoes : Int32
  /// Reads the offsets and runs what follows them; whether one had changed.
  sync : (&@engine.TextLayoutPort) -> Bool
  /// Whether something moved a node after `sync` was done with it.
  strayed : () -> Bool
  /// A wheel or trackpad event moved a node.
  wheeled : () -> Unit
}

///|
pub struct Scroll {
  node : NodeHandle
  priv driver : SceneDriver
  priv pos : Signal[(Double, Double)]
  priv size : Signal[(Double, Double)]
  priv extent : Signal[(Double, Double)]
  priv edges : Signal[(Bool, Bool, Bool, Bool)]
  priv rest : Signal[Bool]
  priv step : Ref[() -> Unit]
  priv timer : Timer
  priv grace : Timer
  priv reduced : () -> Bool
  priv mut wheels : Int32
  /// Where the last frame left the content.
  priv mut left : (Double, Double)?
}

///|
/// Distance from the inline start and top. The underlying scene uses physical x.
pub fn Scroll::offset(self : Scroll) -> (Double, Double) {
  let (x, y) = self.pos.get()
  if self.direction() is Rtl {
    ((self.content().0 - self.viewport().0 - x).max(0.0), y)
  } else {
    (x, y)
  }
}

///|
pub fn Scroll::direction(self : Scroll) -> WritingDirection {
  self.driver.direction(self.node.scope())
}

///|
pub fn Scroll::viewport(self : Scroll) -> (Double, Double) {
  self.size.get()
}

///|
pub fn Scroll::content(self : Scroll) -> (Double, Double) {
  self.extent.get()
}

///|
/// Left, top, right, bottom.
pub fn Scroll::at_edge(self : Scroll) -> (Bool, Bool, Bool, Bool) {
  self.edges.get()
}

///|
/// Whether nothing moves the content: no wheel, finger or momentum is still scrolling it, and no
/// smooth `set_offset` is on its way. True before the first scroll.
pub fn Scroll::at_rest(self : Scroll) -> Bool {
  self.rest.get()
}

///|
/// How many wheel and trackpad events have moved the content since the reader was made; not a
/// reactive read. What moves its content itself tells by it which motion a person started.
pub fn Scroll::user_scrolls(self : Scroll) -> Int32 {
  self.wheels
}

///|
/// Every reader of the same node, this one too: any of them may be the one that moves it.
fn Scroll::peers(self : Scroll) -> Iter[Scroll] {
  let id = self.node.id()
  match self.driver.scroll_hook {
    Some(h) => h.groups.get_or_default((id.idx, id.gen), []).iter()
    None => Iter::empty()
  }
}

///|
fn Scroll::moving(self : Scroll) -> Bool {
  self.peers().any(s => s.timer.is_pending()) ||
  self.driver.scene.is_scroll_unsettled(self.node.id())
}

///|
/// Whether the content stands elsewhere than the last read said.
fn Scroll::moved(self : Scroll) -> Bool {
  let id = self.node.id()
  self.node.is_alive() &&
  self.driver.scene.layout_rect(id) is Some(_) &&
  self.driver.scene.scroll_offset_d(id) is Some(now) &&
  now != self.pos.peek()
}

///|
/// The engine waits a moment after a finger lifts for the momentum that may follow. Nothing else
/// wakes the window when none does.
fn Scroll::grace_due(self : Scroll) -> Bool {
  let scene = self.driver.scene
  !self.grace.is_pending() &&
  scene.has_pending_scroll_settle() &&
  scene.is_scroll_unsettled(self.node.id())
}

///|
fn Scroll::sync(self : Scroll) -> Bool {
  let scene = self.driver.scene
  let id = self.node.id()
  guard self.node.is_alive() else { return false }
  if self.grace_due() {
    self.grace.start(33)
  }
  let r = self.rest.set_if_changed(!self.moving())
  guard scene.layout_rect(id) is Some(rect) &&
    scene.scroll_offset_d(id) is Some((x, y)) else {
    return r
  }
  let (a, b) = scene.scroll_limits(id)
  let w = rect.w.to_double()
  let h = rect.h.to_double()
  // An effect moved it after the last read and then something else moved it back: that is a move.
  let p = if self.left is Some(left) && left != (x, y) {
    self.pos.set((x, y))
    true
  } else {
    self.pos.set_if_changed((x, y))
  }
  let v = self.size.set_if_changed((w, h))
  let c = self.extent.set_if_changed(scene.scroll_content(id))
  let e = self.edges.set_if_changed((x <= 0.0, y <= 0.0, x >= a, y >= b))
  p || v || c || e || r
}

///|
/// Reads every offset and runs the effects that follow them. One that moves a watched scroll is
/// read in the next frame, up to the limit; then the content goes back to what was last read.
fn ScrollHook::follow(
  self : ScrollHook,
  driver : SceneDriver,
  shaper : &@engine.TextLayoutPort,
) -> Bool {
  let at = (s : Scroll) => driver.scene.scroll_offset_d(s.node.id())
  let mut dirty = false
  for s in self.readers {
    // Input, a timer, momentum or the model moved it since the last frame.
    if at(s) != s.left {
      self.echoes = 0
    }
    if s.sync() {
      dirty = true
    }
  }
  if dirty {
    driver.flush_and_layout(shaper)
  }
  if self.readers.iter().any(s => s.moved()) {
    dirty = true
    self.echoes += 1
    if self.echoes > self.readers.length() + scroll_echo_max {
      self.echoes = 0
      for s in self.readers {
        if s.moved() {
          let (x, y) = s.pos.peek()
          driver.scene.apply_scroll_request(s.node.id(), x, y) |> ignore
        }
      }
      driver.flush_and_layout(shaper)
    }
  } else {
    self.echoes = 0
  }
  for s in self.readers {
    s.left = at(s)
  }
  dirty
}

///|
/// Reads where `node` is scrolled to, as reactive reads, and moves it. The reads change once per
/// frame, before what follows them runs.
///
/// An effect that reads one scroll may move another, or the same: the move is read in the frame
/// after. Effects that keep moving what they read, such as two lists that each follow the other to a
/// different place, are stopped once nothing else has moved a scroll for 32 frames and one more for
/// each reader: the content then stays where the last read said. A chain that ends by itself within
/// that gets to its end.
pub fn SceneDriver::watch_scroll(
  self : SceneDriver,
  node : NodeHandle,
  reduced_motion~ : () -> Bool = () => false,
) -> Scroll {
  let node = if self.owns_node(node) { node } else { self.inactive_node() }
  let sc = node.scope()
  let step : Ref[() -> Unit] = Ref(() => ())
  let s : Scroll = {
    node,
    driver: self,
    pos: sc.signal((0.0, 0.0)),
    size: sc.signal((0.0, 0.0)),
    extent: sc.signal((0.0, 0.0)),
    edges: sc.signal((true, true, true, true)),
    rest: sc.signal(true),
    step,
    timer: self.timer(sc, () => (step.val)()),
    grace: self.timer(sc, () => {
      self.scene.tick_scroll_inertia(self.frame_ns) |> ignore
      self.drop_scroll_settled()
    }),
    reduced: reduced_motion,
    wheels: 0,
    left: None,
  }
  guard node.is_alive() else { return s }
  // An effect that scrolls while the frame reads the offsets leaves them behind too.
  let behind = () => {
    s.node.is_alive() &&
    (s.rest.peek() == s.moving() || s.grace_due() || s.moved())
  }
  let { behind: watched, .. } = self.watch_ctl()
  watched.push(behind)
  let hook = match self.scroll_hook {
    Some(h) => h
    None => {
      let readers : Array[Scroll] = []
      let mut hook : ScrollHook? = None
      let made : ScrollHook = {
        readers,
        groups: Map([]),
        echoes: 0,
        sync: shaper => hook is Some(h) && h.follow(self, shaper),
        strayed: () => {
          readers
          .iter()
          .any(s => self.scene.scroll_offset_d(s.node.id()) != s.left)
        },
        wheeled: () => {
          let id = self.scene.last_scrolled()
          for s in readers {
            if s.node.id() == id {
              s.wheels += 1
              // The person has the last word over a smooth move of the same content.
              s.timer.stop()
            }
          }
        },
      }
      hook = Some(made)
      self.scroll_hook = hook
      made
    }
  }
  let readers = hook.readers
  let id = node.id()
  let key = (id.idx, id.gen)
  let group = hook.groups.get_or_init(key, () => [])
  group.push(s)
  readers.push(s)
  sc.on_cleanup(() => {
    step.val = () => ()
    forget(readers, s)
    forget(group, s)
    if group.is_empty() {
      hook.groups.remove(key)
    }
    forget(watched, behind)
    if readers.is_empty() {
      self.scroll_hook = None
    }
  })
  s.sync() |> ignore
  s
}

///|
/// Moves the content, at once or, with `smooth`, over a moment. The last move wins, whichever reader
/// of the node made it; a wheel or trackpad that scrolls this node ends a smooth one.
pub fn Scroll::set_offset(
  self : Scroll,
  x : Double,
  y : Double,
  smooth~ : Bool = false,
) -> Unit {
  let scene = self.driver.scene
  let id = self.node.id()
  guard self.node.is_alive() && scene.scroll_offset_d(id) is Some((a, b)) else {
    return
  }
  let x = if self.direction() is Rtl {
    scene.scroll_limits(id).0 - x
  } else {
    x
  }
  for s in self.peers() {
    s.timer.stop()
  }
  if !smooth || self.driver.motion_reduced || (self.reduced)() {
    scene.apply_scroll_request(id, x, y) |> ignore
    return
  }
  let (mx, my) = scene.scroll_limits(id)
  let x = x.clamp(min=0.0, max=mx)
  let y = y.clamp(min=0.0, max=my)
  let mut start : UInt64? = None
  self.step.val = () => {
    let now = self.driver.frame_ms()
    if start is None {
      start = Some(now)
    }
    let elapsed = (now - start.unwrap_or(now)).to_double()
    let t = if self.driver.motion_reduced || (self.reduced)() {
      0.0
    } else {
      (1.0 - elapsed / 180.0).max(0.0)
    }
    scene.apply_scroll_request(
      id,
      x + (a - x) * t * t * t,
      y + (b - y) * t * t * t,
    )
    |> ignore
    if t > 0.0 {
      self.timer.start(16)
    } else {
      self.step.val = () => ()
    }
  }
  self.timer.start(16)
}

///|
pub fn Scroll::scroll_by(
  self : Scroll,
  dx : Double,
  dy : Double,
  smooth~ : Bool = false,
) -> Unit {
  if self.driver.scene.scroll_offset_d(self.node.id()) is Some((x, y)) {
    let start = if self.direction() is Rtl {
      self.driver.scene.scroll_limits(self.node.id()).0 - x
    } else {
      x
    }
    self.set_offset(start + dx, y + dy, smooth~)
  }
}

///|
fn scroll_delta(
  start : Double,
  len : Double,
  view : Double,
  align : ScrollAlign,
) -> Double {
  let end = start + len - view
  match align {
    Start => start
    End => end
    Center => (start + end) / 2.0
    Nearest =>
      if start < 0.0 && end < 0.0 {
        start.max(end)
      } else if start > 0.0 && end > 0.0 {
        start.min(end)
      } else {
        0.0
      }
  }
}

///|
fn Scroll::reveal(
  self : Scroll,
  id : @engine.StableId,
  align : ScrollAlign,
  smooth : Bool,
) -> Unit {
  let scene = self.driver.scene
  let parent = self.node.id()
  let mut inset = 0.0
  guard id != parent &&
    scene.is_valid(id) &&
    scene.ax_live_is_hidden(id, p => {
      if self.driver.layout_hook is Some(h) && h.insets.get(p) is Some(gap) {
        inset = gap
      }
      engine_unpack(p) == parent
    }) &&
    scene.abs_rect(parent) is Some(r) &&
    scene.rect_within(id, parent) is Some(c) else {
    return
  }
  self.scroll_by(
    scroll_delta(
      self.direction().offset(c.x.to_double(), (r.w - c.w).to_double()),
      c.w.to_double(),
      r.w.to_double(),
      align,
    ),
    scroll_delta(
      c.y.to_double() - inset,
      c.h.to_double(),
      r.h.to_double() - inset,
      align,
    ),
    smooth~,
  )
}

///|
pub fn Scroll::into_view(
  self : Scroll,
  child : NodeHandle,
  align~ : ScrollAlign = Nearest,
  smooth~ : Bool = false,
) -> Unit {
  if physical_equal(child.scene(), self.driver.scene) {
    self.reveal(child.id(), align, smooth)
  }
}

///|
fn Scroll::row(
  self : Scroll,
  top : Double,
  height : Double,
  align : ScrollAlign,
  smooth : Bool,
) -> Unit {
  let scene = self.driver.scene
  guard scene.scroll_offset_d(self.node.id()) is Some((_, y)) &&
    scene.layout_rect(self.node.id()) is Some(r) else {
    return
  }
  self.scroll_by(
    0.0,
    scroll_delta(top - y, height, r.h.to_double(), align),
    smooth~,
  )
}

///|
pub fn Scroll::fixed_row(
  self : Scroll,
  list : VirtualListHandle,
  index : Int32,
  align~ : ScrollAlign = Nearest,
  smooth~ : Bool = false,
) -> Unit {
  if list.id() == self.node.id() && index >= 0 && index < list.total_rows() {
    self.row(index.to_double() * list.row_h, list.row_h, align, smooth)
  }
}

///|
pub fn Scroll::variable_row(
  self : Scroll,
  list : VarListHandle,
  index : Int32,
  align~ : ScrollAlign = Nearest,
  smooth~ : Bool = false,
) -> Unit {
  if list.id() == self.node.id() && index >= 0 && index < list.total_rows() {
    self.row(list.row_top(index), list.row_height(index), align, smooth)
  }
}
