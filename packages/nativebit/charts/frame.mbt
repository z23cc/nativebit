///|
priv enum Target {
  Column
  Row
  Nearest
  Tile
  Leaf
  Node
  Region(@vector.Path)
  Sector(Double, Double, Double, Double)
}

///|
pub struct Hit {
  mark : Int32
  row : Int32
  x : Double
  y : Double
  w : Double
  h : Double
  color : @nb.Color
  priv target : Target
}

///|
priv struct Caption {
  ink : @nb.Color?
  text : String
  x : Double
  y : Double
  w : Double
}

///|
priv struct Shape {
  even : Bool
  path : @vector.Path
  ink : @nb.Color
  width : Double
  reveal : Reveal
  anchor : Double
  anchor2 : Double
}

///|
/// How one shape draws in: whole at once, revealed along x, grown from a
/// base on one axis, swept around a centre, or grown from a centre.
priv enum Reveal {
  Whole
  AlongX
  FromBaseX
  FromBaseY
  Sweep
  GrowCenter
}

///|
pub struct Frame {
  priv size : (Double, Double)
  priv mut text_color : @nb.Color
  priv mut view : View?
  hits : Array[Hit]
  priv shapes : Array[Shape]
  priv labels : Array[Caption]
  priv box : @vector.VectorRect
  priv clip : Bool
  priv mut drawing : Int32
  priv measure : (String, Float) -> Double
}

///|
fn Frame::shape(
  self : Frame,
  path : @vector.Path,
  ink : @nb.Color,
  width~ : Double = 0,
  even~ : Bool = false,
  reveal~ : Reveal = Whole,
  anchor~ : Double = 0,
  anchor2~ : Double = 0,
) -> Unit {
  self.shapes.push({ path, ink, width, even, reveal, anchor, anchor2, })
}

///|
pub fn Frame::draw(self : Frame, c : @vector.Canvas) -> Unit {
  self.draw_at(c, 1.0)
}

///|
/// Draw with every mark part-way in, at one progress `t` for the whole
/// frame: lines and areas are revealed from the start, bars grow out of
/// their base, slices sweep around the centre and radar shapes grow from
/// it. No per-mark timing exists. `t` is clamped; NaN draws the whole
/// frame, and 1 is exactly `draw`.
pub fn Frame::draw_at(self : Frame, c : @vector.Canvas, t : Double) -> Unit {
  let t = if t.is_nan() || t >= 1.0 { 1.0 } else if t <= 0.0 { 0.0 } else { t }
  if self.clip {
    c.save()
    let rect = @vector.Path::new()
    rect.rect(self.box)
    c.clip_path(rect)
  }
  let b = self.box
  for shape in self.shapes {
    if t < 1.0 {
      c.save()
      match shape.reveal {
        Whole => ()
        AlongX => {
          let clip = @vector.Path::new()
          clip.rect({ x: b.x, y: b.y, w: b.w * t, h: b.h, })
          c.clip_path(clip)
        }
        FromBaseX =>
          c.transform(
            @vector.Affine::translate(shape.anchor * (1.0 - t), 0.0).multiply(
              @vector.Affine::scale(t, 1.0),
            ),
          )
        FromBaseY =>
          c.transform(
            @vector.Affine::translate(0.0, shape.anchor * (1.0 - t)).multiply(
              @vector.Affine::scale(1.0, t),
            ),
          )
        Sweep => {
          let clip = @vector.Path::new()
          let r = b.w.max(b.h)
          clip.move_to(shape.anchor, shape.anchor2)
          clip.arc(
            shape.anchor,
            shape.anchor2,
            r,
            -@math.PI / 2.0,
            -@math.PI / 2.0 + t * 2.0 * @math.PI,
          )
          clip.close()
          c.clip_path(clip)
        }
        GrowCenter =>
          c.transform(
            @vector.Affine::translate(
              shape.anchor * (1.0 - t),
              shape.anchor2 * (1.0 - t),
            ).multiply(@vector.Affine::scale(t, t)),
          )
      }
    }
    if shape.width > 0 {
      c.stroke(
        shape.path,
        Solid(shape.ink),
        @vector.StrokeStyle::new(shape.width),
      )
    } else {
      c.fill(
        shape.path,
        Solid(shape.ink),
        rule=if shape.even { EvenOdd } else { NonZero },
      )
    }
    if t < 1.0 {
      c.restore()
    }
  }
  if self.clip {
    c.restore()
  }
}

