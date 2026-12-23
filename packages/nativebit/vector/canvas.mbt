///|
priv struct State {
  matrix : Affine
  opacity : Double
  clip : FixedArray[Byte]?
}

///|
pub struct Canvas {
  bitmap : Bitmap
  priv mut state : State
  priv outlines : Array[Outline]
  priv ramps : Array[RampTable]
  priv indices : FixedArray[Int32]
  priv work : Work?
  priv masks : Array[FixedArray[Byte]]
  priv stack : Array[State]
  priv rows : FixedArray[Array[Boundary]?]
  priv coverage : FixedArray[Double]
  priv lo : FixedArray[Int32]
  priv hi : FixedArray[Int32]
  priv mut dirty : VectorRect?
}

///|
pub fn Canvas::new(bitmap : Bitmap, scale~ : Double = 1) -> Canvas {
  {
    bitmap,
    state: { matrix: Affine::scale(scale, scale), opacity: 1, clip: None, },
    stack: [],
    masks: [],
    work: None,
    outlines: [],
    ramps: [],
    indices: FixedArray::make(bitmap.width_px, 0),
    rows: FixedArray::make(bitmap.height_px, None),
    coverage: FixedArray::make((bitmap.width_px + 1) * bitmap.height_px, 0),
    lo: FixedArray::make(bitmap.height_px, bitmap.width_px),
    hi: FixedArray::make(bitmap.height_px, 0),
    dirty: None,
  }
}

///|
pub fn Canvas::save(c : Canvas) -> Unit {
  c.stack.push(c.state)
}

///|
pub fn Canvas::restore(c : Canvas) -> Unit {
  if c.stack.pop() is Some(s) {
    if c.state.clip is Some(mask) &&
      !(s.clip is Some(old) && physical_equal(mask, old)) {
      c.masks.push(mask)
    }
    c.state = s
  }
}

///|
pub fn Canvas::transform(c : Canvas, m : Affine) -> Unit {
  c.state = { ..c.state, matrix: c.state.matrix.multiply(m), }
}

///|
pub fn Canvas::set_opacity(c : Canvas, v : Double) -> Unit {
  c.state = { ..c.state, opacity: unit(v), }
}

///|
pub fn Canvas::dirty_rect(c : Canvas) -> VectorRect? {
  c.dirty
}

///|
fn Canvas::mark(c : Canvas, x : Int32, y : Int32, r : Int32, b : Int32) -> Unit {
  if x >= r || y >= b {
    return
  }
  let a = x.to_double()
  let t = y.to_double()
  c.dirty = Some(
    match c.dirty {
      None => { x: a, y: t, w: (r - x).to_double(), h: (b - y).to_double(), }
      Some(d) => {
        let x = d.x.min(a)
        let y = d.y.min(t)
        {
          x,
          y,
          w: (d.x + d.w).max(r.to_double()) - x,
          h: (d.y + d.h).max(b.to_double()) - y,
        }
      }
    },
  )
}

///|
pub fn Canvas::clear(
  c : Canvas,
  color~ : @nb.Color = @nb.Color::transparent(),
) -> Unit {
  let b = c.bitmap
  let p = pixel(color)
  for x in 0..<b.width_px {
    b.write(4 * x, p)
  }
  for y in 1..<b.height_px {
    b.bytes.blit_to(b.bytes, len=b.stride, dst_offset=y * b.stride)
  }
  c.dirty = None
}

///|
/// Integrate each directed edge over one row. Each cell contributes a
/// trapezoid here and its complement to the next prefix sum.
fn Canvas::edge_part(
  c : Canvas,
  y : Int32,
  a : Point,
  slope : Double,
  top : Double,
  bot : Double,
  sign : Double,
) -> Unit {
  let w = c.bitmap.width_px
  let x0 = a.x + slope * (top - a.y)
  let x1 = a.x + slope * (bot - a.y)
  let l = x0.min(x1)
  let r = x0.max(x1)
  let i = l.to_int().clamp(min=0, max=w)
  let j = r.to_int().clamp(min=0, max=w)
  let base = y * (w + 1)
  let h = (bot - top) * sign
  c.lo[y] = c.lo[y].min(i)
  c.hi[y] = c.hi[y].max(j)
  if i == j && !(l < 0 && r > 0) {
    let tail = h * ((l + r) * 0.5 - i.to_double()).max(0)
    if i < w {
      c.coverage[base + i] += h - tail
      c.coverage[base + i + 1] += tail
    }
  } else {
    let k = h / (r - l)
    if l < 0 {
      c.coverage[base] += -l * k
    }
    for x in i..<(j + 1).min(w) {
      let left = l.max(x.to_double())
      let right = r.min(x.to_double() + 1)
      let area = k * (right - left)
      let tail = area * ((left + right) * 0.5 - x.to_double())
      c.coverage[base + x] += area - tail
      c.coverage[base + x + 1] += tail
    }
  }
}

