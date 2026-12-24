///|
priv struct Editor {
  ui : @widgets.Ui
  hover : () -> (UInt64, Action)?
  root : @signal.NodeHandle
  source : () -> Document
  head : () -> Int64
  seek : (Int64) -> Unit
  selection : () -> Array[UInt64]
  select : (Array[UInt64]) -> Unit
  submit : (Edit) -> String?
  ripple : () -> Bool
  snapping : () -> Bool
  format : (Int64) -> String
  rate : Int64
  view : @signal.Signal[Mapping]
  words : Words
  new_key : (() -> UInt64)?
  cursor : @signal.Signal[(UInt64, Action)?]
  chosen : () -> Map[UInt64, Bool]
  mut staged : (Document, Mapping, Result[Plan, Problem]?)?
  mut shown : (Document, Mapping, Result[Plan, Problem]?)?
  mut frame : Int32
  drag : @signal.Signal[Gesture?]
  message : @signal.Signal[String]
}

///|
priv enum Operation {
  Scrub
  Box(Array[UInt64])
  Grab(Array[Clip], Action)
}

///|
priv struct Gesture {
  op : Operation
  collapse_to : UInt64?
  mut group : Group?
  down : (Double, Double)
  exact : Double
  mut doc : Document
  frame : Int64
  row : Int32
  y0 : Double
  x : Double
  y : Double
  alt : Bool
  moved : Bool
}

///|
fn Document::current(self : Document, clips : Array[Clip]) -> Bool {
  clips.every(c => {
    match self.clip(c.key) {
      Some(now) =>
        now.track == c.track &&
        now.start == c.start &&
        now.length == c.length &&
        now.source_in == c.source_in &&
        now.locked == c.locked &&
        !self.lanes[self.rows[now.track]].track.locked
      None => false
    }
  })
}

///|
fn Document::hit(self : Document, m : Mapping, x : Double, y : Double) -> Clip? {
  let row = m.row(y)
  guard y >= 0 &&
    y < m.height &&
    row >= 0 &&
    row < self.lanes.length() &&
    x >= 0 &&
    x < m.width else {
    return None
  }
  let l = self.lanes[row]
  let f = m.origin + (x / m.scale).floor().min(Limit.to_double()).to_int64()
  let hi = lower(l.items.length(), i => l.items[i].start > f)
  if hi == 0 || l.max_end[hi - 1] <= f {
    return None
  }
  let i = if l.track.overlap {
    lower(hi, j => l.latest(j, hi) <= f) - 1
  } else {
    hi - 1
  }
  Some(l.items[i])
}

///|
fn Document::box(
  self : Document,
  a : Int64,
  b : Int64,
  lo : Int32,
  hi : Int32,
  base : Array[UInt64],
) -> Array[UInt64] {
  let out = base.copy()
  let skip = Map([])
  for k in base {
    skip[k] = true
  }
  for r in lo.min(hi).max(0)..<(lo.max(hi) + 1).min(self.lanes.length()) {
    let l = self.lanes[r]
    for i = l.first(a.min(b))
        i < l.items.length() && l.items[i].start <= a.max(b)
        i = l.next(i + 1, a.min(b)) {
      let c = l.items[i]
      if c.end() > a.min(b) && !skip.contains(c.key) {
        out.push(c.key)
      }
    }
  }
  out
}

///|
fn Editor::resolved(self : Editor) -> (UInt64, Action)? {
  if self.cursor.get() is Some((k, a)) && (self.chosen)().contains(k) {
    return Some((k, a))
  }
  match (self.selection)().get(0) {
    Some(k) => Some((k, Move(0)))
    None => None
  }
}

///|
fn Editor::active(self : Editor) -> Clip? {
  match self.resolved() {
    Some((k, _)) => (self.source)().clip(k)
    None => None
  }
}

///|
fn Editor::edge(self : Editor) -> Action? {
  match self.resolved() {
    Some((_, Left)) => Some(Left)
    Some((_, Right)) => Some(Right)
    _ => None
  }
}