///|
pub fn Frame::nearest(self : Frame, x : Double, y : Double) -> Selection? {
  let b = self.box
  guard x >= b.x && y >= b.y && x <= b.x + b.w && y <= b.y + b.h else {
    return None
  }
  let mut best = @double.infinity
  let mut across = @double.infinity
  let mut row = None
  for hit in self.hits {
    let dx = (hit.x - x).abs()
    let dy = (hit.y - y).abs()
    let d = match hit.target {
      Region(path) => {
        if path.contains(x, y, EvenOdd) {
          return Some(hit.selection())
        }
        continue
      }
      Leaf | Node | Tile =>
        if dx <= hit.w / 2 && dy <= hit.h / 2 {
          return Some(hit.selection())
        } else {
          continue
        }
      Sector(start, end, inner, outer) => {
        let px = x - b.x - b.w / 2
        let py = y - b.y - b.h / 2
        let dist = px * px + py * py
        let angle = @math.atan2(px, -py)
        let turn = 2.0 * @math.PI
        let offset = angle - start
        let normalized = offset - (offset / turn).floor() * turn
        if dist >= inner * inner &&
          dist <= outer * outer &&
          normalized < end - start {
          return Some(hit.selection())
        }
        continue
      }
      Row => dy * dy
      Column => dx * dx
      Nearest => dx * dx + dy * dy
    }
    // Series can share a category. Prefer the segment under the pointer.
    let gap = match hit.target {
      Column => (dy - hit.h / 2).max(0)
      Row => (dx - hit.w / 2).max(0)
      _ => 0.0
    }
    if d < best || (d == best && gap < across) {
      across = gap
      row = Some(hit.selection())
      best = d
    }
  }
  row
}

///|
fn Frame::caption(
  self : Frame,
  x : Double,
  y : Double,
  w : Double,
  text : String,
  ink? : @nb.Color,
) -> Unit {
  guard w >= 13 && text != "" && self.labels.length() < 100 else { return }
  for c in self.labels {
    if (c.y - y).abs() < 17 && x < c.x + c.w + 2 && x + w + 2 > c.x {
      return
    }
  }
  self.labels.push({ x, y, w, text, ink, })
}

///|
fn Hit::selection(self : Hit) -> Selection {
  { mark: self.mark, row: self.row, }
}

///|
fn Axis::names(
  self : Axis,
  format : ((Double) -> String)?,
) -> Array[(Double, String)] {
  let names = []
  for v in self.ticks {
    let text = match format {
      Some(f) => f(v)
      None if v >= 0 && v.to_int() < self.scale.categories.length() =>
        self.scale.categories[v.to_int()]
      _ => continue
    }
    names.push((v, text))
  }
  names
}

///|
fn fit_text(
  text : String,
  limit : Double,
  size : Float,
  measure : (String, Float) -> Double,
) -> String {
  if measure(text, size) <= limit {
    return text
  }
  // Never turn a truncated quantity into a different quantity.
  if text.iter().any(c => c >= '0' && c <= '9') || measure("…", size) > limit {
    return ""
  }
  let mut out = ""
  for c in text {
    let next = out + c.to_string()
    if measure(next + "…", size) > limit {
      break
    }
    out = next
  }
  out + "…"
}

