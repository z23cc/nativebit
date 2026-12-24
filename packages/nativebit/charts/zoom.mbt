///|
priv struct View {
  left : Double
  right : Double
  lo : Double
  hi : Double
  reverse : Bool
}

///|
fn View::limit(self : View, a : Double, b : Double) -> (Double, Double)? {
  let span = self.right - self.left
  guard finite(a) && finite(b) && a < b && finite(span) && b - a < span else {
    return None
  }
  let w = (b - a).max(span / 1.0e6)
  let x = a.clamp(min=self.left, max=self.right - w)
  if x + w > x {
    Some((x, x + w))
  } else {
    None
  }
}

///|
/// Cache data and extents once for repeated frame requests while navigating.
pub fn Plot::indexed(self : Plot) -> Plot {
  { ..self, cache: Some(collect(self)), }
}

///|
fn Axis::window(self : Axis, domain : (Double, Double)?, f : Frame) -> Axis {
  let band = self.scale.kind is Band
  let pad = if band { 0.5 } else { 0.0 }
  let left = self.lo - pad
  let right = self.hi + pad
  let v = View::{ left, right, lo: left, hi: right, reverse: self.flip, }
  guard right > left && finite(right - left) else { return self }
  f.view = Some(v)
  guard domain is Some((a, b)) && v.limit(a, b) is Some((lo, hi)) else {
    return self
  }
  f.view = Some({ ..v, lo, hi, })
  let axis = linear(domain=(lo, hi), reverse=self.flip).resolve(0, self.span)
  if self.scale.kind is Linear {
    return axis
  }
  let step = self.span / (hi - lo)
  let ticks = []
  let stride = (32.0 / step).ceil().max(1)
  for x = lo.ceil(); x <= hi; x = x + stride {
    ticks.push(x)
  }
  {
    ..axis,
    ticks,
    scale: { ..axis.scale, categories: self.scale.categories, },
    width: if band {
      (step * (1 - self.scale.inner)).min(self.scale.cap)
    } else {
      0
    },
  }
}

///|
/// Keep the segment crossing each boundary and the extremes in each device column.
fn Series::thin(self : Series, ax : Axis, scale : Double) -> Array[Sample] {
  let a = self.values
  let pixels = ax.span * scale
  guard self.ordered &&
    self.mark.kind is (Line | Area) &&
    ax.hi > ax.lo &&
    pixels > 0 else {
    return a
  }
  let out = []
  let step = pixels / (ax.hi - ax.lo)
  let mut i = 0
  let mut end = a.length()
  while i < end {
    let mid = (i + end) / 2
    if a[mid].x < ax.lo {
      i = mid + 1
    } else {
      end = mid
    }
  }
  if i > 0 {
    out.push(a[i - 1])
  }
  while i < a.length() && a[i].x <= ax.hi {
    let edge = ax.lo + (((a[i].x - ax.lo) * step).floor() + 1) / step
    let mut j = i + 1
    let mut low = i
    let mut high = i
    while j < a.length() && a[j].x <= ax.hi && a[j].x < edge {
      if a[j].y < a[low].y {
        low = j
      }
      if a[j].y > a[high].y {
        high = j
      }
      j += 1
    }
    out.push(a[i])
    for k in [low.min(high), low.max(high)] {
      if k > i && k < j - 1 {
        out.push(a[k])
      }
    }
    if j > i + 1 {
      out.push(a[j - 1])
    }
    i = j
  }
  if i < a.length() {
    out.push(a[i])
  }
  out
}