///|
fn Canvas::raster(
  c : Canvas,
  paths : Array[Contour],
  rule : FillRule,
  shade : (Double, Double) -> Pixel,
  mask : FixedArray[Byte]?,
  sweep? : Sweep,
  record? : Outline,
  paint? : Paint,
) -> Unit {
  let rows = match sweep {
    Some(s) => s
    None => Sweep::new(c)
  }
  for path in paths {
    rows.add(c, path.points)
  }
  if c.spend(0) {
    rows.finish(c, rule)
  }
  c.shade_rows(shade, mask, paint, record)
}

///|
fn Canvas::shade_rows(
  c : Canvas,
  shade : (Double, Double) -> Pixel,
  mask : FixedArray[Byte]?,
  paint : Paint?,
  record : Outline?,
) -> Unit {
  let m = c.state.matrix
  let b = c.bitmap
  let w = b.width_px
  if c.work is Some(_) {
    for y in 0..<b.height_px {
      if !c.spend((c.hi[y] - c.lo[y] + 1).max(0)) {
        break
      }
    }
  }
  if !c.spend(0) {
    for y in 0..<b.height_px {
      if c.hi[y] >= c.lo[y] {
        c.coverage.fill(0, start=y * (w + 1), end=(y + 1) * (w + 1))
      }
      c.lo[y] = w
      c.hi[y] = 0
    }
    return
  }
  if record is Some(o) {
    o.capture(c)
  }
  if paint is Some(p) && mask is None && c.prepare(p, m) is Some(g) {
    g.draw(c, shade)
    return
  }
  let mut left = w
  let mut top = b.height_px
  let mut right = 0
  let mut bottom = 0
  let mut residual = 0.0
  for y in 0..<b.height_px {
    let lo = c.lo[y]
    let hi = c.hi[y]
    let base = y * (w + 1)
    let mut sum = 0.0
    let mut first = w
    let mut last = 0
    for x in lo..<(hi + 2).min(w + 1) {
      sum += c.coverage[base + x]
      c.coverage[base + x] = 0
      if x == w {
        break
      }
      let area = sum.abs().min(1)
      if area <= 1.0e-12 {
        continue
      }
      // Carry fractional byte rounding across boundary pixels to conserve area.
      let alpha = if area >= 1.0 - 1.0e-12 {
        1.0
      } else {
        let exact = area * 255 + residual
        let rounded = byte(exact).to_int().to_double()
        residual = exact - rounded
        rounded / 255
      }
      if alpha <= 0 {
        continue
      }
      let i = y * w + x
      let t = match c.state.clip {
        Some(k) => alpha * k[i].to_int().to_double() / 255
        None => alpha
      }
      if mask is Some(k) {
        let v = byte(t * 255)
        if v > k[i] {
          k[i] = v
        }
      } else if t * c.state.opacity > 0 {
        let p = shade(x.to_double() + 0.5, y.to_double() + 0.5)
        if p.a > 0 {
          b.blend(i * 4, p, t * c.state.opacity)
          first = first.min(x)
          last = x + 1
        }
      }
    }
    if first < last {
      left = left.min(first)
      right = right.max(last)
      top = top.min(y)
      bottom = y + 1
    }
    c.lo[y] = w
    c.hi[y] = 0
  }
  c.mark(left, top, right, bottom)
}

///|
fn Canvas::flat(c : Canvas, p : Path) -> Array[Contour] {
  let paths = p.flatten(0.15 / c.state.matrix.size())
  for path in paths {
    if !c.spend(12 * path.points.length()) {
      return []
    }
  }
  paths
}

///|
fn Canvas::take_mask(c : Canvas) -> FixedArray[Byte] {
  match c.masks.pop() {
    Some(mask) => {
      mask.fill(0)
      mask
    }
    None => FixedArray::make(c.bitmap.width_px * c.bitmap.height_px, 0)
  }
}

///|
pub fn Canvas::clip_path(
  c : Canvas,
  p : Path,
  rule~ : FillRule = NonZero,
) -> Unit {
  let mask = c.take_mask()
  c.raster(
    c.flat(p),
    rule,
    (_, _) => pixel(@nb.Color::transparent()),
    Some(mask),
  )
  if c.state.clip is Some(old) &&
    !(c.stack.last() is Some(saved) &&
    saved.clip is Some(k) &&
    physical_equal(k, old)) {
    c.masks.push(old)
  }
  c.state = { ..c.state, clip: Some(mask), }
}

