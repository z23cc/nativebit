///|
priv struct State {
  matrix : Affine
  opacity : Double
  clip : Mask?
}

///|
/// Coverage of one clip. Only the rows from `top` to `bottom` hold anything.
priv struct Mask {
  bytes : FixedArray[Byte]
  mut top : Int32
  mut bottom : Int32
  /// Whether it covers a part of any pixel.
  mut soft : Bool
}

///|
const NoRow : Int32 = 0x3fffffff

///|
/// Scratch rows of one shape at a time. They are empty between two shapes.
priv struct Raster {
  rows : FixedArray[Array[Boundary]?]
  coverage : FixedArray[Double]
  lo : FixedArray[Int32]
  hi : FixedArray[Int32]
  indices : FixedArray[Int32]
  mut top : Int32
  mut bottom : Int32
}

///|
fn Raster::new(width : Int32, height : Int32) -> Raster {
  Raster::sized(width, height, (width + 1) * height)
}

///|
fn Raster::sized(width : Int32, height : Int32, cells : Int32) -> Raster {
  {
    rows: FixedArray::make(height, None),
    coverage: FixedArray::make(cells, 0),
    lo: FixedArray::make(height, NoRow),
    hi: FixedArray::make(height, -1),
    indices: FixedArray::make(width, 0),
    top: NoRow,
    bottom: 0,
  }
}

///|
fn Raster::fits(r : Raster, b : Bitmap) -> Bool {
  r.indices.length() >= b.width_px &&
  r.rows.length() >= b.height_px &&
  r.coverage.length() >= (b.width_px + 1) * b.height_px
}

///|
/// What a canvas has while its rows are lent to a job.
let no_rows : Raster = Raster::new(0, 0)

///|
/// Take back the rows, or make new ones when a job was dropped with them.
fn Canvas::ready(c : Canvas) -> Unit {
  if !c.raster.fits(c.bitmap) {
    c.raster = Raster::new(c.bitmap.width_px, c.bitmap.height_px)
  }
}

///|
fn Raster::touch(r : Raster, top : Int32, bottom : Int32) -> Unit {
  if top < bottom {
    r.top = r.top.min(top)
    r.bottom = r.bottom.max(bottom)
  }
}

///|
pub struct Canvas {
  bitmap : Bitmap
  priv mut state : State
  priv outlines : Array[Outline]
  priv ramps : Array[RampTable]
  priv work : Work?
  priv masks : Array[Mask]
  priv stack : Array[State]
  priv mut raster : Raster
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
    raster: Raster::new(bitmap.width_px, bitmap.height_px),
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
  let raster = c.raster
  let coverage = raster.coverage
  let base = y * (w + 1)
  let h = (bot - top) * sign
  raster.lo[y] = raster.lo[y].min(i)
  raster.hi[y] = raster.hi[y].max(j)
  if i == j && !(l < 0 && r > 0) {
    let tail = h * ((l + r) * 0.5 - i.to_double()).max(0)
    if i < w {
      coverage[base + i] += h - tail
      coverage[base + i + 1] += tail
    }
  } else {
    let k = h / (r - l)
    if l < 0 {
      coverage[base] += -l * k
    }
    for x in i..<(j + 1).min(w) {
      let left = l.max(x.to_double())
      let right = r.min(x.to_double() + 1)
      let area = k * (right - left)
      let tail = area * ((left + right) * 0.5 - x.to_double())
      coverage[base + x] += area - tail
      coverage[base + x + 1] += tail
    }
  }
}

///|
fn Canvas::raster(
  c : Canvas,
  paths : Array[Contour],
  rule : FillRule,
  shade : (Double, Double) -> Pixel,
  mask : Mask?,
  paint? : Paint,
) -> Unit {
  for path in paths {
    ignore(c.add_edges(path.points))
  }
  let shape = c.shape(rule, shade, mask~, paint?)
  ignore(c.draw_rows(shape, shape.top, shape.bottom))
}

///|
/// A shape between its outline and its pixels. Its rows can be drawn in several bands.
priv struct Shape {
  rule : FillRule
  shade : (Double, Double) -> Pixel
  mask : Mask?
  gradient : Gradient?
  /// The units of work for a pixel.
  price : Int32
  finished : Bool
  top : Int32
  bottom : Int32
  mut residual : Double
}

