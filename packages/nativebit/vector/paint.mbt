///|
pub struct Bitmap {
  width_px : Int32
  height_px : Int32
  stride : Int32
  bytes : FixedArray[Byte]
}

///|
pub suberror BitmapError {
  InvalidSize
  InvalidBuffer
}

///|
const BitmapSide = 16384

///|
const BitmapPixels = 16777216

///|
/// Largest uniform raster scale within the side and area limits, rounded down.
pub fn Bitmap::fit_size(width : Int32, height : Int32) -> (Int32, Int32) {
  if width <= 0 || height <= 0 {
    return (0, 0)
  }
  let w = width.to_double()
  let h = height.to_double()
  let factor = 1.0
    .min(BitmapSide.to_double() / w.max(h))
    .min((BitmapPixels.to_double() / w / h).sqrt())
  ((w * factor).floor().to_int().max(1), (h * factor).floor().to_int().max(1))
}

///|
fn bitmap_size(width : Int32, height : Int32) -> Int32 raise BitmapError {
  if width < 0 ||
    height < 0 ||
    width > BitmapSide ||
    height > BitmapSide ||
    width * height > BitmapPixels {
    raise InvalidSize
  }
  width * height * 4
}

///|
pub fn Bitmap::new(width : Int32, height : Int32) -> Bitmap raise BitmapError {
  let size = bitmap_size(width, height)
  {
    width_px: width,
    height_px: height,
    stride: width * 4,
    bytes: FixedArray::make(size, 0),
  }
}

///|
pub fn Bitmap::from_bytes(
  width : Int32,
  height : Int32,
  bytes : FixedArray[Byte],
) -> Bitmap raise BitmapError {
  if bytes.length() != bitmap_size(width, height) {
    raise InvalidBuffer
  }
  { width_px: width, height_px: height, stride: width * 4, bytes, }
}

///|
pub(all) enum Spread {
  Pad
  Repeat
  Reflect
}

///|
pub(all) enum Filter {
  Nearest
  Linear
}

///|
pub using @nb {type Stop}

///|
pub(all) enum Paint {
  Solid(@nb.Color)
  Linear(Point, Point, Array[Stop], Spread)
  Radial(Point, Double, Point, Array[Stop], Spread)
  Conic(Point, Double, Array[Stop], Spread)
  Pattern(Bitmap, Affine, Filter)
  Transformed(Paint, Affine)
}

///|
/// `gradient` laid out against `rect` as a box background lays it out against the box.
pub fn Paint::gradient(gradient : @nb.Gradient, rect : VectorRect) -> Paint {
  let place = (x : Double, y : Double) => {
    pt(rect.x + safe(x) * rect.w, rect.y + safe(y) * rect.h)
  }
  let in_order = (stops : Array[Stop]) => {
    let mut last = -1.0e9
    stops.map(s => {
      last = last.max(safe(s.offset))
      { ..s, offset: last, }
    })
  }
  match gradient {
    Linear(angle, stops) => {
      let a = safe(angle) * Pi / 180
      let (x, y) = (@math.sin(a), -@math.cos(a))
      let half = (rect.w * x.abs() + rect.h * y.abs()) / 2
      let c = place(0.5, 0.5)
      let d = pt(x * half, y * half)
      Linear(c.sub(d), c.add(d), in_order(stops), Pad)
    }
    Radial(center_x~, center_y~, circle~, stops) => {
      let c = place(center_x, center_y)
      let dx = (safe(center_x) - 0.5).abs() * rect.w + rect.w / 2
      let dy = (safe(center_y) - 0.5).abs() * rect.h + rect.h / 2
      if circle {
        return Radial(c, pt(dx, dy).norm(), c, in_order(stops), Pad)
      }
      let o = pt(0, 0)
      Transformed(
        Radial(o, 2.0.sqrt(), o, in_order(stops), Pad),
        Affine::translate(c.x, c.y).multiply(Affine::scale(dx, dy)),
      )
    }
    Conic(center_x~, center_y~, from~, stops) =>
      Conic(
        place(center_x, center_y),
        (safe(from) - 90) * Pi / 180,
        in_order(stops),
        Pad,
      )
  }
}