///|
fn Editor::body(self : Editor) -> Unit {
  if self.resolved() is Some((k, _)) {
    self.cursor.set(Some((k, Move(0))))
  }
}

///|
fn Editor::accepted(self : Editor) -> Unit {
  let n = self.ui.driver.accepted_frames()
  if n != self.frame {
    self.shown = self.staged
    self.frame = n
  }
}

///|
fn Mapping::show_clip(
  self : Mapping,
  d : Document,
  c : Clip,
  action : Action,
) -> Mapping {
  let frame = match action {
    Right => c.end()
    Move(_) if c.end() > self.origin && self.x(c.start) < self.width =>
      self.origin
    _ => c.start
  }
  self.reveal(d, frame, Some(d.rows[c.track]))
}

///|
fn Editor::go(self : Editor, c : Clip, grow : Bool) -> Unit {
  let d = (self.source)()
  let keys = match self.active() {
    Some(a) if grow =>
      d.box(
        a.start,
        c.start,
        d.rows[a.track],
        d.rows[c.track],
        (self.selection)(),
      )
    _ => [c.key]
  }
  self.cursor.set(Some((c.key, Move(0))))
  (self.select)(keys)
  self.message.set("")
  self.view.set_if_changed(self.view.peek().show_clip(d, c, Move(0))) |> ignore
}

///|
fn Editor::toggle(self : Editor, k : UInt64) -> Unit {
  let keys = (self.selection)().copy()
  if keys.contains(k) {
    (self.select)(keys.filter(v => v != k))
  } else {
    keys.push(k)
    (self.select)(keys)
  }
}

///|
fn Editor::propose(self : Editor, p : Plan) -> Unit {
  if p.changes.is_empty() {
    return
  }
  self.send(p.finish())
}

///|
fn Editor::send(self : Editor, e : Edit) -> Unit {
  self.message.set(
    match (self.submit)(e) {
      None => ""
      Some(reason) => self.words.refused + " · " + reason
    },
  )
}

///|
fn Editor::reject(self : Editor, e : Problem) -> Unit {
  self.message.set(
    self.words.refused +
    " · " +
    (match e {
      Locked(_) => self.words.locked
      Overlap(_) => self.words.overlap
      Bounds(_) => self.words.bounds
      _ => self.words.changed
    }),
  )
}

///|
fn Editor::evaluate(self : Editor, g : Gesture) -> (Plan, Int64?) raise Problem {
  guard g.op is Grab(clips, action) else { raise InvalidGesture }
  let d = (self.source)()
  if !physical_equal(g.doc.lanes, d.lanes) {
    guard d.current(clips) else { raise InvalidGesture }
    if g.group is Some(group) {
      g.group = Some(d.group(clips, d.clip(group.edges[0].key).unwrap()))
    }
    g.doc = d
  }
  let m = self.view.get()
  let act = if action is Move(_) {
    Move(m.row(g.y).max(0).min(d.lanes.length() - 1) - g.row)
  } else {
    action
  }
  let delta = m.frame(g.x) - g.frame
  let ripple = (self.ripple)()
  let (delta, guide) = if delta != 0L && !g.alt && (self.snapping)() {
    match g.group {
      Some(group) =>
        group.targets.snap(m, group.edges, act, delta, (self.head)())
      None => d.snap(m, clips, act, delta, (self.head)(), ripple~)
    }
  } else {
    (delta, None)
  }
  if g.group is Some(group) && act is Move(by) {
    return (group.translate(by, delta), guide)
  }
  (d.preview(clips.map(c => c.key), act, delta, ripple), guide)
}

