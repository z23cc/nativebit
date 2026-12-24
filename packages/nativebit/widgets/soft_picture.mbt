///|
/// A colour of a `Mesh` and where it lies in the box: `(0, 0)` is the top left
/// corner, `(1, 1)` the bottom right one. A point may lie outside.
#derive(Eq, Debug)
pub(all) struct MeshPoint {
  x : Float
  y : Float
  color : @nb.Color
}

///|
/// A picture without edges, for `Ui::soft_picture`. The same values make the
/// same picture on every host and in every run.
#derive(Eq, Debug)
pub(all) enum SoftPicture {
  /// Each colour is strongest at its point and runs into the others. Cost grows
  /// with the number of points: 3 to 6 are usual.
  Mesh(Array[MeshPoint])
  /// Clouds that run through `colors` in order. `scale` is how many fit along
  /// the longer side, from 1 to 8; `seed` picks another picture of the kind.
  Noise(Array[@nb.Color], scale~ : Float, seed~ : UInt32)
}

///|
/// Pixels along each side of a soft picture; the window stretches them. There
/// is nothing finer in it to lose.
let soft_side : Int32 = 64

///|
/// Clouds the noise passes through in one loop.
let soft_noise_turn : Int32 = 4

///|
/// A box with a soft picture behind its children. `picture` is a tracked read,
/// so its colours follow the theme.
///
/// The picture is still by default. With `loop_ms` it drifts, and is back where
/// it was after that long. A moving picture is redrawn up to 30 times a second
/// for as long as the window shows any of it, and in a browser the page over it
/// is drawn again with it: keep it to one or two per window, no larger than
/// needed. Under reduced motion, and in a snapshot, it is the still one. A
/// picture of one colour never moves.
///
/// A window that takes no surfaces shows the mean of the colours. The picture
/// says nothing to assistive technology.
pub fn Ui::soft_picture(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  picture : (Palette) -> SoftPicture,
  loop_ms~ : UInt64 = 0UL,
  radius~ : Float = 0.0,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key, layout~)
  // A copy: the caller may write into its array later, and the memo compares.
  let shown = sc.memo(() => picture(self.palette.get()).copy())
  let moves = sc.memo(() => !shown.get().is_flat())
  let radius = @nb.sanitize_float(radius).max(0.0)
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: shown.get().mean(),
      radius: @nb.Corners::all(radius),
    })
  })
  let pixels = @engine.PixelBuffer::new(soft_side, soft_side).unwrap()
  self.driver.bind_canvas(
    node,
    size => {
      let aspect = size.width_px().to_double() / size.height_px().to_double()
      shown.get().draw(pixels.pixels, size.phase(), aspect)
      pixels
    },
    loop_ms~,
    moves=() => moves.get(),
    own_size=true,
  )
  node
}

///|
/// A box with `tile` over and over behind its children, from the top left. One
/// pixel of the tile is one of the screen, so it stays sharp and gets finer
/// with the density of the display. `tile` is a tracked read that also runs
/// when the size of the box changes: make the pixels outside where they do not
/// depend on the palette.
///
/// A window that cannot repeat a surface shows no pattern. The pattern says
/// nothing to assistive technology.
pub fn Ui::tiled(
  self : Ui,
  sc : @signal.Scope,
  parent : @signal.NodeHandle,
  tile : (Palette) -> @engine.PixelBuffer,
  radius~ : Float = 0.0,
  key~ : UInt64 = 0UL,
  layout~ : @engine.LayoutStyle = @engine.LayoutStyle::default(),
) -> @signal.NodeHandle {
  let node = self.add_box(sc, parent, key, layout~)
  let radius = @nb.sanitize_float(radius).max(0.0)
  if radius > 0.0 {
    node.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        radius: @nb.Corners::all(radius),
      })
    })
  }
  self.driver.bind_canvas(
    node,
    _ => tile(self.palette.get()),
    fit=Tile,
    own_size=true,
  )
  node
}

///|
/// Pixels along each side of the grain. The eye finds no repeat in a pattern
/// this fine.
let grain_side : Int32 = 128

