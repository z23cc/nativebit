///|
/// One panel in a controlled row or column. A missing size shares spare space.
#derive(Eq)
pub struct Panel {
  size : Float?
  min : Float
  max : Float
  fixed : Bool
  hidden : Bool
}

///|
pub fn Panel::new(
  size? : Float,
  min~ : Float = 0,
  max~ : Float = 1000000,
  fixed~ : Bool = false,
  hidden~ : Bool = false,
) -> Panel {
  let min = if min.is_finite() { min.max(0) } else { 0 }
  let max = (if max.is_finite() { max } else { 1000000 }).max(min)
  {
    size: size.map(v => if v.is_finite() { v.clamp(min~, max~) } else { min }),
    min,
    max,
    fixed,
    hidden,
  }
}

///|
pub fn Panel::with_hidden(self : Panel, hidden : Bool) -> Panel {
  { ..self, hidden, }
}

///|
/// Sizes exclude handles. Fixed sizes and minima win over a too-small box.
fn fit_panels(items : Array[Panel], room : Float) -> Array[Float] {
  let sizes = items.map(p => {
    if p.hidden {
      (0 : Float)
    } else {
      p.size.unwrap_or(p.min)
    }
  })
  let mut left = if room.is_finite() { room.max(0) } else { 0 }
  for v in sizes {
    left -= v
  }
  for _ in items {
    let active : Array[Int32] = []
    for i, p in items {
      if !p.hidden &&
        (if left > 0 {
          p.size is None && sizes[i] < p.max
        } else {
          !p.fixed && sizes[i] > p.min
        }) {
        active.push(i)
      }
    }
    if active.is_empty() || left.abs() < 0.001 {
      break
    }
    let share = left / Float::from_int(active.length())
    for i in active {
      let v = (sizes[i] + share).clamp(min=items[i].min, max=items[i].max)
      left -= v - sizes[i]
      sizes[i] = v
    }
  }
  sizes
}

///|
/// Each side spends its available travel nearest the handle first.
fn panel_shift(
  items : Array[Panel],
  sizes : Array[Float],
  at : Int32,
  delta : Float,
) -> (Float, Array[Panel]) {
  let next = items.copy()
  let room = (i : Int32, sign : Float) => {
    let p = items[i]
    if p.hidden || p.fixed {
      (0 : Float)
    } else if sign > 0 {
      p.max - sizes[i]
    } else {
      sizes[i] - p.min
    }
  }
  let mut a : Float = 0
  let mut b : Float = 0
  for i in 0..<items.length() {
    if i <= at {
      a += room(i, delta)
    } else {
      b += room(i, -delta)
    }
  }
  let amount = a.min(b).min(delta.abs())
  if amount > 0 {
    for dir in [-1, 1] {
      let mut left = amount
      let sign : Float = if delta * Float::from_int(dir) < 0 { 1 } else { -1 }
      let mut i = if dir < 0 { at } else { at + 1 }
      while i >= 0 && i < items.length() && left > 0 {
        let d = room(i, sign).min(left)
        if d > 0 {
          next[i] = { ..items[i], size: Some(sizes[i] + sign * d), }
        }
        left -= d
        i += dir
      }
    }
  }
  // Keep a flexible panel so future window growth still has somewhere to go.
  if items.search_by(p => !p.hidden && p.size is None) is Some(i) &&
    !next.any(p => !p.hidden && p.size is None) {
    next[i] = items[i]
  }
  (amount, next)
}

///|
fn Ui::adjust_grip(
  self : Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  label : () -> String,
  vertical : Bool,
  bounds : () -> (Float, Float, Float),
  set : (Float) -> Unit,
  enabled : () -> Bool,
  step : Float,
  page : Float,
  reverse~ : Bool = false,
  text~ : () -> String = () => {
    self.word(
      Points(bounds().1.round().to_int()),
      "\{bounds().1.round().to_int()} pt",
    )
  },
) -> Unit {
  let send = (v : Float) => if enabled() && v.is_finite() { set(v) }
  let by = (d : Float) => send(bounds().1 + d)
  let back = if vertical { @engine.vk_up } else { @engine.vk_left }
  let forward = if vertical { @engine.vk_down } else { @engine.vk_right }
  node.bind_control_flags(() => control_flags(enabled(), 0U))
  self.bind_focus_ring(node)
  self.bind_ax_slider(
    sc,
    node,
    label,
    () => {
      let (l, v, h) = bounds()
      (v - l) / (h - l).max(0.001)
    },
    text,
    n => by(Float::from_int(n) * step),
    pos => {
      let (l, _, h) = bounds()
      send(l + pos * (h - l))
    },
    step.to_double(),
    (bounds().2 - bounds().0).to_double(),
    (page / step).to_int(),
  )
  self.driver.on_keys(node, () => {
    let key = (k : UInt32) => @engine.chord_key(0U, k)
    let arrow = if reverse { -step } else { step }
    [
      (key(back), () => by(-arrow)),
      (key(forward), () => by(arrow)),
      (key(@engine.vk_home), () => send(bounds().0)),
      (key(@engine.vk_end), () => send(bounds().2)),
      (key(@engine.vk_page_up), () => by(page)),
      (key(@engine.vk_page_down), () => by(-page)),
    ]
  })
  |> ignore
}