///|
fn Editor::begin(self : Editor, x : Double, y : Double, mods : UInt32) -> Unit {
  self.accepted()
  guard self.shown is Some((d, m, _)) && y < m.height else { return }
  let mut collapse_to = None
  let mut group = None
  let add = (mods & (@engine.mod_shift | self.ui.driver.primary_mod())) != 0U
  self.body()
  self.message.set("")
  let op = if y < 0 {
    (self.seek)(m.frame(x).min(d.length))
    Scrub
  } else if d.hit(m, x, y) is Some(c) {
    guard (self.source)().current([c]) else { return }
    self.ui.driver.claim_drag() |> ignore
    self.cursor.set(Some((c.key, Move(0))))
    if add {
      self.toggle(c.key)
      return
    }
    let keys = (self.selection)()
    let selected = if keys.contains(c.key) {
      if keys.length() > 1 {
        collapse_to = Some(c.key)
      }
      keys
    } else {
      (self.select)([c.key])
      [c.key]
    }
    let action = m.zone(c, x)
    let clips = if action is Move(_) {
      selected.filter_map(k => d.clip(k))
    } else {
      [c]
    }
    if clips.length() > 1 {
      group = Some(d.group(clips, c) catch { _ => return })
    }
    Grab(clips, action)
  } else {
    self.cursor.set(None)
    Box(if add { (self.selection)().copy() } else { [] })
  }
  self.drag.set(
    Some({
      op,
      collapse_to,
      group,
      doc: d,
      exact: m.origin.to_double() + x / m.scale,
      down: (x, y),
      frame: m.frame(x),
      row: m.row(y),
      y0: y + m.scroll,
      x,
      y,
      alt: (mods & @engine.mod_alt) != 0U,
      moved: false,
    }),
  )
}

///|
fn Editor::update(
  self : Editor,
  x : Double,
  y : Double,
  mods : UInt32,
  release : Bool,
) -> Unit {
  guard self.drag.peek() is Some(old) else { return }
  let d = (self.source)()
  let m = self.view.peek()
  if !release {
    let moved = old.moved ||
      (x - old.down.0).abs() > 4 ||
      (y - old.down.1).abs() > 4
    if moved {
      self.ui.driver.claim_drag() |> ignore
    }
    self.drag.set(
      Some({ ..old, x, y, alt: (mods & @engine.mod_alt) != 0U, moved, }),
    )
    if old.op is Scrub {
      (self.seek)(m.frame(x).min(d.length))
    }
    return
  }
  self.accepted()
  self.drag.set(None)
  match old.op {
    Scrub => (self.seek)(m.frame(x).min(d.length))
    Box(base) => {
      let end = m.origin.to_double() + old.x / m.scale
      let a = old.exact.min(end).floor().to_int64()
      let b = old.exact.max(end).ceil().to_int64() - 1L
      (self.select)(
        if old.moved {
          d.box(a, b.max(a), old.row, m.row(old.y), base)
        } else {
          base
        },
      )
    }
    Grab(cs, _) =>
      if !old.moved {
        if old.collapse_to is Some(k) && d.clip(k) is Some(_) {
          (self.select)([k])
        }
      } else if self.shown is (None | Some((_, _, None))) {
        return
      } else if self.shown is Some((live, _, Some(result))) &&
        physical_equal(live.lanes, d.lanes) &&
        d.current(cs) {
        match result {
          Ok(plan) => self.propose(plan)
          Err(e) => self.reject(e)
        }
      } else {
        self.reject(InvalidGesture)
      }
  }
}

///|
fn Editor::zoom(self : Editor, x : Double, factor : Double) -> Unit {
  self.view.set_if_changed(self.view.peek().zoom((self.source)(), x, factor))
  |> ignore
}

///|
fn Editor::pan(self : Editor, dx : Double, dy : Double) -> Bool {
  self.view.set_if_changed(self.view.peek().pan((self.source)(), dx, dy))
}

///|
const Header : Double = 116.0

///|
const Ruler : Double = 48.0