///|
fn Frame::axis(
  self : Frame,
  a : Axis,
  names : Array[(Double, String)],
  side : Int32,
  gutter : Double,
) -> Unit {
  let b = self.box
  for pair in names {
    let (v, raw) = pair
    let text = fit_text(raw, gutter, 11, self.measure)
    if text == "" {
      continue
    }
    let width = (self.measure)(text, 11)
    if side == 0 {
      self.caption(
        b.x + (a.position(v) - width / 2).max(0).min(b.w - width),
        b.y + b.h + 2,
        width,
        text,
      )
    } else {
      self.caption(
        if side < 0 {
          b.x - 4 - width
        } else {
          b.x + b.w + 4
        },
        b.y + a.position(v) - 8,
        width,
        text,
      )
    }
  }
}

///|
fn gutter(
  names : Array[(Double, String)],
  w : Double,
  measure : (String, Float) -> Double,
) -> Double {
  let mut width = 0.0
  for item in names {
    width = width.max(measure(item.1, 11))
  }
  if names.is_empty() {
    5
  } else {
    width.min(w * 0.4) + 4
  }
}

///|
fn Frame::point_label(
  self : Frame,
  x : Double,
  y : Double,
  raw : String,
) -> Unit {
  let b = self.box
  let text = fit_text(raw, b.w, 11, self.measure)
  if text == "" || b.h < 16 {
    return
  }
  let w = (self.measure)(text, 11)
  let start = (x - w / 2).max(b.x).min(b.x + b.w - w)
  for top in [y - 19, y + 3, b.y, b.y + b.h - 16] {
    if top < b.y || top + 16 > b.y + b.h {
      continue
    }
    let old = self.labels.length()
    self.caption(start, top, w, text)
    if self.labels.length() > old {
      break
    }
  }
}

