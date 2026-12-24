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
  focus : @signal.Signal[UInt64?]
  edge : @signal.Signal[Action?]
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
  guard row >= 0 && row < self.lanes.length() && x >= 0 else { return None }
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
fn Editor::active(self : Editor) -> Clip? {
  let d = (self.source)()
  match self.focus.get() {
    Some(k) if d.clip(k) is Some(c) => Some(c)
    _ =>
      match (self.selection)().get(0) {
        Some(k) => d.clip(k)
        None => None
      }
  }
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
  self.focus.set(Some(c.key))
  self.edge.set(None)
  self.message.set("")
  (self.select)(keys)
  self.view.set_if_changed(
    self.view.peek().reveal(d, c.start, Some(d.rows[c.track])),
  )
  |> ignore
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
  self.message.set(
    match (self.submit)(p.finish()) {
      None => ""
      Some(reason) => "Edit refused · " + reason
    },
  )
}

///|
fn Editor::reject(self : Editor, e : Problem) -> Unit {
  self.message.set(
    match e {
      Locked(_) => "Edit refused · locked"
      Overlap(_) => "Edit refused · overlap"
      Bounds(_) => "Edit refused · outside bounds"
      _ => "Edit refused · data changed"
    },
  )
}

///|
fn Editor::evaluate(self : Editor, g : Gesture) -> (Plan, Int64?) raise Problem {
  guard g.op is Grab(clips, action) else { raise InvalidGesture }
  let d = (self.source)()
  guard d.current(clips) else { raise InvalidGesture }
  let m = self.view.get()
  let act = if action is Move(_) { Move(m.row(g.y) - g.row) } else { action }
  let delta = m.frame(g.x) - g.frame
  let ripple = (self.ripple)()
  let (delta, guide) = if delta != 0L && !g.alt && (self.snapping)() {
    d.snap(m, clips, act, delta, (self.head)(), ripple~)
  } else {
    (delta, None)
  }
  (d.preview(clips.map(c => c.key), act, delta, ripple), guide)
}

///|
fn Editor::begin(self : Editor, x : Double, y : Double, mods : UInt32) -> Unit {
  let d = (self.source)()
  let m = self.view.peek()
  let add = (mods & (@engine.mod_shift | self.ui.driver.primary_mod())) != 0U
  self.edge.set(None)
  self.message.set("")
  let op = if y < 0 {
    (self.seek)(m.frame(x).min(d.length))
    Scrub
  } else if d.hit(m, x, y) is Some(c) {
    self.focus.set(Some(c.key))
    if add {
      self.toggle(c.key)
      return
    }
    let keys = (self.selection)()
    let selected = if keys.contains(c.key) {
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
    Grab(clips, action)
  } else {
    self.focus.set(None)
    Box(if add { (self.selection)().copy() } else { [] })
  }
  self.drag.set(
    Some({
      op,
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
  let g = {
    ..old,
    x,
    y,
    alt: (mods & @engine.mod_alt) != 0U,
    moved: old.moved || x != old.x || y != old.y,
  }
  self.drag.set(if release { None } else { Some(g) })
  match g.op {
    Scrub => (self.seek)(m.frame(x).min(d.length))
    Box(base) =>
      if release {
        (self.select)(
          if g.moved {
            d.box(g.frame, m.frame(x), g.row, m.row(y), base)
          } else {
            base
          },
        )
      }
    Grab(_, _) =>
      if release && g.moved {
        self.propose(self.evaluate(g).0) catch {
          e => self.reject(e)
        }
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
  driver.on_drag(self.root, e => {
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
    timer.stop()
    if self.drag.get() is Some(g) {
      if g.op is Grab(clips, _) && !d.current(clips) {
        self.drag.set(None)
        self.reject(InvalidGesture)
      } else if g.moved &&
        (
          speed(g.x, m.width) != 0 ||
          (!(g.op is Scrub) && speed(g.y, m.height) != 0)
        ) {
        timer.start(17)
      }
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