///|
/// Keep the panel count and order stable. Feed resize reports back into panels; hiding a panel retains its wanted size.
pub fn Ui::panels(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  panels : () -> Array[Panel],
  on_resize : (Array[Panel]) -> Unit,
  build : (@signal.Scope, @signal.NodeHandle, Int32) -> Unit,
  on_commit~ : (Array[Panel]) -> Unit = _ => (),
  vertical~ : Bool = false,
  enabled~ : () -> Bool = always,
  label? : String,
  handle_pt~ : Float = 6,
  step_pt~ : Float = 8,
  page_pt~ : Float = 64,
  layout~ : (@engine.LayoutStyle) -> @engine.LayoutStyle = identity_layout,
) -> @signal.NodeHandle {
  let initial = panels().copy()
  let step_pt = if step_pt.is_finite() && step_pt > 0 { step_pt } else { 8 }
  let page_pt = if page_pt.is_finite() && page_pt > 0 { page_pt } else { 64 }
  let thick = if handle_pt.is_finite() { handle_pt.max(1) } else { 6 }
  let base = @engine.LayoutStyle::default()
  let direction = flow_axis(vertical)
  let style = layout({ ..base, direction, overflow: Clip, flex_grow: 1, })
  let root = self.add_box(sc, parent, key, layout=style)
  let rect = self.driver.watch_layout(root)
  let visible = sc.memo(() => panels().map(p => !p.hidden))
  let sizes = sc.memo(() => {
    let n = visible.get().filter(v => v).length()
    fit_panels(
      panels(),
      (if vertical { rect().h } else { rect().w }) -
      thick * Float::from_int((n - 1).max(0)),
    )
  })
  let box = { ..base, direction: Column, flex_shrink: 0, overflow: Clip, }
  let axis = (v : Float) => along_axis(box, vertical, Pt(v))
  for i in 0..<initial.length() {
    let panel = self.add_box(sc, root, 0UL)
    panel.bind_layout(() => axis(sizes.get()[i]))
    sc.effect(() => self.driver.set_hidden(panel, !visible.get()[i]) |> ignore)
    build(sc, panel, i)
    if i + 1 == initial.length() {
      break
    }
    let id = part_key_at(key, 0x47524950UL, i.to_uint64())
    let grip = self.add_box(sc, root, id)
    let show = () => visible.get()[i] && visible.get()[i + 1:].contains(true)
    grip.bind_layout(() => axis(if show() { thick } else { 0 }))
    sc.effect(() => self.driver.set_hidden(grip, !show()) |> ignore)
    grip.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), bg: self.palette.get().border, })
    })
    self.driver.bind_cursor(grip, _ => {
      Some(if vertical { ResizeRow } else { ResizeColumn })
    })
    |> ignore
    let travel = sc.memo(() => {
      let v = sizes.get()
      let mut at : Float = 0
      for j in 0..<(i + 1) {
        at += v[j]
      }
      (
        at - panel_shift(panels(), v, i, -1000000).0,
        at,
        at + panel_shift(panels(), v, i, 1000000).0,
      )
    })
    let bounds = () => travel.get()
    let can = () => enabled() && show() && bounds().2 > bounds().0
    let commit = (items : Array[Panel]) => {
      on_resize(items)
      on_commit(items)
    }
    let resize = pos => {
      commit(panel_shift(panels(), sizes.peek(), i, pos - bounds().1).1)
    }
    let name = () => {
      label.unwrap_or_else(() => self.word(Resize, "Resize")) + " \{i+1}"
    }
    self.adjust_grip(
      sc, grip, name, vertical, bounds, resize, can, step_pt, page_pt,
    )
    let mut drag : (Array[Panel], Array[Float], Float)? = None
    let mut last : @signal.DragPress? = None
    self.driver.on_drag(grip, touch_x=!vertical, touch_y=vertical, e => {
      let delta = if vertical { e.window_y } else { e.window_x }
      match e.phase {
        Down => if can() { drag = Some((panels().copy(), sizes.peek(), delta)) }
        Move | Up | Cancel =>
          if drag is Some((base, origin, x)) {
            if !enabled() || base.map(p => !p.hidden) != visible.peek() {
              drag = None
              return
            }
            let d = delta - x
            let next = panel_shift(base, origin, i, d).1
            match e.phase {
              Move => on_resize(next)
              Cancel => on_resize(base)
              _ => {
                let tap = d.abs() < 3
                if tap &&
                  last is Some(p) &&
                  e.press.number == p.number + 1U &&
                  p.time_ns > 0UL &&
                  e.press.time_ns - p.time_ns <= 500000000UL {
                  commit(base.mapi((j, p) => { ..p, size: initial[j].size, }))
                  last = None
                } else {
                  commit(next)
                  last = if tap { Some(e.press) } else { None }
                }
              }
            }
            if !(e.phase is Move) {
              drag = None
            }
          }
      }
    })
    |> ignore
  }
  root
}
