///|
pub fn pie_chart(rows : Int32, value : Value, hole~ : Double = 0) -> Plot {
  plot(rows, [mark(Pie(hole), value)])
}

///|
pub fn radar_chart(rows : Int32, value : Value, maximum~ : Double = 1) -> Plot {
  plot(rows, [mark(RadialGrid(4), _ => None), mark(RadialLine(maximum), value)])
}

///|
fn Mark::ink(self : Mark, row : Int32, dark : Bool) -> @nb.Color {
  match self.color {
    Some(c) => c(row)
    None => categorical(row, dark~)
  }
}

///|
fn positive(value : Double?) -> Double {
  if value is Some(x) && finite(x) && x > 0 {
    x
  } else {
    0
  }
}

///|
/// Angles run clockwise from noon. An inner radius is a fraction of the outer.
fn Frame::radial(
  self : Frame,
  p : Plot,
  m : Mark,
  index : Int32,
  dark : Bool,
) -> Unit {
  let b = self.box
  let cx = b.x + b.w / 2
  let cy = b.y + b.h / 2
  let r = if p.label is Some(_) && m.kind is (RadialLine(_) | RadialGrid(_)) {
    (b.w / 2 - 19).min(b.h / 2 - 12).max(0)
  } else {
    b.w.min(b.h) / 2
  }
  let turn = 2.0 * @math.PI
  let gap = turn / p.rows.max(1).to_double()
  let point_at = (angle : Double, size : Double) => @vector.Point::{
    x: cx + size * @math.sin(angle),
    y: cy - size * @math.cos(angle),
  }
  let slice = (i : Int32, start : Double, end : Double, ratio : Double) => {
    let inner = r * unit(ratio)
    guard inner < r && finite(start) && finite(end) && end > start else {
      return
    }
    let path = @vector.Path::new()
    let a = start - @math.PI / 2
    let z = end - @math.PI / 2
    path.arc(cx, cy, r, a, z)
    if inner > 0 {
      path.arc(cx, cy, inner, z, a)
    } else {
      path.line_to(cx, cy)
    }
    path.close()
    let color = m.ink(i, dark)
    self.shape(path, color, reveal=Sweep, anchor=cx, anchor2=cy)
    let mid = point_at((start + end) / 2, (inner + r) / 2)
    if p.label is Some(label) {
      let text = label(i)
      let width = (self.measure)(text, 11)
      if width <= b.w &&
        mid.x - width / 2 >= b.x &&
        mid.x + width / 2 <= b.x + b.w &&
        mid.y - 8 >= b.y &&
        mid.y + 8 <= b.y + b.h {
        self.caption(
          mid.x - width / 2,
          mid.y - 8,
          width,
          text,
          ink=contrast(color),
        )
      } else {
        self.point_label(mid.x, mid.y, text)
      }
    }
    self.hits.push({
      mark: self.drawing,
      row: i,
      x: mid.x,
      y: mid.y,
      w: 0,
      h: 0,
      color,
      target: Sector(start, end, inner, r),
    })
  }
  match m.kind {
    Arc(a, z, hole) => if p.rows > 0 { slice(0, a, z.min(a + turn), hole) }
    Pie(hole) => {
      let sizes = Array::makei(p.rows, i => positive((m.value)(i)))
      let max = sizes.fold(init=0.0, (v, x) => v.max(x))
      guard max > 0 else { return }
      let total = sizes.fold(init=0.0, (sum, x) => sum + x / max)
      let mut a = 0.0
      for i, v in sizes {
        let z = a + turn * (v / max) / total
        slice(i, a, z, hole)
        a = z
      }
    }
    RadialGrid(levels) => {
      guard p.rows > 2 else { return }
      let path = @vector.Path::new()
      let n = levels.max(1).min(32)
      for level in 1..<=n {
        for i in 0..<p.rows {
          let pt = point_at(
            i.to_double() * gap,
            r * level.to_double() / n.to_double(),
          )
          if i == 0 {
            path.move_to(pt.x, pt.y)
          } else {
            path.line_to(pt.x, pt.y)
          }
        }
        path.close()
      }
      for i in 0..<p.rows {
        let pt = point_at(i.to_double() * gap, r)
        path.move_to(cx, cy)
        path.line_to(pt.x, pt.y)
      }
      self.shape(
        path,
        if dark {
          @nb.Color::rgb(81, 92, 107)
        } else {
          @nb.Color::rgb(198, 208, 220)
        },
        width=0.8,
      )
    }
    RadialLine(maximum) => {
      guard maximum > 0 && finite(maximum) else { return }
      let color = m.ink(index, dark)
      if p.label is Some(label) && r > 0 {
        for i in 0..<p.rows {
          let text = label(i)
          let width = (self.measure)(text, 11)
          let pt = point_at(gap * i.to_double(), r + 12)
          let x = if pt.x > cx + 5 {
            pt.x - 6
          } else if pt.x < cx - 5 {
            pt.x - width + 6
          } else {
            pt.x - width / 2
          }
          if x >= 0 &&
            x + width <= b.x * 2 + b.w &&
            pt.y >= 8 &&
            pt.y <= b.y + b.h {
            self.caption(x, pt.y - 8, width, text)
          }
        }
      }
      let pts = []
      for i in 0..<p.rows {
        guard (m.value)(i) is Some(v) && finite(v) else { continue }
        let angle = gap * i.to_double()
        let pt = point_at(angle, r * unit(v / maximum))
        pts.push(pt)
        self.hits.push({
          mark: self.drawing,
          row: i,
          x: pt.x,
          y: pt.y,
          w: 0,
          h: 0,
          color,
          target: Sector(angle - gap / 2, angle + gap / 2, 0, r),
        })
      }
      let path = @vector.Path::new()
      trace_path(path, pts, m.curve)
      if pts.length() >= 3 {
        path.close()
        self.shape(
          path,
          color.with_opacity(if dark { 0.09 } else { 0.18 }),
          reveal=GrowCenter,
          anchor=cx,
          anchor2=cy,
        )
      }
      self.shape(
        path,
        color,
        width=m.width,
        reveal=GrowCenter,
        anchor=cx,
        anchor2=cy,
      )
    }
    _ => ()
  }
}
