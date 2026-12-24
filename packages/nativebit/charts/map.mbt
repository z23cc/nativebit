///|
pub(all) enum Projection {
  Mercator
  EqualEarth
  Albers
}

///|
pub suberror MapError {
  InvalidGeometry
  MapLimit
}

///|
struct Regions {
  parts : Array[Array[Array[@vector.Point]]]
  bounds : @vector.VectorRect
}

///|
fn Projection::project(self : Projection, p : @vector.Point) -> @vector.Point {
  let rad = @math.PI / 180.0
  let x = p.x * rad
  let y = p.y * rad
  match self {
    Mercator => {
      let lat = y.clamp(min=-1.4844222297453324, max=1.4844222297453324)
      { x, y: -@math.ln(@math.tan(@math.PI / 4 + lat / 2)), }
    }
    EqualEarth => {
      let t = @math.asin(0.8660254037844386 * @math.sin(y))
      let u = t * t
      let v = u * u * u
      let d = 1.340264 - 0.243318 * u + v * (0.006251 + 0.034164 * u)
      {
        x: x * @math.cos(t) / (0.8660254037844386 * d),
        y: -t * (1.340264 - 0.081106 * u + v * (0.000893 + 0.003796 * u)),
      }
    }
    Albers => {
      let a = @math.sin(20.0 * rad)
      let b = @math.sin(50.0 * rad)
      let n = (a + b) / 2
      let r = (1.0 + a * b - 2.0 * n * @math.sin(y)).sqrt() / n
      { x: r * @math.sin(n * x), y: r * @math.cos(n * x), }
    }
  }
}

///|
fn cut(
  ring : Array[@vector.Point],
  meridian : Double,
  east : Bool,
) -> Array[@vector.Point] {
  let out = []
  guard ring.last() is Some(last) else { return out }
  let mut a = last
  for b in ring {
    let inside = if east { b.x >= meridian } else { b.x <= meridian }
    if inside != (if east { a.x >= meridian } else { a.x <= meridian }) {
      out.push(@vector.Point::{
        x: meridian,
        y: a.y + (meridian - a.x) / (b.x - a.x) * (b.y - a.y),
      })
    }
    if inside {
      out.push(b)
    }
    a = b
  }
  out
}

///|
/// Unwrap consecutive vertices first. Split each crossing at the same
/// meridian for shell and holes before projecting either side.
fn rings(
  raw : Json,
  budget : Ref[Int32],
) -> Array[Array[@vector.Point]] raise MapError {
  guard raw is Array(coords) && coords.length() >= 4 else {
    raise InvalidGeometry
  }
  budget.val -= coords.length()
  guard budget.val >= 0 else { raise MapLimit }
  let ring : Array[@vector.Point] = []
  let mut offset = 0.0
  let mut lat = 0.0
  for pair in coords {
    guard pair is Array([Number(x, ..), Number(y, ..), ..]) &&
      x.abs() <= 180 &&
      y.abs() <= 90 else {
      raise InvalidGeometry
    }
    if ring.last() is Some(p) {
      let dx = x + offset - p.x
      if dx > 180 {
        offset -= 360
      } else if dx < -180 {
        offset += 360
      }
    }
    if offset.abs() > 360 {
      raise InvalidGeometry
    }
    ring.push({ x: x + offset, y, })
    lat += y
  }
  let first = ring[0]
  let last = ring[ring.length() - 1]
  guard (last.x - first.x - offset).abs() < 1.0e-9 && last.y == first.y else {
    raise InvalidGeometry
  }
  if offset != 0 {
    let pole = if lat < 0 { -90.0 } else { 90.0 }
    ring.push({ x: last.x, y: pole, })
    ring.push({ x: first.x, y: pole, })
  }
  if ring.all(p => p.x.abs() <= 180) {
    return [ring]
  }
  let out = []
  for shift in [-360.0, 0.0, 360.0] {
    let piece = cut(cut(ring, shift - 180, true), shift + 180, false)
    if piece.length() >= 3 {
      out.push(piece.map(p => @vector.Point::{ ..p, x: p.x - shift, }))
    }
  }
  out
}

