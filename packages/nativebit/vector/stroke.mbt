///|
pub(all) enum Cap {
  Butt
  Round
  Square
}

///|
pub(all) enum Join {
  Miter
  Round
  Bevel
}

///|
pub(all) struct StrokeStyle {
  width : Double
  cap : Cap
  join : Join
  miter_limit : Double
  dash : Array[Double]
  dash_offset : Double
}

///|
pub fn StrokeStyle::new(
  width : Double,
  cap~ : Cap = Butt,
  join~ : Join = Miter,
  miter_limit~ : Double = 4,
  dash~ : Array[Double] = [],
  dash_offset~ : Double = 0,
) -> StrokeStyle {
  { width, cap, join, miter_limit, dash, dash_offset, }
}

///|
fn dashed(c : Contour, s : StrokeStyle) -> Array[Contour] {
  let d = s.dash
  let n = d.length()
  let mut period = 0.0
  for v in d {
    if !(v >= 0 && v <= 1.0e9) {
      return [c]
    }
    period += v
  }
  if period < 0.000001 || c.points.length() < 2 {
    return [c]
  }
  if n % 2 == 1 {
    period *= 2
  }
  let mut offset = safe(s.dash_offset)
  offset -= period * (offset / period).floor()
  let mut j = 0
  while offset > 0 && offset >= d[j % n] && j < 2 * n {
    offset -= d[j % n]
    j += 1
  }
  let mut left = d[j % n] - offset
  let result : Array[Contour] = []
  let mut a = c.points[0]
  let mut run : Array[Point] = [a]
  let first = j % 2 == 0
  let mut steps = 0
  for i in 1..<(c.points.length() + (if c.closed { 1 } else { 0 })) {
    let b = c.points[i % c.points.length()]
    let mut dist = b.sub(a).norm()
    while dist > 0 {
      steps += 1
      if steps > 65536 {
        return result
      }
      let take = left.min(dist)
      a = if take == dist { b } else { a.add(b.sub(a).mul(take / dist)) }
      if j % 2 == 0 {
        run.push(a)
      }
      dist -= take
      left -= take
      if left <= 0 {
        if j % 2 == 0 {
          result.push({ points: run, closed: false, })
        }
        run = [a]
        j += 1
        left = d[j % n]
      }
    }
  }
  if j % 2 == 0 && run.length() > 1 {
    if first && c.closed {
      if result.is_empty() {
        return [c]
      }
      run.append(result[0].points)
      result[0] = { points: run, closed: false, }
    } else {
      result.push({ points: run, closed: false, })
    }
  }
  result
}

///|
fn fan(
  out : Array[Point],
  center : Point,
  r : Point,
  angle : Double,
  scale : Double,
) -> Unit {
  let count = (angle.abs() * (r.norm() * scale * 16).sqrt())
    .ceil()
    .to_int()
    .clamp(min=4, max=256)
  for i in 1..<count {
    let t = angle * i.to_double() / count.to_double()
    out.push(center.add(r.mul(@math.cos(t))).add(r.left().mul(@math.sin(t))))
  }
}

///|
fn direction(a : Point, b : Point) -> Point {
  let d = b.sub(a)
  d.mul(1.0 / d.norm())
}

///|
fn side(
  out : Array[Point],
  v : Array[Point],
  closed : Bool,
  s : StrokeStyle,
  scale : Double,
) -> Unit {
  let n = v.length()
  let r = s.width / 2
  for i in 0..<n {
    if out.length() > 262144 {
      return
    }
    let p = v[i]
    if !closed && i == 0 {
      let d = direction(p, v[1])
      out.push(
        p.add(d.left().mul(r)).sub(d.mul(if s.cap is Square { r } else { 0 })),
      )
    } else if !closed && i == n - 1 {
      let d = direction(v[i - 1], p)
      let normal = d.left().mul(r)
      out.push(p.add(normal).add(d.mul(if s.cap is Square { r } else { 0 })))
      if s.cap is Round {
        fan(out, p, normal, -Pi, scale)
      }
    } else {
      let a = direction(v[(i + n - 1) % n], p)
      let b = direction(p, v[(i + 1) % n])
      let u = a.left().mul(r)
      let w = b.left().mul(r)
      let k = 1.0 + a.dot(b)
      let m = u.add(w).mul(1.0 / k.max(0.0000001))
      if k > 0.0000001 &&
        (
          (
            a.cross(b) > 0 &&
            m.norm() <=
            r +
            v[(i + n - 1) % n].sub(p).norm().min(v[(i + 1) % n].sub(p).norm())
          ) ||
          (s.join is Miter && m.norm() <= s.miter_limit * r)
        ) {
        out.push(p.add(m))
      } else {
        out.push(p.add(u))
        if s.join is Round && a.cross(b) <= 0 {
          fan(out, p, u, -@math.acos(a.dot(b).clamp(min=-1, max=1)), scale)
        } else if a.cross(b) > 0 {
          out.push(p)
        }
        out.push(p.add(w))
      }
    }
  }
}

///|
pub fn Canvas::stroke(
  c : Canvas,
  p : Path,
  paint : Paint,
  style : StrokeStyle,
) -> Unit {
  let width = safe(style.width)
  if width <= 0 {
    return
  }
  let s = { ..style, width, }
  let scale = c.state.matrix.size()
  let paths : Array[Contour] = []
  let mut budget = 262144
  for contour in c.flat(p) {
    for run in dashed(contour, s) {
      if budget <= 0 {
        return
      }
      let v : Array[Point] = []
      for a in run.points {
        if v.last() is Some(b) && a.sub(b).norm() < 0.0000001 {
          continue
        }
        v.push(a)
      }
      if run.closed &&
        v.length() > 1 &&
        v[0].sub(v[v.length() - 1]).norm() < 0.0000001 {
        ignore(v.pop())
      }
      let points : Array[Point] = []
      if v.length() == 1 {
        if s.cap is Round {
          let r = pt(width / 2, 0)
          points.push(v[0].add(r))
          fan(points, v[0], r, -2 * Pi, scale)
          budget -= points.length()
        }
      } else if v.length() > 1 {
        side(points, v, run.closed, s, scale)
        if run.closed {
          paths.push({ points, closed: true, })
        }
        v.rev_in_place()
        let other = if run.closed { [] } else { points }
        side(other, v, run.closed, s, scale)
        budget -= other.length() +
          (if run.closed { points.length() } else { 0 })
        paths.push({ points: other, closed: true, })
        continue
      }
      paths.push({ points, closed: true, })
    }
  }
  c.raster(paths, NonZero, shader(paint, c.state.matrix), None, outline=true)
}