///|
priv struct Pixel {
  b : Double
  g : Double
  r : Double
  a : Double
}

///|
fn pixel(c : @nb.Color) -> Pixel {
  let a = c.a().to_double()
  let k = a / 255
  {
    b: c.b().to_double() * k,
    g: c.g().to_double() * k,
    r: c.r().to_double() * k,
    a,
  }
}

///|
fn mix(p : Pixel, q : Pixel, t : Double) -> Pixel {
  {
    b: p.b + t * (q.b - p.b),
    g: p.g + t * (q.g - p.g),
    r: p.r + t * (q.r - p.r),
    a: p.a + t * (q.a - p.a),
  }
}

///|
fn ramp(stops : Array[Stop], spread : Spread, value : Double) -> Pixel {
  if stops.is_empty() {
    return pixel(@nb.Color::transparent())
  }
  let v = safe(value)
  let t = match spread {
    Pad => v
    Repeat => v - v.floor()
    Reflect => 1.0 - (v - 2.0 * (v / 2).floor() - 1).abs()
  }
  let mut lo = 0
  let mut hi = stops.length()
  while lo < hi {
    let mid = lo + (hi - lo) / 2
    if t < stops[mid].offset {
      hi = mid
    } else {
      lo = mid + 1
    }
  }
  if lo == 0 {
    return pixel(stops[0].color)
  }
  let a = stops[lo - 1]
  if lo == stops.length() {
    return pixel(a.color)
  }
  let b = stops[lo]
  mix(
    pixel(a.color),
    pixel(b.color),
    unit((t - a.offset) / (b.offset - a.offset)),
  )
}

///|
fn index(i : Int32, n : Int32, wrap : Bool) -> Int32 {
  if wrap {
    (i % n + n) % n
  } else {
    i.clamp(min=0, max=n - 1)
  }
}

///|
fn Bitmap::read(b : Bitmap, x : Int32, y : Int32, wrap : Bool) -> Pixel {
  let i = index(y, b.height_px, wrap) * b.stride +
    index(x, b.width_px, wrap) * 4
  {
    b: b.bytes[i].to_int().to_double(),
    g: b.bytes[i + 1].to_int().to_double(),
    r: b.bytes[i + 2].to_int().to_double(),
    a: b.bytes[i + 3].to_int().to_double(),
  }
}

///|
fn Bitmap::sample(b : Bitmap, p : Point, filter : Filter, wrap : Bool) -> Pixel {
  if b.width_px == 0 || b.height_px == 0 {
    return pixel(@nb.Color::transparent())
  }
  match filter {
    Nearest => b.read(p.x.floor().to_int(), p.y.floor().to_int(), wrap)
    Linear => {
      let x = (p.x - 0.5).floor()
      let y = (p.y - 0.5).floor()
      let u = p.x - 0.5 - x
      let i = x.to_int()
      let j = y.to_int()
      mix(
        mix(b.read(i, j, wrap), b.read(i + 1, j, wrap), u),
        mix(b.read(i, j + 1, wrap), b.read(i + 1, j + 1, wrap), u),
        p.y - 0.5 - y,
      )
    }
  }
}