///|
/// Compute paths, text positions and hit targets together. No signals are read on hover.
pub fn Plot::frame(
  self : Plot,
  w : Double,
  h : Double,
  dark~ : Bool = false,
  scale~ : Double = 1,
  measure~ : (String, Float) -> Double = (s, _) => name_width(s),
  compact~ : Bool = false,
  domain? : (Double, Double),
) -> Frame {
  let across = self.y.kind is Band && !(self.x.kind is Band)
  let bottom = if compact {
    0.0
  } else if self.format_x is Some(_) || !self.x.categories.is_empty() {
    20.0
  } else {
    8.0
  }
  let top_pad = if compact { 0.0 } else { 8.0 }
  let height = (h - top_pad - bottom).max(0)
  let (data, groups, ext) = if finite(w) && finite(h) && w > 0 && height > 0 {
    match self.cache {
      Some(data) => data
      None => collect(self)
    }
  } else {
    (
      [],
      1,
      [
        Extent::{ lo: 0, hi: 1, },
        Extent::{ lo: 0, hi: 1, },
        Extent::{ lo: 0, hi: 1, },
      ],
    )
  }
  let ay = self.y.resolve(
    self.rows,
    height,
    extent=ext[if across { 0 } else { 1 }].pair(),
    vertical=true,
  )
  let other = self.y2.resolve(
    self.rows,
    height,
    extent=ext[2].pair(),
    vertical=true,
  )
  let (ay, other) = if self.align_ticks &&
    !across &&
    data.any(s => s.mark.secondary) &&
    data.any(s => !s.mark.secondary && !(s.mark.kind is Grid)) {
    aligned(ay, other)
  } else {
    (ay, other)
  }
  let lhs = ay.names(self.format_y)
  let rhs = other.names(self.format_y2)
  let left = if compact { 0.0 } else { gutter(lhs, w, measure) }
  let right = if compact { 0.0 } else { gutter(rhs, w, measure) }
  let b : @vector.VectorRect = {
    x: left,
    y: top_pad,
    w: (w - left - right).max(0),
    h: height,
  }
  let f : Frame = {
    size: if w > 0 && h > 0 && finite(w) && finite(h) {
      (w, h)
    } else {
      (0, 0)
    },
    text_color: if dark {
      @widgets.Palette::dark().text_primary
    } else {
      @widgets.Palette::light().text_primary
    },
    view: None,
    box: b,
    drawing: 0,
    measure,
    shapes: [],
    hits: [],
    labels: [],
    clip: domain is Some(_) ||
    self.x.domain is Some(_) ||
    self.y.domain is Some(_) ||
    self.y2.domain is Some(_),
  }
  guard finite(w) && finite(h) && b.w > 0 && b.h > 0 else { return f }

  let ax = self.x.resolve(
    self.rows,
    b.w,
    extent=ext[if across { 1 } else { 0 }].pair(),
  )
  let ax = if self.cache is Some(_) || domain is Some(_) {
    ax.window(domain, f)
  } else {
    ax
  }
  f.axis(ax, ax.names(self.format_x), 0, b.w)
  f.axis(ay, lhs, -1, left - 4)
  f.axis(other, rhs, 1, right - 4)
  let mut grids = 0
  for s in data {
    f.drawing = s.index
    let index = s.index - grids
    let m = s.mark
    let yaxis = if m.secondary { other } else { ay }
    let path = @vector.Path::new()
    match m.kind {
      Pie(_) | Arc(_, _, _) | RadialLine(_) | RadialGrid(_) => {
        f.radial(self, m, index, dark)

        continue
      }
      Regions(geo, fmt) => {
        f.regions(geo, m, self.label, fmt, dark, scale)
        continue
      }
      Treemap(parent) => {
        f.tree(self, m, parent, dark)
        continue
      }
      Sankey(flows) => {
        f.flow(self, m, flows, dark)
        continue
      }
      _ => ()
    }
    if m.kind is Grid {
      grids += 1
      let ticks = if across { ax } else { yaxis }
      for t in ticks.ticks {
        let p = ticks.position(t)
        if across {
          path.move_to(b.x + p, b.y)
          path.line_to(b.x + p, b.y + b.h)
        } else {
          path.move_to(b.x, b.y + p)
          path.line_to(b.x + b.w, b.y + p)
        }
      }
      f.shape(
        path,
        if dark {
          @nb.Color::rgb(63, 70, 83)
        } else {
          @nb.Color::rgb(224, 229, 236)
        },
        width=m.width,
      )
      continue
    }
    let ink = categorical(index, dark~)

    let top : Array[@vector.Point] = []
    let lower : Array[@vector.Point] = []
    let mut stroke = ink
    let values = if !across && f.view is Some(_) {
      s.thin(ax, scale)
    } else {
      s.values
    }
    for v in values {
      let color = match m.color {
        Some(c) => c(v.row)
        None if m.themed is Some(c) => c(v.row, dark)
        None => ink
      }
      let x = b.x + ax.position(if across { v.y } else { v.x })
      let y = b.y + yaxis.position(if across { v.x } else { v.y })
      let base = if across {
        b.x + ax.position(v.base)
      } else {
        b.y + yaxis.position(v.base)
      }
      if !finite(x) || !finite(y) || !finite(base) {
        continue
      }
      let mut hit : Hit = {
        mark: s.index,
        row: v.row,
        x,
        y,
        w: 0,
        h: 0,
        color,
        target: if across {
          Row
        } else {
          Column
        },
      }
      match m.kind {
        Line | Area => {
          if top.is_empty() {
            stroke = color
          }
          top.push({ x, y, })
          if m.kind is Area {
            lower.push({ x, y: base, })
          }
        }
        Dot => {
          let dot = @vector.Path::new()
          dot.circle(x, y, v.r)
          f.shape(dot, color, reveal=GrowCenter, anchor=x, anchor2=y)
          hit = { ..hit, target: Nearest, w: v.r * 2, h: v.r * 2, }
        }
        Rule => {
          let rule = @vector.Path::new()
          rule.move_to(x, y)
          if across {
            rule.line_to(base, y)
          } else {
            rule.line_to(x, base)
          }
          f.shape(rule, color, width=m.width)
        }
        Cell | Bar => {
          let slot = (if across { ay.width } else { ax.width }) /
            groups.to_double()
          let offset = (s.group.to_double() + 0.5 - groups.to_double() / 2) *
            slot
          let thick = if groups > 1 { slot * 0.9 } else { slot }
          hit = if m.kind is Cell {
            { ..hit, w: ax.width, h: ay.width, target: Tile, }
          } else if across {
            {
              ..hit,
              x: (x + base) / 2,
              y: y + offset,
              w: (x - base).abs(),
              h: thick,
            }
          } else {
            {
              ..hit,
              x: x + offset,
              y: (y + base) / 2,
              w: thick,
              h: (y - base).abs(),
            }
          }
          if m.kind is Bar {
            let a = if across { b.x } else { b.y }
            let z = a + (if across { b.w } else { b.h })
            let end = if across { x } else { y }
            let low = end.min(base).max(a)
            let high = end.max(base).min(z)
            if high < low || (high == low && base != end) {
              continue
            }
            let length = if m.candle && high == low { 1.0 } else { high - low }
            hit = if across {
              { ..hit, x: (low + high) / 2, w: length, }
            } else {
              { ..hit, y: (low + high) / 2, h: length, }
            }
          }
          let rect = @vector.Path::new()
          rect.round_rect(
            { x: hit.x - hit.w / 2, y: hit.y - hit.h / 2, w: hit.w, h: hit.h, },
            v.r,
            v.r,
            v.r,
            v.r,
          )
          if m.kind is Bar {
            if across {
              f.shape(rect, color, reveal=FromBaseX, anchor=base)
            } else {
              f.shape(rect, color, reveal=FromBaseY, anchor=base)
            }
          } else {
            f.shape(rect, color, reveal=GrowCenter, anchor=hit.x, anchor2=hit.y)
          }
        }
        _ => ()
      }
      if hit.x >= b.x &&
        hit.y >= b.y &&
        hit.x <= b.x + b.w &&
        hit.y <= b.y + b.h {
        f.hits.push(hit)
        if self.label is Some(label) {
          f.point_label(
            if across {
              x
            } else {
              hit.x
            },
            if across {
              hit.y
            } else {
              y
            },
            label(v.row),
          )
        }
      }
    }
    if !top.is_empty() {
      let draw = (points : Array[@vector.Point], back : Bool) => {
        let pts = if points.length().to_double() > b.w * scale * 2 {
          envelope(points, scale)
        } else {
          points
        }
        let pts = if m.curve is Linear && f.view is Some(_) {
          simplified(pts, scale)
        } else {
          pts
        }
        trace_path(path, pts, m.curve, back~)
      }
      draw(top, false)
      if m.kind is Area {
        draw(lower.rev(), true)
        path.close()
        f.shape(
          path,
          stroke.with_opacity(if dark { 0.14 } else { 0.28 }),
          reveal=AlongX,
        )
      } else if m.width <= 0 {
        continue
      } else if top.length() == 1 {
        path.circle(top[0].x, top[0].y, 2)
        f.shape(path, stroke, reveal=AlongX)
      } else {
        f.shape(path, stroke, width=m.width, reveal=AlongX)
      }
    }
  }
  f
}

///|
/// Reserve room for wide letters and full-width scripts at 11 pt.
fn name_width(text : String) -> Double {
  let mut width = 2.0
  for i in 0..<text.length() {
    let ch = text[i].to_int()
    width += if ch >= 97 && ch <= 122 && ch != 109 && ch != 119 {
      8.0
    } else {
      12.0
    }
  }
  width.max(13)
}

///|
fn contrast(color : @nb.Color) -> @nb.Color {
  let channel = (n : Int32) => {
    let v = n.to_double() / 255
    if v <= 0.04045 {
      v / 12.92
    } else {
      @math.pow((v + 0.055) / 1.055, 2.4)
    }
  }
  let luminance = 0.2126 * channel(color.r()) +
    0.7152 * channel(color.g()) +
    0.0722 * channel(color.b())
  if luminance > 0.179 {
    @nb.Color::rgb(0, 0, 0)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
}
