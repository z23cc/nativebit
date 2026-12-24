///|
/// A box in page points. Rotate clockwise in radians around its top left.
/// Mixed text uses the first strong direction. Optional stops are distances
/// from the leading edge, including zero and the width, one per grapheme
/// boundary. Invalid stops give equal advances.
struct PositionedBox {
  text : String
  rect : @nb.Rect
  before : String
  angle : Float
  stops : Array[Float]?
}

///|
pub fn PositionedBox::new(
  text : String,
  rect : @nb.Rect,
  before~ : String = " ",
  angle~ : Float = 0,
  stops? : Array[Float],
) -> PositionedBox {
  { text, rect, before, angle, stops, }
}

///|
priv struct PageSpan {
  r : @nb.Rect
  at : Int32
  rtl : Bool
  c : Float
  s : Float
  offsets : Array[Int32]
  stops : Array[Float]
}

///|
priv struct PageLine {
  key : UInt64
  joint : String
  text : String
  spans : Array[PageSpan]
  bounds : @nb.Rect
}

///|
struct PositionedPage {
  lines : Array[PageLine]
  index : Map[UInt64, Int32]
  tree : Array[@nb.Rect]
}

///|
fn page_union(a : @nb.Rect, b : @nb.Rect) -> @nb.Rect {
  let x = a.x.min(b.x)
  let y = a.y.min(b.y)
  @nb.Rect::new(
    x,
    y,
    (a.x + a.w).max(b.x + b.w) - x,
    (a.y + a.h).max(b.y + b.h) - y,
  )
}

///|
fn PageSpan::bounds(self : PageSpan, a : Float, b : Float) -> @nb.Rect {
  let (c, s, r) = (self.c, self.s, self.r)
  let (x, y) = (r.x + c * a, r.y + s * a)
  let (w, h) = (c * (b - a), s * (b - a))
  let (u, v) = (-s * r.h, c * r.h)
  @nb.Rect::new(
    x + w.min(0) + u.min(0),
    y + h.min(0) + v.min(0),
    w.abs() + u.abs(),
    h.abs() + v.abs(),
  )
}

///|
fn PageSpan::unturn(self : PageSpan, x : Float, y : Float) -> (Float, Float) {
  let (x, y) = (x - self.r.x, y - self.r.y)
  let v = self.c * x + self.s * y
  (if self.rtl { self.r.w - v } else { v }, self.c * y - self.s * x)
}

///|
fn page_stops(b : PositionedBox, n : Int32) -> Array[Float] {
  if b.stops is Some(xs) &&
    xs.length() == n + 1 &&
    xs[0] == 0 &&
    xs[n] == b.rect.w {
    let mut good = true
    for i in 0..<n {
      if !(xs[i] <= xs[i + 1]) {
        good = false
      }
    }
    if good {
      return xs.copy()
    }
  }
  Array::makei(n + 1, i => b.rect.w * Float::from_int(i) / Float::from_int(n))
}

