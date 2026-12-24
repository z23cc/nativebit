///|
#derive(Eq, @debug.Debug)
pub(all) enum Mode {
  Srgb
  Wide
  Hdr
}

///|
#derive(Eq, @debug.Debug)
pub(all) enum Gamut {
  Unknown
  Srgb
  P3
}

///|
#derive(Eq, @debug.Debug)
pub(all) struct Display {
  requested : Mode
  active : Mode
  gamut : Gamut
  headroom : Float?
  potential : Float?
  white_nits : Float?
  hdr : Bool?
}

///|
fn report(requested : Mode, v : FixedArray[Float]) -> Display {
  fn value(i : Int32) -> Float? {
    if v[i] > 0 && v[i].is_finite() {
      Some(v[i])
    } else {
      None
    }
  }
  {
    requested,
    active: if v[0] == 2 {
      Hdr
    } else if v[0] == 1 {
      Wide
    } else {
      Srgb
    },
    gamut: if v[1] == 1 {
      P3
    } else if v[1] == 0 {
      Srgb
    } else {
      Unknown
    },
    headroom: value(2),
    potential: value(3),
    white_nits: value(4),
    hdr: if v[5] < 0 {
      None
    } else {
      Some(v[5] > 0)
    },
  }
}

///|
/// One binding per window, scoped to the owning scene. Probe between frames
/// even on a stationary screen, where EDR can change without a resize.
pub fn request(
  d : @signal.SceneDriver,
  sc : @signal.Scope,
  mode : () -> Mode,
) -> () -> Display {
  let state = sc.signal(report(Srgb, FixedArray::make(7, -1.0F)))
  let mut choice = Mode::Srgb
  let mut next : @signal.Timer? = None
  fn poll() {
    let values = if d.surface_host() is Some(host) && host.wide() is Some(p) {
      (p.probe)(
        match choice {
          Srgb => 0
          Wide => 1
          Hdr => 2
        },
      )
    } else {
      FixedArray::make(7, -1.0F)
    }
    if state.set_if_changed(report(choice, values)) ||
      (values.length() > 6 && values[6] > 0) {
      d.scene().mark_dirty(@engine.dirty_paint)
    }
    if next is Some(t) {
      t.start(250)
    }
  }
  next = Some(d.timer(sc, poll))
  sc.effect(() => {
    choice = mode()
    poll()
  })
  sc.on_cleanup(() => {
    if d.surface_host() is Some(host) && host.wide() is Some(p) {
      ignore((p.probe)(0))
      d.scene().mark_dirty(@engine.dirty_paint)
    }
    next = None
  })
  () => state.get()
}

///|
/// Straight extended linear sRGB. A diffuse white component is 1.
pub(all) struct LinearColor {
  r : Float
  g : Float
  b : Float
  a : Float
}

///|
pub fn LinearColor::linear(
  r : Float,
  g : Float,
  b : Float,
  alpha~ : Float = 1,
) -> LinearColor {
  { r, g, b, a: alpha, }
}

///|
fn decode(x : Float) -> Float {
  if x < 0 {
    -decode(-x)
  } else if x <= 0.04045 {
    x / 12.92
  } else {
    @math.powf((x + 0.055) / 1.055, 2.4)
  }
}

///|
pub fn LinearColor::p3(
  r : Float,
  g : Float,
  b : Float,
  alpha~ : Float = 1,
) -> LinearColor {
  let x = decode(r)
  let y = decode(g)
  let z = decode(b)
  {
    r: x + 0.22494018 * (x - y),
    g: y + 0.04205695 * (y - x),
    b: z + 0.0982736 * z - 0.01963755 * x - 0.07863605 * y,
    a: alpha,
  }
}

///|
fn half(x : Float) -> UInt16 {
  let u = x.reinterpret_as_int()
  let sign = (u >> 16) & 32768
  let mag = u & 0x7fffffff
  if !x.is_finite() {
    return 0
  }
  let bits = if mag >= 0x477fe000 {
    31743
  } else if mag < 0x38800000 {
    (x.abs() + 0.5F).reinterpret_as_int() - 0x3f000000
  } else {
    ((mag + 4095 + ((mag >> 13) & 1)) >> 13) - 114688
  }
  (sign | bits).to_uint16()
}