///|
/// Fine film grain for `Ui::tiled`: every pixel is black or grey, up to
/// `amount` opaque. A little of it, 0.03 to 0.1, hides the bands of a slow
/// gradient. The same `seed` gives the same grain on every host.
pub fn grain(
  amount~ : Float = 0.06,
  seed~ : UInt32 = 1U,
) -> @engine.PixelBuffer {
  let tile = @engine.PixelBuffer::new(grain_side, grain_side).unwrap()
  let most = 255.0 *
    @nb.sanitize_float(amount).to_double().clamp(min=0.0, max=1.0)
  let mut s = seed
  for i in 0..<(grain_side * grain_side) {
    s = s * 1664525U + 1013904223U
    // The low bits of such a generator repeat early. Two bytes of it add up to
    // more small steps than large ones.
    let v = ((s >> 24) + ((s >> 16) & 255U)).to_double() / 255.0 - 1.0
    let a = soft_byte(most * v.abs())
    // Not white: the desktop hosts blend in linear light, where a trace of white
    // glares on a dark ground.
    let ink = if v > 0.0 { soft_byte(a.to_double() / 2.0) } else { b'\x00' }
    tile.pixels[4 * i] = ink
    tile.pixels[4 * i + 1] = ink
    tile.pixels[4 * i + 2] = ink
    tile.pixels[4 * i + 3] = a
  }
  tile
}

///|
fn SoftPicture::colors(self : SoftPicture) -> Array[@nb.Color] {
  match self {
    Mesh(points) => points.map(p => p.color)
    Noise(colors, ..) => colors
  }
}

///|
fn SoftPicture::copy(self : SoftPicture) -> SoftPicture {
  match self {
    Mesh(points) => Mesh(points.copy())
    Noise(colors, scale~, seed~) => Noise(colors.copy(), scale~, seed~)
  }
}

///|
/// Whether every pixel is the same, now and at any phase.
fn SoftPicture::is_flat(self : SoftPicture) -> Bool {
  let ramp = soft_channels(self.colors())
  for i in 4..<ramp.length() {
    if ramp[i] != ramp[i - 4] {
      return false
    }
  }
  true
}

///|
/// The flat colour under the picture. One with transparent parts gets none, or
/// it would show through them.
fn SoftPicture::mean(self : SoftPicture) -> @nb.Color {
  let colors = self.colors()
  let n = colors.length()
  guard n > 0 && colors.iter().all(c => c.a() == 255) else {
    return @nb.Color::transparent()
  }
  let sum = (part : (@nb.Color) -> Int32) => {
    colors.iter().fold(init=0, (s, c) => s + part(c)) / n
  }
  @nb.Color::rgb(sum(c => c.r()), sum(c => c.g()), sum(c => c.b()))
}

///|
/// Fills `out`, `soft_side` pixels square, premultiplied BGRA8.
fn SoftPicture::draw(
  self : SoftPicture,
  out : FixedArray[Byte],
  phase : Double,
  aspect : Double,
) -> Unit {
  let ramp = soft_channels(self.colors())
  match self {
    _ if ramp.is_empty() => out.fill(b'\x00')
    Mesh(points) => draw_mesh(out, drift(points, phase), ramp)
    Noise(_, scale~, seed~) =>
      draw_noise(out, ramp, scale.to_double(), seed, phase, aspect)
  }
}

///|
/// Premultiplied blue, green, red and alpha of each colour, from 0 to 255.
fn soft_channels(colors : Array[@nb.Color]) -> FixedArray[Double] {
  FixedArray::makei(colors.length() * 4, i => {
    let c = colors[i / 4]
    let a = c.a().to_double()
    match i % 4 {
      0 => c.b().to_double() * a / 255.0
      1 => c.g().to_double() * a / 255.0
      2 => c.r().to_double() * a / 255.0
      _ => a
    }
  })
}

///|
/// Where the points are at `phase`, `x` and `y` in turn. Each runs around a
/// circle of its own that starts where the picture has it.
fn drift(points : Array[MeshPoint], phase : Double) -> FixedArray[Double] {
  let turn = 2.0 * @math.PI
  FixedArray::makei(points.length() * 2, i => {
    let k = i / 2
    let start = turn * 0.618034 * k.to_double()
    let now = start + turn * phase
    if i % 2 == 0 {
      @nb.sanitize_float(points[k].x).to_double() +
      0.08 * (@math.sin(now) - @math.sin(start))
    } else {
      @nb.sanitize_float(points[k].y).to_double() +
      0.08 * (@math.cos(now) - @math.cos(start))
    }
  })
}

///|
fn soft_byte(v : Double) -> Byte {
  (v + 0.5).to_int().to_byte()
}