///|
fn Canvas::opaque_rect(c : Canvas, p : Path, paint : Paint) -> Bool {
  if c.state.clip is Some(_) || c.state.opacity != 1 {
    return false
  }
  let vertical = match paint {
    Solid(color) => {
      if color.a() != 255 {
        return false
      }
      false
    }
    Linear(u, v, s, _) => {
      if s.is_empty() {
        return false
      }
      for stop in s {
        if stop.color.a() != 255 {
          return false
        }
      }
      u.x == v.x
    }
    _ => return false
  }
  let m = c.state.matrix
  guard m.b == 0 &&
    m.c == 0 &&
    p.commands is [Move(a), Line(b), Line(d), Line(e), Close] &&
    a.y == b.y &&
    b.x == d.x &&
    d.y == e.y &&
    e.x == a.x else {
    return false
  }
  let l = m.map(a)
  let r = m.map(d)
  let dst = c.bitmap
  let left = l.x.min(r.x).max(0)
  let top = l.y.min(r.y).max(0)
  let right = l.x.max(r.x).min(dst.width_px.to_double())
  let bottom = l.y.max(r.y).min(dst.height_px.to_double())
  if right <= left || bottom <= top {
    return true
  }
  if left != left.floor() ||
    top != top.floor() ||
    right != right.floor() ||
    bottom != bottom.floor() {
    return false
  }
  let x0 = left.to_int()
  let x1 = right.to_int()
  if !c.spend((x1 - x0) * (bottom - top).to_int()) {
    return true
  }
  let y0 = top.to_int()
  let y1 = bottom.to_int()
  if paint is Linear(u, v, stops, spread) && u.x != v.x && u.y != v.y {
    guard spread is Pad && m.invert() is Some(inv) else { return false }
    let d = v.sub(u)
    let dx = inv.a * d.x / d.dot(d)
    if !(dx.abs() > 1.0e-12 && dx.abs() < 1.0e9) {
      return false
    }
    for y in y0..<y1 {
      let x = if dx > 0 { x0 } else { x1 - 1 }
      let t = inv.apply(x.to_double() + 0.5, y.to_double() + 0.5).sub(u).dot(d) /
        d.dot(d)
      dst.gradient_row(
        stops,
        t,
        dx.abs(),
        y * dst.stride + 4 * x,
        if dx > 0 {
          4
        } else {
          -4
        },
        x1 - x0,
      )
    }
    c.mark(x0, y0, x1, y1)
    return true
  }
  let offset = y0 * dst.stride + x0 * 4
  let sample = shader(paint, m)
  if vertical {
    for y in y0..<y1 {
      let color = sample(left + 0.5, y.to_double() + 0.5)
      let start = y * dst.stride + x0 * 4
      dst.write(start, color)
      let mut span = 4
      while span < (x1 - x0) * 4 {
        dst.bytes.blit_to(
          dst.bytes,
          len=span.min((x1 - x0) * 4 - span),
          src_offset=start,
          dst_offset=start + span,
        )
        span *= 2
      }
    }
  } else {
    for x in x0..<x1 {
      dst.write(y0 * dst.stride + x * 4, sample(x.to_double() + 0.5, top + 0.5))
    }
    for y in (y0 + 1)..<y1 {
      dst.bytes.blit_to(
        dst.bytes,
        len=(x1 - x0) * 4,
        src_offset=offset,
        dst_offset=y * dst.stride + x0 * 4,
      )
    }
  }
  c.mark(x0, y0, x1, y1)
  true
}

///|
pub fn Canvas::fill(
  c : Canvas,
  p : Path,
  paint : Paint,
  rule~ : FillRule = NonZero,
) -> Unit {
  if !c.opaque_rect(p, paint) {
    c.raster(c.flat(p), rule, shader(paint, c.state.matrix), None, paint~)
  }
}

///|
pub fn Canvas::draw_bitmap(
  c : Canvas,
  b : Bitmap,
  src : VectorRect,
  dst : VectorRect,
  filter : Filter,
) -> Unit {
  guard c.state.matrix.invert() is Some(m) && dst.w > 0 && dst.h > 0 else {
    return
  }
  let src : VectorRect = {
    x: safe(src.x),
    y: safe(src.y),
    w: safe(src.w),
    h: safe(src.h),
  }
  if src.w <= 0 || src.h <= 0 {
    return
  }
  let x0 = src.x + src.w.min(1) / 2
  let y0 = src.y + src.h.min(1) / 2
  let x1 = (src.x + src.w - src.w.min(1) / 2).max(x0)
  let y1 = (src.y + src.h - src.h.min(1) / 2).max(y0)
  let p = Path::new()
  p.rect(dst)
  c.raster(
    c.flat(p),
    NonZero,
    (x, y) => {
      let q = m.apply(x, y)
      b.sample(
        pt(
          (src.x + (q.x - dst.x) * src.w / dst.w).clamp(min=x0, max=x1),
          (src.y + (q.y - dst.y) * src.h / dst.h).clamp(min=y0, max=y1),
        ),
        filter,
        false,
      )
    },
    None,
  )
}