///|
/// Input order is reading order. An LF in the separator starts a new line.
/// Line keys are one plus the original index of the first valid box.
pub fn PositionedPage::new(boxes : Array[PositionedBox]) -> PositionedPage {
  let lines : Array[PageLine] = []
  let index = Map([])
  let mut spans : Array[PageSpan] = []
  let mut text = StringBuilder()
  let mut size = 0
  let mut joint = ""
  let mut key = 0UL
  let mut bounds = @nb.Rect::zero()
  let finish = () => {
    if !spans.is_empty() {
      index[key] = lines.length()
      lines.push({ key, joint, spans, bounds, text: text.to_string(), })
      spans = []
      text = StringBuilder()
      size = 0
    }
  }
  for i, b in boxes {
    let r = b.rect
    guard !b.text.is_empty() &&
      r.x >= 0 &&
      r.y >= 0 &&
      r.w > 0 &&
      r.h > 0 &&
      (r.x + r.y + r.w + r.h + b.angle.abs()).is_finite() else {
      continue
    }
    if b.before.contains("\n") {
      finish()
    }
    if spans.is_empty() {
      joint = if lines.is_empty() { "" } else { b.before }
      key = i.to_uint64() + 1UL
    } else {
      text.write_string(b.before)
      size += b.before.length()
    }
    let offsets = [size]
    let mut p = 0
    while p < b.text.length() {
      p = @graphemes.next_boundary(b.text, p)
      offsets.push(size + p)
    }
    let span : PageSpan = {
      r,
      offsets,
      at: size,
      stops: page_stops(b, offsets.length() - 1),
      rtl: b.text.iter().filter_map(c => @engine.strong_rtl(c.to_int())).next() ==
      Some(true),
      c: Float::from_double(@math.cos(b.angle.to_double())),
      s: Float::from_double(@math.sin(b.angle.to_double())),
    }
    text.write_string(b.text)
    size += b.text.length()
    let rect = span.bounds(0, r.w)
    bounds = if spans.is_empty() { rect } else { page_union(bounds, rect) }
    spans.push(span)
  }
  finish()
  // Extend short lines to their column edges for hit testing only. A
  // drag in the gutter below a short last line stays in that column.
  let targets = lines.map(l => l.bounds)
  let mut a = 0
  while a < targets.length() {
    let mut area = targets[a]
    let mut b = a + 1
    while b < targets.length() {
      let r = targets[b]
      if r.y < targets[b - 1].y || r.x >= area.x + area.w || r.x + r.w <= area.x {
        break
      }
      area = page_union(area, r)
      b += 1
    }
    for i in a..<b {
      targets[i] = { ..targets[i], x: area.x, w: area.w, }
    }
    a = b
  }
  // A segment tree over reading order also works for disjoint columns.
  let tree = Array::make(lines.length() * 4, @nb.Rect::zero())
  fn build(i : Int32, a : Int32, b : Int32) -> @nb.Rect {
    let mid = (a + b) / 2
    let r = if b == a + 1 {
      targets[a]
    } else {
      page_union(build(i * 2, a, mid), build(i * 2 + 1, mid, b))
    }
    tree[i] = r
    r
  }
  if !lines.is_empty() {
    build(1, 0, lines.length()) |> ignore
  }
  { lines, index, tree, }
}

///|
fn page_distance(x : Float, y : Float, w : Float, h : Float) -> Float {
  let dx = (-x).max(x - w).max(0)
  let dy = (-y).max(y - h).max(0)
  dx * dx + dy * dy
}

///|
fn PositionedPage::hit(
  self : PositionedPage,
  x : Float,
  y : Float,
  glyph : Bool,
) -> (Int32, Int32)? {
  let n = self.lines.length()
  guard n > 0 && x.is_finite() && y.is_finite() else { return None }
  let mut best = -1
  let mut distance : Float = 0
  let gap = i => {
    let r = self.tree[i]
    page_distance(x - r.x, y - r.y, r.w, r.h)
  }
  fn visit(i : Int32, a : Int32, b : Int32) -> Unit {
    let d = gap(i)
    if best >= 0 && (d > distance || (d == distance && a >= best)) {
      return
    }
    if b == a + 1 {
      distance = d
      best = a
      return
    }
    let m = (a + b) / 2
    let left = i * 2
    if gap(left) <= gap(left + 1) {
      visit(left, a, m)
      visit(left + 1, m, b)
    } else {
      visit(left + 1, m, b)
      visit(left, a, m)
    }
  }
  visit(1, 0, n)
  let mut offset = 0
  for i, span in self.lines[best].spans {
    let (u, v) = span.unturn(x, y)
    let d = page_distance(u, v, span.r.w, span.r.h)
    if i > 0 && d >= distance {
      continue
    }
    distance = d
    let xs = span.stops
    let k = last_before(xs.length() - 1, k => xs[k] <= u).max(0)
    let next = !glyph && u > (xs[k] + xs[k + 1]) / 2
    offset = span.offsets[if next { k + 1 } else { k }]
  }
  Some((best, offset))
}

///|
fn PositionedPage::items(self : PositionedPage) -> @signal.TextItems {
  {
    count: () => self.lines.length(),
    index: k => self.index.get(k),
    key: i => self.lines[i].key,
    text: i => self.lines[i].text,
    copied: None,
    shown: () => [],
    joint: i => self.lines[i].joint,
    reveal: _ => (),
  }
}

