///|
pub(all) enum ScrollAlign {
  Nearest
  Start
  Center
  End
}

///|
priv struct ScrollHook {
  mut wheel : Int32
  readers : Array[() -> Bool]
  sync : () -> Bool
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
}

///|
pub fn Scroll::offset(self : Scroll) -> (Double, Double) {
  self.pos.get()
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
fn Scroll::moving(self : Scroll) -> Bool {
  let id = self.node.id()
  // Another reader of the same node may be the one that moves it.
  self.driver.watch_ctl().glides
  .iter()
  .any(g => g.0.id() == id && g.1.is_pending()) ||
  self.driver.scene.is_scroll_unsettled(id)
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
  let p = self.pos.set_if_changed((x, y))
  let v = self.size.set_if_changed((w, h))
  let c = self.extent.set_if_changed(scene.scroll_content(id))
  let e = self.edges.set_if_changed((x <= 0.0, y <= 0.0, x >= a, y >= b))
  p || v || c || e || r
}

///|
pub fn SceneDriver::watch_scroll(
  self : SceneDriver,
  node : NodeHandle,
  reduced_motion~ : () -> Bool = () => false,
) -> Scroll {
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
  }
  // An effect that scrolls while the frame reads the offsets leaves them behind too.
  let behind = () => {
    s.node.is_alive() &&
    (
      s.rest.peek() == s.moving() ||
      s.grace_due() ||
      (
        self.scene.layout_rect(node.id()) is Some(_) &&
        self.scene.scroll_offset_d(node.id()) is Some(now) &&
        now != s.pos.peek()
      )
    )
  }
  let { behind: watched, glides, .. } = self.watch_ctl()
  watched.push(behind)
  let glide = (node, s.timer)
  glides.push(glide)
  let readers = match self.scroll_hook {
    Some(h) => h.readers
    None => {
      let readers : Array[() -> Bool] = []
      self.scroll_hook = Some({
        wheel: 0,
        readers,
        sync: () => {
          let mut dirty = false
          for read in readers {
            if read() {
              dirty = true
            }
          }
          dirty
        },
      })
      readers
    }
  }
  let read = () => s.sync()
  readers.push(read)
  sc.on_cleanup(() => {
    step.val = () => ()
    forget(readers, read)
    forget(watched, behind)
    forget(glides, glide)
    if readers.is_empty() {
      self.scroll_hook = None
    }
  })
  s.sync() |> ignore
  s
}

///|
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
  self.timer.stop()
  self.step.val = () => ()
  if !smooth || self.driver.reduced_scroll || (self.reduced)() {
    scene.apply_scroll_request(id, x, y) |> ignore
    return
  }
  let (mx, my) = scene.scroll_limits(id)
  let x = x.clamp(min=0.0, max=mx)
  let y = y.clamp(min=0.0, max=my)
  let mut start : UInt64? = None
  guard self.driver.scroll_hook is Some(h) else { return }
  let wheel = h.wheel
  self.step.val = () => {
    if h.wheel != wheel {
      self.step.val = () => ()
      return
    }
    let now = self.driver.frame_ms()
    if start is None {
      start = Some(now)
    }
    let elapsed = (now - start.unwrap_or(now)).to_double()
    let t = if self.driver.reduced_scroll || (self.reduced)() {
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
    self.set_offset(x + dx, y + dy, smooth~)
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
  guard id != parent &&
    scene.is_valid(id) &&
    scene.ax_live_is_hidden(id, p => engine_unpack(p) == parent) &&
    scene.abs_rect(parent) is Some(r) &&
    scene.abs_rect(id) is Some(c) else {
    return
  }
  self.scroll_by(
    scroll_delta(
      (c.x - r.x).to_double(),
      c.w.to_double(),
      r.w.to_double(),
      align,
    ),
    scroll_delta(
      (c.y - r.y).to_double(),
      c.h.to_double(),
      r.h.to_double(),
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