///|
fn shader(paint : Paint, m : Affine) -> (Double, Double) -> Pixel {
  let inv = m.invert().unwrap_or(Affine::identity())
  match paint {
    Solid(c) => {
      let p = pixel(c)
      (_, _) => p
    }
    Linear(a, b, s, r) => {
      let d = b.sub(a)
      let n = d.dot(d)
      (x, y) => {
        ramp(s, r, if n > 0 { inv.apply(x, y).sub(a).dot(d) / n } else { 1.0 })
      }
    }
    Radial(c, r, f, s, spread) => {
      let offset = f.sub(c)
      let v = if offset.norm() >= r {
        offset.mul(r * 0.999999 / offset.norm().max(0.000001))
      } else {
        offset
      }
      let k = r * r - v.dot(v)
      (x, y) => {
        let d = inv.apply(x, y).sub(c).sub(v)
        let b = d.dot(v)
        ramp(
          s,
          spread,
          if k > 0 {
            (b + (b * b + k * d.dot(d)).sqrt()) / k
          } else {
            1.0
          },
        )
      }
    }
    Conic(c, start, s, r) =>
      (x, y) => {
        let v = inv.apply(x, y).sub(c)
        let t = (@math.atan2(v.y, v.x) - start) / (2 * Pi)
        ramp(s, r, t - t.floor())
      }
    Pattern(b, t, f) => {
      let a = m.multiply(t).invert().unwrap_or(inv)
      (x, y) => b.sample(a.apply(x, y), f, true)
    }
    Transformed(p, t) => shader(p, m.multiply(t))
  }
}

///|
fn byte(v : Double) -> Byte {
  (v + 0.5).to_int().clamp(min=0, max=255).to_byte()
}

///|
fn Bitmap::write(b : Bitmap, i : Int32, p : Pixel) -> Unit {
  b.bytes[i] = byte(p.b)
  b.bytes[i + 1] = byte(p.g)
  b.bytes[i + 2] = byte(p.r)
  b.bytes[i + 3] = byte(p.a)
}

///|
fn Bitmap::blend(b : Bitmap, i : Int32, p : Pixel, t : Double) -> Unit {
  let k = 1.0 - p.a * t / 255
  if k == 0 {
    b.write(i, p)
    return
  }
  b.bytes[i] = byte(p.b * t + k * b.bytes[i].to_int().to_double())
  b.bytes[i + 1] = byte(p.g * t + k * b.bytes[i + 1].to_int().to_double())
  b.bytes[i + 2] = byte(p.r * t + k * b.bytes[i + 2].to_int().to_double())
  b.bytes[i + 3] = byte(p.a * t + k * b.bytes[i + 3].to_int().to_double())
}

///|
/// Advance one opaque Pad span at a time so adjacent pixels share stop lookup.
fn Bitmap::gradient_row(
  dst : Bitmap,
  stops : Array[Stop],
  start : Double,
  step : Double,
  base : Int32,
  stride : Int32,
  width : Int32,
) -> Unit {
  let mut x = 0
  let mut i = 0
  while x < width {
    let t = start + step * x.to_double()
    while i < stops.length() && stops[i].offset <= t {
      i += 1
    }
    let a = stops[(i - 1).max(0)]
    let b = stops[i.min(stops.length() - 1)]
    let end = if i == stops.length() {
      width
    } else {
      safe((b.offset - start) / step)
      .ceil()
      .to_int()
      .clamp(min=x + 1, max=width)
    }
    let p = pixel(a.color)
    let q = pixel(b.color)
    let k = if b.offset > a.offset { 1.0 / (b.offset - a.offset) } else { 0.0 }
    let u = unit((t - a.offset) * k)
    let du = step * k
    let mut blue = p.b + (q.b - p.b) * u + 0.5
    let mut green = p.g + (q.g - p.g) * u + 0.5
    let mut red = p.r + (q.r - p.r) * u + 0.5
    let db = (q.b - p.b) * du
    let dg = (q.g - p.g) * du
    let dr = (q.r - p.r) * du
    let mut index = base + x * stride
    while x < end {
      dst.bytes[index] = blue.to_int().to_byte()
      dst.bytes[index + 1] = green.to_int().to_byte()
      dst.bytes[index + 2] = red.to_int().to_byte()
      dst.bytes[index + 3] = 255
      x += 1
      index += stride
      blue += db
      green += dg
      red += dr
    }
  }
}