///|
fn PageLine::mark(
  self : PageLine,
  pixels : @engine.PixelBuffer,
  scale : Float,
  start : Int32,
  end : Int32,
  color : @nb.Color,
) -> Unit {
  let first = last_before(self.spans.length(), i => self.spans[i].at <= start).max(
    0,
  )
  for k in first..<self.spans.length() {
    let span = self.spans[k]
    if end <= span.at {
      break
    }
    let offsets = span.offsets
    let last = offsets.length() - 1
    if start >= offsets[last] {
      continue
    }
    let lo = span.stops[last_before(last, i => offsets[i] <= start).max(0)]
    let hi = span.stops[last_before(last, i => offsets[i] < end) + 1]
    let r = if span.rtl {
      span.bounds(span.r.w - hi, span.r.w - lo)
    } else {
      span.bounds(lo, hi)
    }
    let ceil = (a : Float, n : Int32) => {
      (a * scale + 1).clamp(min=0, max=Float::from_int(n)).to_int()
    }
    for
      j in (ceil(r.y, pixels.height_px) - 1).max(0)..<ceil(
        r.y + r.h,
        pixels.height_px,
      ) {
      for
        i in (ceil(r.x, pixels.width_px) - 1).max(0)..<ceil(
          r.x + r.w,
          pixels.width_px,
        ) {
        let (u, v) = span.unturn(
          (Float::from_int(i) + 0.5) / scale,
          (Float::from_int(j) + 0.5) / scale,
        )
        if u >= lo && u < hi && v >= 0 && v < span.r.h {
          pixels.set(i, j, color)
        }
      }
    }
  }
}

///|
pub struct PositionedText {
  node : @signal.NodeHandle
  region : @signal.TextRegion
  finder : TextFinder
}

///|
/// Overlay a scan. Apply the page's zoom and rotation to the common parent.
/// Only highlights are painted. Line keys and all offsets follow reading
/// order. on_reveal receives the matching line's bounds in page points.
pub fn Ui::positioned_text(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  key : UInt64,
  page : PositionedPage,
  on_reveal? : (@nb.Rect) -> Unit,
) -> PositionedText {
  let layout = @engine.LayoutStyle::default().with_absolute(
    top=Pt(0),
    left=Pt(0),
    right=Pt(0),
    bottom=Pt(0),
  )
  let node = self.add_box(sc, parent, key, layout~)
  let d = self.driver
  let items = page.items()
  let region = d.text_region(node, items=() => items, color=() => {
    self.palette.get().selection()
  })
  region.bind_hits((x, y, glyph) => page.hit(x, y, glyph))
  let finder = TextFinder::new(self, sc, () => items, None)
  if on_reveal is Some(show) {
    sc.effect(() => {
      if finder.active.get() is Some(hit) {
        show(page.lines[page.index[hit.key]].bounds)
      }
    })
  }
  d.bind_canvas(node, size => {
    let palette = self.palette.get()
    let pixels = size.buffer()
    let scale = size.scale()
    if region.selection() is Some((a, b)) && a != b {
      let (a, b) = if (a.key, a.offset) < (b.key, b.offset) {
        (a, b)
      } else {
        (b, a)
      }
      for i in page.index[a.key]..<=page.index[b.key] {
        let line = page.lines[i]
        let start = if a.key == line.key { a.offset } else { 0 }
        let end = if b.key == line.key { b.offset } else { line.text.length() }
        if start < end {
          line.mark(
            pixels,
            scale,
            start,
            end,
            palette.accent.with_opacity(0.32),
          )
        }
      }
    }
    let active = finder.active.get()
    for h in finder.hits.get() {
      let ink = palette.warning.with_opacity(
        if active == Some(h) {
          0.42
        } else {
          0.21
        },
      )
      page.lines[page.index[h.key]].mark(pixels, scale, h.start, h.end, ink)
    }
    pixels
  })
  d.set_ax_role(node, Some(Group)) |> ignore
  let n = page.lines.length()
  let batch = (n + 63) / 64
  for i = 0; i < n; i = i + batch {
    let mut r = page.lines[i].bounds
    let text = StringBuilder()
    for j in i..<(i + batch).min(n) {
      let l = page.lines[j]
      text.write_string(l.joint)
      text.write_string(l.text)
      r = page_union(r, l.bounds)
    }
    let layout = @engine.LayoutStyle::default()
      .with_w(Pt(r.w))
      .with_h(Pt(r.h))
      .with_absolute(top=Pt(r.y), left=Pt(r.x))
    let child = self.add_box(sc, node, 0UL, layout~)
    d.set_ax_role(child, Some(StaticText)) |> ignore
    d.set_ax_label(child, text.to_string()) |> ignore
  }
  { node, region, finder, }
}