///|
fn draw_mesh(
  out : FixedArray[Byte],
  at : FixedArray[Double],
  ramp : FixedArray[Double],
) -> Unit {
  let count = at.length() / 2
  let step = 1.0 / soft_side.to_double()
  let mut o = 0
  for j in 0..<soft_side {
    let v = (j.to_double() + 0.5) * step
    for i in 0..<soft_side {
      let u = (i.to_double() + 0.5) * step
      let mut b = 0.0
      let mut g = 0.0
      let mut r = 0.0
      let mut a = 0.0
      let mut sum = 0.0
      for k in 0..<count {
        let dx = u - at[2 * k]
        let dy = v - at[2 * k + 1]
        let d = dx * dx + dy * dy + 0.03
        let w = 1.0 / (d * d)
        b += ramp[4 * k] * w
        g += ramp[4 * k + 1] * w
        r += ramp[4 * k + 2] * w
        a += ramp[4 * k + 3] * w
        sum += w
      }
      let n = 1.0 / sum
      out[o] = soft_byte(b * n)
      out[o + 1] = soft_byte(g * n)
      out[o + 2] = soft_byte(r * n)
      out[o + 3] = soft_byte(a * n)
      o += 4
    }
  }
}

///|
/// Two octaves of gradient noise. The loop is a walk through its third
/// dimension, which repeats after `soft_noise_turn`.
fn draw_noise(
  out : FixedArray[Byte],
  ramp : FixedArray[Double],
  scale : Double,
  seed : UInt32,
  phase : Double,
  aspect : Double,
) -> Unit {
  let table = noise_table(seed)
  let scale = if scale > 1.0 { scale.min(8.0) } else { 1.0 }
  let step = scale / soft_side.to_double()
  let (step_x, step_y) = if aspect > 1.0 {
    (step, step / aspect)
  } else {
    (step * aspect, step)
  }
  let last = ramp.length() / 4 - 1
  let z = phase * soft_noise_turn.to_double()
  let mut o = 0
  for j in 0..<soft_side {
    let y = (j.to_double() + 0.5) * step_y
    for i in 0..<soft_side {
      let x = (i.to_double() + 0.5) * step_x
      let n = noise(table, x, y, z, soft_noise_turn) +
        0.5 * noise(table, 2.0 * x, 2.0 * y, 2.0 * z, 2 * soft_noise_turn)
      let c = (0.5 + 0.45 * n).clamp(min=0.0, max=1.0) * last.to_double()
      let k = c.to_int().min((last - 1).max(0))
      let f = c - k.to_double()
      let from = 4 * k
      let to = 4 * (k + 1).min(last)
      for ch in 0..<4 {
        let a = ramp[from + ch]
        out[o + ch] = soft_byte(a + f * (ramp[to + ch] - a))
      }
      o += 4
    }
  }
}

///|
/// 0 to 255 in an order of the seed's own, twice over.
fn noise_table(seed : UInt32) -> FixedArray[Int32] {
  let table = FixedArray::makei(512, i => i & 255)
  let mut s = seed
  for i = 255; i > 0; i = i - 1 {
    s = s * 1664525U + 1013904223U
    let j = ((s >> 8) % (i + 1).reinterpret_as_uint()).reinterpret_as_int()
    let t = table[i]
    table[i] = table[j]
    table[j] = t
  }
  for i in 0..<256 {
    table[i + 256] = table[i]
  }
  table
}

///|
/// Gradient noise after Perlin (2002), about -1 to 1. It repeats after `turn`
/// in `z`.
fn noise(
  table : FixedArray[Int32],
  x : Double,
  y : Double,
  z : Double,
  turn : Int32,
) -> Double {
  let (x0, y0, z0) = (x.floor(), y.floor(), z.floor())
  let (x, y, z) = (x - x0, y - y0, z - z0)
  let (cx, cy) = (x0.to_int() & 255, y0.to_int() & 255)
  let near = z0.to_int() % turn
  let far = (near + 1) % turn
  let fade = (t : Double) => t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
  let mix = (a : Double, b : Double, t : Double) => a + t * (b - a)
  let (u, v) = (fade(x), fade(y))
  let a = table[cx] + cy
  let b = table[cx + 1] + cy
  let layer = (cz : Int32, z : Double) => {
    let corner = (row : Int32, x : Double, y : Double) => {
      noise_slope(table[table[row] + cz], x, y, z)
    }
    mix(
      mix(corner(a, x, y), corner(b, x - 1.0, y), u),
      mix(corner(a + 1, x, y - 1.0), corner(b + 1, x - 1.0, y - 1.0), u),
      v,
    )
  }
  mix(layer(near, z), layer(far, z - 1.0), fade(z))
}

///|
/// The slope of one of the twelve directions to the edges of a cube.
fn noise_slope(hash : Int32, x : Double, y : Double, z : Double) -> Double {
  let u = if (hash & 8) == 0 { x } else { y }
  let v = if (hash & 12) == 0 { y } else if (hash & 13) == 12 { x } else { z }
  (if (hash & 1) == 0 { u } else { -u }) +
  (if (hash & 2) == 0 { v } else { -v })
}