///|
pub fn regions(
  data : Json,
  projection~ : Projection = EqualEarth,
) -> Regions raise MapError {
  let features = match data {
    { "type": String("FeatureCollection"), "features": Array(list), .. } => list
    _ => [data]
  }
  if features.length() > 4096 {
    raise MapLimit
  }
  let budget = Ref(200000)
  let xs = Extent::{ lo: @double.infinity, hi: -@double.infinity, }
  let ys = Extent::{ lo: @double.infinity, hi: -@double.infinity, }
  let parts = []
  for f in features {
    let geo = match f {
      { "type": String("Feature"), "geometry": g, .. } => g
      _ => f
    }
    let polys = match geo {
      { "type": String("Polygon"), "coordinates": p, .. } => [p]
      { "type": String("MultiPolygon"), "coordinates": Array(ps), .. } => ps
      _ => raise InvalidGeometry
    }
    let paths = []
    for poly in polys {
      guard poly is Array(rs) && !rs.is_empty() else { raise InvalidGeometry }
      for r in rs {
        for piece in rings(r, budget) {
          paths.push(
            piece.map(p => {
              let q = projection.project(p)
              xs.add(q.x)
              ys.add(q.y)
              q
            }),
          )
        }
      }
    }
    if paths.is_empty() {
      raise InvalidGeometry
    }
    parts.push(paths)
  }
  guard xs.hi > xs.lo && ys.hi > ys.lo else { raise InvalidGeometry }
  {
    parts,
    bounds: { x: xs.lo, y: ys.lo, w: xs.hi - xs.lo, h: ys.hi - ys.lo, },
  }
}

///|
pub fn Regions::map_chart(
  self : Regions,
  value : Value,
  format? : (Double) -> String,
) -> Plot {
  plot(self.parts.length(), [mark(Regions(self, format), value)])
}

///|
fn Frame::regions(
  self : Frame,
  geo : Regions,
  m : Mark,
  label : ((Int32) -> String)?,
  fmt : ((Double) -> String)?,
  dark : Bool,
  scale : Double,
) -> Unit {
  let b = self.box
  let r = geo.bounds
  let k = (b.w / r.w).min((b.h - 24) / r.h)
  guard finite(k) && k > 0 else { return }
  let dx = b.x + (b.w - r.w * k) / 2
  let dy = b.y + (b.h - 24 - r.h * k) / 2
  let values = Array::makei(geo.parts.length(), m.value)
  let ext = Extent::{ lo: @double.infinity, hi: -@double.infinity, }
  for v in values {
    if v is Some(n) && finite(n) {
      ext.add(n)
    }
  }
  let (lo, hi) = ext.pair()
  let edge = if dark {
    @nb.Color::rgb(22, 29, 44)
  } else {
    @nb.Color::rgb(255, 255, 255)
  }
  let tol = 0.6 / scale.max(1)
  for row, rings in geo.parts {
    let path = @vector.Path::new()
    for ring in rings {
      let pts : Array[@vector.Point] = []
      for q in ring {
        let x = dx + (q.x - r.x) * k
        let y = dy + (q.y - r.y) * k
        if pts.last() is Some(prev) &&
          (prev.x - x).abs() < tol &&
          (prev.y - y).abs() < tol {
          continue
        }
        pts.push({ x, y, })
      }
      if pts.length() >= 3 {
        trace_path(path, simplified(pts, scale), Linear)
      } else {
        continue
      }
      path.close()
    }
    let color = if values[row] is Some(v) && finite(v) {
      sequential(if hi > lo { (v - lo) / (hi - lo) } else { 0.5 }, dark~)
    } else {
      @nb.Color::rgb(150, 155, 164)
    }
    self.shape(path, color, even=true)
    self.shape(path, edge, width=1)
    let box = path.bounds()
    if box.w > 0 && box.h > 0 {
      let cx = box.x + box.w / 2
      let cy = box.y + box.h / 2
      if label is Some(text) {
        let name = text(row)
        let width = (self.measure)(name, 11)
        if box.h >= 16 &&
          [cx - width / 2, cx, cx + width / 2].all(x => {
            path.contains(x, cy, EvenOdd)
          }) {
          self.caption(cx - width / 2, cy - 8, width, name, ink=contrast(color))
        }
      }
      self.hits.push({
        mark: self.drawing,
        row,
        x: cx,
        y: cy,
        w: 0,
        h: 0,
        color,
        target: Region(path),
      })
    }
  }
  let y = b.y + b.h - 16
  let name = fmt.unwrap_or(n => n.to_string())
  for i in 0..<5 {
    let t = i.to_double() / 4
    let x = b.x + b.w * 0.25 + b.w * 0.1 * i.to_double()
    let swatch = @vector.Path::new()
    swatch.rect({ x, y: y + 4, w: b.w * 0.1 + 0.2, h: 8, })
    self.shape(swatch, sequential(t, dark~))
  }
  let w = b.w * 0.25 - 5
  let low = fit_text(name(lo), w, 11, self.measure)
  let lw = (self.measure)(low, 11).min(w)
  self.caption(b.x + w - lw, y, lw, low)
  self.caption(b.x + b.w - w, y, w, fit_text(name(hi), w, 11, self.measure))
}