///|
/// Take the edges added so far.
fn Canvas::shape(
  c : Canvas,
  rule : FillRule,
  shade : (Double, Double) -> Pixel,
  mask~ : Mask? = None,
  paint? : Paint,
  finished~ : Bool = false,
) -> Shape {
  let top = c.raster.top
  let bottom = c.raster.bottom
  c.raster.top = NoRow
  c.raster.bottom = 0
  if mask is Some(k) && top < bottom {
    k.top = k.top.min(top)
    k.bottom = k.bottom.max(bottom)
  }
  let gradient = if mask is None && paint is Some(p) {
    c.prepare(p, c.state.matrix)
  } else {
    None
  }
  let price = match paint {
    _ if mask is Some(_) || gradient is Some(_) => 1
    Some(Solid(_)) => 1
    Some(Pattern(_, _, _) | Transformed(Pattern(_, _, _), _)) => 5
    _ => ExactUnits
  }
  { rule, shade, mask, gradient, price, finished, top, bottom, residual: 0, }
}

///|
/// Draw the rows from `top` on, up to `bottom` or as far as one step goes. The answer is where to
/// go on.
fn Canvas::draw_rows(
  c : Canvas,
  s : Shape,
  top : Int32,
  bottom : Int32,
) -> Int32 {
  let bottom = if s.finished {
    bottom
  } else {
    c.finish_rows(s.rule, top, bottom)
  }
  let { lo: los, hi: his, coverage, .. } = c.raster
  if c.work is Some(_) {
    for y in top..<bottom {
      if !c.spend((his[y] - los[y] + 1).max(0) * s.price) {
        return bottom
      }
    }
  }
  if s.gradient is Some(g) {
    g.draw(c, s, top, bottom)
    return bottom
  }
  let shade = s.shade
  let b = c.bitmap
  let w = b.width_px
  let mut box_left = w
  let mut box_top = b.height_px
  let mut box_right = 0
  let mut box_bottom = 0
  let mut residual = s.residual
  for y in top..<bottom {
    let base = y * (w + 1)
    let mut sum = 0.0
    let mut first = w
    let mut last = 0
    for x in los[y]..<(his[y] + 2).min(w + 1) {
      sum += coverage[base + x]
      coverage[base + x] = 0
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
        Some(k) => alpha * k.bytes[i].to_int().to_double() / 255
        None => alpha
      }
      if s.mask is Some(k) {
        let v = byte(t * 255)
        if v > k.bytes[i] {
          k.bytes[i] = v
          if v != b'\xff' {
            k.soft = true
          }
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
      box_left = box_left.min(first)
      box_right = box_right.max(last)
      box_top = box_top.min(y)
      box_bottom = y + 1
    }
    los[y] = NoRow
    his[y] = -1
  }
  s.residual = residual
  c.mark(box_left, box_top, box_right, box_bottom)
  bottom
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
fn Canvas::take_mask(c : Canvas) -> Mask {
  let w = c.bitmap.width_px
  match c.masks.pop() {
    Some(mask) => {
      if mask.top < mask.bottom {
        mask.bytes.fill(0, start=mask.top * w, end=mask.bottom * w)
      }
      mask.top = NoRow
      mask.bottom = 0
      mask.soft = false
      mask
    }
    None =>
      {
        bytes: FixedArray::make(w * c.bitmap.height_px, 0),
        top: NoRow,
        bottom: 0,
        soft: false,
      }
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
  let p = Path::new()
  p.rect(dst)
  c.raster(c.flat(p), NonZero, bitmap_shader(b, src, dst, filter, m), None)
}

///|
/// The pixels of `src` in `b` stretched over `dst`. `inv` leads from pixels to the space of `dst`.
fn bitmap_shader(
  b : Bitmap,
  src : VectorRect,
  dst : VectorRect,
  filter : Filter,
  inv : Affine,
) -> (Double, Double) -> Pixel {
  let x0 = src.x + src.w.min(1) / 2
  let y0 = src.y + src.h.min(1) / 2
  let x1 = (src.x + src.w - src.w.min(1) / 2).max(x0)
  let y1 = (src.y + src.h - src.h.min(1) / 2).max(y0)
  (x, y) => {
    let q = inv.apply(x, y)
    b.sample(
      pt(
        (src.x + (q.x - dst.x) * src.w / dst.w).clamp(min=x0, max=x1),
        (src.y + (q.y - dst.y) * src.h / dst.h).clamp(min=y0, max=y1),
      ),
      filter,
      false,
    )
  }
}
