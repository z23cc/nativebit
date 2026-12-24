///|
/// A place or a direction.
pub(all) struct V2 {
  x : F
  y : F
}

///|
pub fn V2::new(x : F, y : F) -> V2 {
  { x, y, }
}

///|
pub impl Add for V2 with fn add(a, b) {
  { x: a.x + b.x, y: a.y + b.y, }
}

///|
pub impl Sub for V2 with fn sub(a, b) {
  { x: a.x - b.x, y: a.y - b.y, }
}

///|
pub impl Mul for V2 with fn mul(a, b) {
  { x: a.x * b.x, y: a.y * b.y, }
}

///|
pub fn V2::scale(self : V2, by : F) -> V2 {
  { x: self.x * by, y: self.y * by, }
}

///|
pub fn V2::dot(self : V2, other : V2) -> F {
  self.x * other.x + self.y * other.y
}

///|
pub fn V2::length(self : V2) -> F {
  self.dot(self).sqrt()
}

///|
/// Smooth noise from 0 to 1, a half on average, with about one bump for every whole step.
pub fn V2::noise(self : V2) -> F {
  let (cx, cy) = (self.x.floor(), self.y.floor())
  let (dx, dy) = (self.x.fract(), self.y.fract())
  let ease = (t : F) => t * t * (F(3.0) - t * 2.0)
  let (tx, ty) = (ease(dx), ease(dy))
  let (right, below) = (cx + 1.0, cy + 1.0)
  let (left_of, above) = (dx - 1.0, dy - 1.0)
  // How far the slope at a corner has come: the high and the low bits of one hash are its two sides.
  let corner = (cx : F, cy : F, dx : F, dy : F) => {
    let h = cx.hash(cy)
    (h - 0.5) * dx + ((h * 4096.0).fract() - 0.5) * dy
  }
  let top = corner(cx, cy, dx, dy).mix(corner(right, cy, left_of, dy), tx)
  let low = corner(cx, below, dx, above).mix(
    corner(right, below, left_of, above),
    tx,
  )
  (top.mix(low, ty) * 1.7 + 0.5).clamp(0.0, 1.0)
}

///|
/// `octaves` layers of noise from 0 to 1, each twice as fine and half as strong as the one before
/// and turned against it, so that no grid shows. Two to four are plenty; each takes about 70
/// operations.
pub fn V2::clouds(self : V2, octaves : Int32) -> F {
  let mut at = self
  let mut sum : F = 0.0
  let mut whole = 0.0
  let mut part = 1.0
  for _ in 0..<octaves.max(1) {
    sum = sum + at.noise() * part
    whole += part
    part *= 0.5
    at = {
      x: at.x * 1.6 + at.y * 1.2 + 17.0,
      y: at.y * 1.6 - at.x * 1.2 + 5.0,
    }
  }
  sum / whole
}

///|
/// A straight sRGB colour, 0 to 1 a channel. What an effect answers is clamped to that.
pub(all) struct V4 {
  r : F
  g : F
  b : F
  a : F
}

///|
pub fn V4::rgb(r : F, g : F, b : F) -> V4 {
  { r, g, b, a: 1.0, }
}

///|
/// A colour that never changes. One that does is an input (`Point::color`).
pub fn V4::of(color : @nb.Color) -> V4 {
  let at = (v : Int32) => F(v.to_double() / 255.0)
  { r: at(color.r()), g: at(color.g()), b: at(color.b()), a: at(color.a()), }
}

///|
pub fn V4::with_alpha(self : V4, a : F) -> V4 {
  { ..self, a, }
}

///|
pub fn V4::mix(self : V4, other : V4, t : F) -> V4 {
  {
    r: self.r.mix(other.r, t),
    g: self.g.mix(other.g, t),
    b: self.b.mix(other.b, t),
    a: self.a.mix(other.a, t),
  }
}
