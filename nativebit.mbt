///|
/// Packed sRGB 8-bit straight-alpha color in little-endian RGBA8 layout:
/// `R | (G << 8) | (B << 16) | (A << 24)`.
#derive(Eq, Debug)
pub(all) struct Color(UInt32)

///|
pub fn Color::rgba(r : Int32, g : Int32, b : Int32, a : Int32) -> Color {
  let cr = r.clamp(min=0, max=255).reinterpret_as_uint()
  let cg = g.clamp(min=0, max=255).reinterpret_as_uint()
  let cb = b.clamp(min=0, max=255).reinterpret_as_uint()
  let ca = a.clamp(min=0, max=255).reinterpret_as_uint()
  Color(cr | (cg << 8) | (cb << 16) | (ca << 24))
}

///|
pub fn Color::rgb(r : Int32, g : Int32, b : Int32) -> Color {
  Color::rgba(r, g, b, 255)
}

///|
pub fn Color::transparent() -> Color {
  Color(0U)
}

///|
pub fn Color::to_uint(self : Color) -> UInt32 {
  self.0
}

///|
pub fn Color::r(self : Color) -> Int32 {
  (self.0 & 0xFFU).reinterpret_as_int()
}

///|
pub fn Color::g(self : Color) -> Int32 {
  ((self.0 >> 8) & 0xFFU).reinterpret_as_int()
}

///|
pub fn Color::b(self : Color) -> Int32 {
  ((self.0 >> 16) & 0xFFU).reinterpret_as_int()
}

///|
pub fn Color::a(self : Color) -> Int32 {
  ((self.0 >> 24) & 0xFFU).reinterpret_as_int()
}

///|
/// Multiply straight alpha by linear node opacity in `[0.0, 1.0]`.
/// RGB channels stay in sRGB; alpha is linear geometric coverage.
pub fn Color::with_opacity(self : Color, opacity : Float) -> Color {
  let clamped = if opacity != opacity {
    (0.0 : Float)
  } else {
    opacity.clamp(min=0.0, max=1.0)
  }
  let scaled_a = (Float::from_int(self.a()) * clamped)
    .round()
    .to_int()
    .clamp(min=0, max=255)
  Color((self.0 & 0x00FF_FFFFU) | (scaled_a.reinterpret_as_uint() << 24))
}

///|
#derive(Eq, Debug)
pub(all) struct Size {
  w : Float
  h : Float
}

///|
pub fn Size::new(w : Float, h : Float) -> Size {
  { w, h, }
}

///|
pub fn Size::zero() -> Size {
  { w: 0.0, h: 0.0, }
}

///|
#derive(Eq, Debug)
pub(all) struct Rect {
  x : Float
  y : Float
  w : Float
  h : Float
}

///|
pub fn Rect::new(x : Float, y : Float, w : Float, h : Float) -> Rect {
  { x, y, w, h, }
}

///|
pub fn Rect::zero() -> Rect {
  { x: 0.0, y: 0.0, w: 0.0, h: 0.0, }
}

///|
pub fn Rect::is_empty(self : Rect) -> Bool {
  self.w <= 0.0 || self.h <= 0.0
}

///|
pub fn Rect::intersect(self : Rect, other : Rect) -> Rect? {
  if self.is_empty() || other.is_empty() {
    return None
  }
  let x0 = if self.x > other.x { self.x } else { other.x }
  let y0 = if self.y > other.y { self.y } else { other.y }
  let self_x1 = self.x + self.w
  let other_x1 = other.x + other.w
  let x1 = if self_x1 < other_x1 { self_x1 } else { other_x1 }
  let self_y1 = self.y + self.h
  let other_y1 = other.y + other.h
  let y1 = if self_y1 < other_y1 { self_y1 } else { other_y1 }
  let w = x1 - x0
  let h = y1 - y0
  if w <= 0.0 || h <= 0.0 {
    None
  } else {
    Some({ x: x0, y: y0, w, h, })
  }
}

///|
#derive(Eq, Debug)
pub(all) struct Corners {
  tl : Float
  tr : Float
  br : Float
  bl : Float
}

///|
pub fn Corners::zero() -> Corners {
  { tl: 0.0, tr: 0.0, br: 0.0, bl: 0.0, }
}

///|
pub fn Corners::all(radius : Float) -> Corners {
  { tl: radius, tr: radius, br: radius, bl: radius, }
}

///|
/// Replace NaN / Inf with `0.0` at layout output boundaries.
pub fn sanitize_float(v : Float) -> Float {
  let inf = Float::from_double(1.0 / 0.0)
  if v != v || v == inf || v == -inf {
    0.0
  } else {
    v
  }
}

///|
pub fn Rect::sanitize(self : Rect) -> Rect {
  {
    x: sanitize_float(self.x),
    y: sanitize_float(self.y),
    w: sanitize_float(self.w),
    h: sanitize_float(self.h),
  }
}