///|
pub struct Pixels {
  width : Int32
  height : Int32
  priv data : FixedArray[UInt16]
}

///|
pub fn Pixels::new(w : Int32, h : Int32) -> Pixels? {
  guard w > 0 && h > 0 && w.to_int64() * h.to_int64() <= 16777216 else {
    return None
  }
  Some({ width: w, height: h, data: FixedArray::make(w * h * 4, 0), })
}

///|
pub fn Pixels::set(
  self : Pixels,
  x : Int32,
  y : Int32,
  c : LinearColor,
) -> Unit {
  guard x >= 0 && y >= 0 && x < self.width && y < self.height else { return }
  let i = (y * self.width + x) * 4
  let a = c.a.clamp(min=0, max=1)
  self.data[i] = half(c.r * a)
  self.data[i + 1] = half(c.g * a)
  self.data[i + 2] = half(c.b * a)
  self.data[i + 3] = half(a)
}

///|
/// The same image may be viewed in different windows. Each scope owns its upload.
pub fn bind(
  d : @signal.SceneDriver,
  node : @signal.NodeHandle,
  image : () -> Pixels?,
) -> Unit {
  d.bind_upload(node, () => {
    let value = image()
    h => value.bind(v => v.upload(h))
  })
}

///|
fn Pixels::upload(
  v : Pixels,
  host : @signal.SurfaceHost,
) -> @engine.SurfaceSpec? {
  let key = if host.wide() is Some(p) {
    (p.upload)(v.width, v.height, v.data)
  } else {
    0UL
  }
  let surface : @engine.SurfaceRef = {
    id: key.to_uint(),
    gen: (key >> 32).to_uint(),
  }
  if surface.is_valid() {
    return Some({ surface, fit: Stretch, straight_alpha: false, })
  }
  let port = host.pixels()
  guard port.create(v.width, v.height) is Some(surface) else { return None }
  let bytes = FixedArray::make(v.data.length(), b'\x00')
  for i = 0; i < bytes.length(); i = i + 4 {
    let a = unhalf(v.data[i + 3])
    bytes[i + 3] = (a * 255 + 0.5).to_int().to_byte()
    if a > 0 {
      let r = unhalf(v.data[i]) / a
      let g = unhalf(v.data[i + 1]) / a
      let b = unhalf(v.data[i + 2]) / a
      let y = (r * 0.2126 + g * 0.7152 + b * 0.0722).max(1)
      bytes[i] = encode(b / y, a)
      bytes[i + 1] = encode(g / y, a)
      bytes[i + 2] = encode(r / y, a)
    }
  }
  if !port.upload(
      surface,
      { x: 0, y: 0, w: v.width, h: v.height, },
      bytes,
      offset=0,
      stride=v.width * 4,
    ) {
    @engine.SurfacePort::release(port, surface)
    return None
  }
  Some({ surface, fit: Stretch, straight_alpha: true, })
}

///|
fn unhalf(word : UInt16) -> Float {
  let v = word.to_int()
  let a = v & 32767
  if a < 1024 {
    Float::from_int(a) / (if v < 32768 { 16777216.0F } else { -16777216.0F })
  } else {
    Float::reinterpret_from_int(((v & 32768) << 16) | ((a << 13) + (112 << 23)))
  }
}

///|
fn encode(value : Float, a : Float) -> Byte {
  let x = value.clamp(min=0, max=1)
  let s : Float = if x <= 0.0031308 {
    12.92 * x
  } else {
    1.055 * @math.powf(x, 1.0 / 2.4) - 0.055
  }
  (s * a * 255 + 0.5).to_int().to_byte()
}

///|
pub fn fill(
  d : @signal.SceneDriver,
  node : @signal.NodeHandle,
  color : () -> LinearColor,
) -> Unit {
  let v = Pixels::new(1, 1).unwrap()
  bind(d, node, () => {
    v.set(0, 0, color())
    Some(v)
  })
}