///|
fn Editor::pointer(self : Editor, sc : @signal.Scope) -> Unit {
  let driver = self.ui.driver
  driver.bind_cursor(self.root, at => {
    let x = (at.x - at.rect.x).to_double() - Header
    let y = (at.y - at.rect.y).to_double() - Ruler
    let m = self.view.peek()
    let d = (self.source)()
    let row = m.row(y)
    if at.dragging &&
      self.drag.peek() is Some({ op: Grab(cs, _), .. }) &&
      cs[0].locked {
      return Some(NotAllowed)
    }
    if x >= 0 &&
      y >= 0 &&
      y < m.height &&
      row >= 0 &&
      row < d.lanes.length() &&
      d.lanes[row].track.locked {
      return Some(NotAllowed)
    }
    if at.dragging && self.drag.peek() is Some(g) {
      return match g.op {
        Grab(_, Left | Right) => Some(ResizeLeftRight)
        Box(_) => Some(Crosshair)
        _ => Some(ClosedHand)
      }
    }
    if y < 0 && (m.x((self.head)()) - x).abs() <= 6 {
      return Some(OpenHand)
    }
    guard d.hit(m, x, y) is Some(c) else { return None }
    if c.locked {
      Some(NotAllowed)
    } else if m.zone(c, x) is Move(_) {
      Some(OpenHand)
    } else {
      Some(ResizeLeftRight)
    }
  })
  |> ignore
  let mut remainder = 0.0
  let scroll = (dx : Double, dy : Double) => {
    let m = self.view.peek()
    let distance = dx + remainder
    let frames = (distance / m.scale).round()
    remainder = distance - frames * m.scale
    self.pan(frames * m.scale, dy) || (dx != 0 && frames == 0)
  }
  driver.on_wheel(self.root, e => {
    if (e.mods & (@engine.mod_ctrl | driver.primary_mod())) != 0U {
      self.zoom(
        (e.x.to_double() - Header).max(0),
        @math.exp(-e.dy.to_double() * (if e.precise { 0.01 } else { 0.005 })),
      )
      true
    } else if (e.mods & @engine.mod_shift) != 0U {
      scroll(if e.dx != 0 { e.dx.to_double() } else { e.dy.to_double() }, 0)
    } else {
      scroll(e.dx.to_double(), e.dy.to_double())
    }
  })
  |> ignore
  driver.on_drag(self.root, touch_x=true, e => {
    let x = (e.x - e.rect.x).to_double() - Header
    let y = (e.y - e.rect.y).to_double() - Ruler
    match e.phase {
      Down =>
        if x >= 0 {
          driver.focus_id(self.root.id()) |> ignore
          self.begin(x, y, e.mods)
        }
      Move => self.update(x, y, e.mods, false)
      Up => self.update(x, y, e.mods, true)
      Cancel => self.drag.set(None)
    }
  })
  |> ignore
  let speed = (x : Double, w : Double) => {
    if x < 24 {
      -12.0
    } else if x > w - 24 {
      12.0
    } else {
      0.0
    }
  }
  let timer = driver.timer(sc, () => {
    guard self.drag.peek() is Some(g) else { return }
    let m = self.view.peek()
    let dx = speed(g.x, m.width)
    if self.pan(
        if dx == 0 {
          0.0
        } else if dx < 0 {
          -m.scale.max(12)
        } else {
          m.scale.max(12)
        },
        if g.op is Scrub {
          0.0
        } else {
          speed(g.y, m.height)
        },
      ) &&
      g.op is Scrub {
      (self.seek)(self.view.peek().frame(g.x).min((self.source)().length))
    }
  })
  sc.effect(() => {
    let m = self.view.get()
    let d = (self.source)()
    if self.drag.get() is Some(g) {
      if g.op is Grab(clips, _) &&
        !physical_equal(g.doc.lanes, d.lanes) &&
        !d.current(clips) {
        self.drag.set(None)
        self.reject(InvalidGesture)
      } else if g.moved &&
        (
          speed(g.x, m.width) != 0 ||
          (!(g.op is Scrub) && speed(g.y, m.height) != 0)
        ) {
        if !timer.is_pending() {
          timer.start(17)
        }
      } else {
        timer.stop()
      }
    } else {
      timer.stop()
    }
  })
}

///|
fn Mapping::zone(self : Mapping, c : Clip, x : Double) -> Action {
  let handle = (self.x(c.end()) - self.x(c.start)).min(28) / 4
  if x - self.x(c.start) < handle {
    Left
  } else if self.x(c.end()) - x < handle {
    Right
  } else {
    Move(0)
  }
}