///|
fn zoom_controls(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  node : @signal.NodeHandle,
  model : @signal.Signal[(Plot, Frame)?],
  enabled : () -> Bool,
  change : ((Double, Double)?) -> Unit,
) -> Array[(UInt32, () -> Unit)] {
  let d = ui.driver
  let adjust = (factor : Double, pan : Double, anchor : Float?) => {
    guard enabled() &&
      factor > 0 &&
      finite(factor) &&
      model.peek() is Some((_, f)) &&
      f.view is Some(v) else {
      return false
    }
    let w = v.hi - v.lo
    let dir = if v.reverse { -1.0 } else { 1.0 }
    let center = match anchor {
      None => 0.5
      Some(x) => 0.5 + dir * (unit((x.to_double() - f.box.x) / f.box.w) - 0.5)
    }
    let lo = v.lo + (center * (1 - 1 / factor) + dir * pan) * w
    let next = v.limit(lo, lo + w / factor)
    if next.unwrap_or((v.left, v.right)) == (v.lo, v.hi) {
      return false
    }
    change(next)
    true
  }
  d.on_wheel(node, e => {
    if e.dx.abs() > e.dy.abs() {
      adjust(1, e.dx.to_double() / 400, None)
    } else {
      adjust(
        @math.exp((-e.dy.to_double() / 200).clamp(min=-1, max=1)),
        0,
        Some(e.x),
      )
    }
  })
  |> ignore
  d.on_pinch(node, e => {
    guard enabled() else { return false }
    match e.phase {
      Changed => adjust(e.factor, 0, Some(e.x)) |> ignore
      Smart => change(None)
      _ => ()
    }
    true
  })
  |> ignore
  let empty = place(0, 0, 0, 0)
  let selection = sc.signal(empty)
  let overlay = ui.surface(sc, node)
  overlay.bind_layout(() => selection.get())
  overlay.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: ui.palette.get().accent.with_opacity(0.22),
    })
  })
  d.set_ax_hidden(overlay, true) |> ignore
  let mut start : (View, Bool)? = None
  d.on_drag(node, touch_x=true, e => {
    if e.phase is (Up | Cancel) {
      selection.set(empty)
    }
    guard enabled() &&
      model.peek() is Some((_, f)) &&
      f.view is Some(view) &&
      !(e.phase is Cancel) else {
      start = None
      return
    }
    if e.phase is Down {
      start = Some(
        (
          view,
          view.hi - view.lo == view.right - view.left ||
          (e.mods & @engine.mod_shift) != 0U,
        ),
      )
      return
    }
    guard start is Some((v, brush)) else { return }
    let b = f.box
    let x = unit((e.start_x.to_double() - b.x) / b.w)
    let y = unit((e.x.to_double() - b.x) / b.w)
    let dir = if v.reverse { -1.0 } else { 1.0 }
    let width = v.hi - v.lo
    if e.phase is Up {
      start = None
    }
    if (e.start_x - e.x).abs() < 4 && brush {
      selection.set(empty)
      return
    }
    if e.phase is Move {
      d.claim_drag() |> ignore
    }
    if brush {
      if e.phase is Up {
        let a = v.lo + (if v.reverse { 1 - x.max(y) } else { x.min(y) }) * width
        if x != y {
          change(v.limit(a, a + (x - y).abs() * width))
        }
      } else {
        selection.set(
          place(b.x + x.min(y) * b.w, b.y, (x - y).abs() * b.w, b.h),
        )
      }
    } else {
      let a = v.lo + dir * (x - y) * width
      change(v.limit(a, a + width))
    }
  })
  |> ignore
  let keys : Array[(UInt32, () -> Unit)] = [
    (@engine.chord_char(0U, '0'), () => change(None)),
    (
      @engine.chord_key(@engine.mod_shift, @engine.vk_left),
      () => adjust(1, -0.2, None) |> ignore,
    ),
    (
      @engine.chord_key(@engine.mod_shift, @engine.vk_right),
      () => adjust(1, 0.2, None) |> ignore,
    ),
  ]
  for mods in [0U, @engine.mod_shift] {
    for c in ['+', '=', '-'] {
      keys.push(
        (
          @engine.chord_char(mods, c),
          () => adjust(if c == '-' { 0.5 } else { 2 }, 0, None) |> ignore,
        ),
      )
    }
  }
  keys
}
