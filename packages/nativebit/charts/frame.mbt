///|
priv enum Target {
  Column
  Row
  Nearest
  Tile
  Leaf
  Node
  Sector(Double, Double, Double, Double)
}

///|
pub struct Hit {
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
  path : @vector.Path
  ink : @nb.Color
  width : Double
}

///|
pub struct Frame {
  hits : Array[Hit]
  priv shapes : Array[Shape]
  priv labels : Array[Caption]
  priv box : @vector.VectorRect
  priv clip : Bool
}

///|
fn Frame::shape(
  self : Frame,
  path : @vector.Path,
  ink : @nb.Color,
  width~ : Double = 0,
) -> Unit {
  self.shapes.push({ path, ink, width, })
}

///|
pub fn Frame::draw(self : Frame, c : @vector.Canvas) -> Unit {
  if self.clip {
    c.save()
    let rect = @vector.Path::new()
    rect.rect(self.box)
    c.clip_path(rect)
  }
  for shape in self.shapes {
    if shape.width > 0 {
      c.stroke(
        shape.path,
        Solid(shape.ink),
        @vector.StrokeStyle::new(shape.width),
      )
    } else {
      c.fill(shape.path, Solid(shape.ink))
    }
  }
  if self.clip {
    c.restore()
  }
}

///|
pub fn Frame::nearest(self : Frame, x : Double, y : Double) -> Int32? {
  let b = self.box
  guard x >= b.x && y >= b.y && x <= b.x + b.w && y <= b.y + b.h else {
    return None
  }
  let mut best = @double.infinity
  let mut row = None
  for hit in self.hits {
    let dx = (hit.x - x).abs()
    let dy = (hit.y - y).abs()
    let d = match hit.target {
      Leaf | Node =>
        if dx <= hit.w / 2 && dy <= hit.h / 2 {
          return Some(hit.row)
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
          return Some(hit.row)
        }
        continue
      }
      Row => dy * dy
      Column => dx * dx
      Nearest | Tile => dx * dx + dy * dy
    }
    if d < best {
      row = Some(hit.row)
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
fn Frame::axis(
  self : Frame,
  a : Axis,
  format : ((Double) -> String)?,
  side : Int32,
) -> Unit {
  let b = self.box
  for v in a.ticks {
    let text = match format {
      Some(f) => f(v)
      None if v >= 0 && v.to_int() < a.scale.categories.length() =>
        a.scale.categories[v.to_int()]
      _ => continue
    }
    if side == 0 {
      let w = (text.length().to_double() * 7 + 5).min(70).min(b.w)
      self.caption(
        b.x + (a.position(v) - w / 2).max(0).min(b.w - w),
        b.y + b.h + 2,
        w,
        text,
      )
    } else {
      self.caption(
        if side < 0 {
          0.0
        } else {
          b.x + b.w + 4
        },
        b.y + a.position(v) - 8,
        40,
        text,
      )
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
) -> Frame {
  let across = self.y.kind is Band && !(self.x.kind is Band)
  let left = if self.format_y is Some(_) || !self.y.categories.is_empty() {
    44.0
  } else {
    5.0
  }
  let right = if self.format_y2 is Some(_) { 44.0 } else { 5.0 }
  let bottom = if self.format_x is Some(_) || !self.x.categories.is_empty() {
    20.0
  } else {
    8.0
  }
  let b : @vector.VectorRect = {
    x: left,
    y: 8,
    w: (w - left - right).max(0),
    h: (h - bottom - 8).max(0),
  }
  let f : Frame = {
    box: b,
    shapes: [],
    hits: [],
    labels: [],
    clip: self.x.domain is Some(_) ||
    self.y.domain is Some(_) ||
    self.y2.domain is Some(_),
  }
  guard finite(w) && finite(h) && b.w > 0 && b.h > 0 else { return f }
  let (data, groups, ext) = collect(self)
  let ax = self.x.resolve(
    self.rows,
    b.w,
    extent=ext[if across { 1 } else { 0 }].pair(),
  )
  let ay = self.y.resolve(
    self.rows,
    b.h,
    extent=ext[if across { 0 } else { 1 }].pair(),
    vertical=true,
  )
  let other = self.y2.resolve(
    self.rows,
    b.h,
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
  f.axis(ax, self.format_x, 0)
  f.axis(ay, self.format_y, -1)
  f.axis(other, self.format_y2, 1)
  let mut index = 0
  for s in data {
    let m = s.mark
    let yaxis = if m.secondary { other } else { ay }
    let path = @vector.Path::new()
    match m.kind {
      Pie(_) | Arc(_, _, _) | RadialLine(_) | RadialGrid(_) => {
        f.radial(self, m, index, dark)
        index += 1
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
    index += 1
    let top : Array[@vector.Point] = []
    let lower : Array[@vector.Point] = []
    let mut stroke = ink
    for v in s.values {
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
          f.shape(dot, color)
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
          let rect = @vector.Path::new()
          rect.round_rect(
            { x: hit.x - hit.w / 2, y: hit.y - hit.h / 2, w: hit.w, h: hit.h, },
            v.r,
            v.r,
            v.r,
            v.r,
          )
          f.shape(rect, color)
        }
        _ => ()
      }
      if hit.x >= b.x &&
        hit.y >= b.y &&
        hit.x <= b.x + b.w &&
        hit.y <= b.y + b.h {
        f.hits.push(hit)
        if self.label is Some(label) &&
          x >= b.x + 20 &&
          x <= b.x + b.w - 20 &&
          y > b.y + 20 {
          f.caption(x - 20, y - 20, 40, label(v.row))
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
        trace_path(path, pts, m.curve, back~)
      }
      draw(top, false)
      if m.kind is Area {
        draw(lower.rev(), true)
        path.close()
        f.shape(path, stroke.with_opacity(0.28))
      } else if top.length() == 1 {
        path.circle(top[0].x, top[0].y, 2)
        f.shape(path, stroke)
      } else {
        f.shape(path, stroke, width=m.width)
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
