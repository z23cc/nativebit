///|
/// Does one operation as a GPU does it, in `Float`.
fn Code::run(self : Code, a : Float, b : Float, c : Float) -> Float {
  let by = (f : (Double) -> Double) => Float::from_double(f(a.to_double()))
  let v = match self {
    Add => a + b
    Sub => a - b
    Mul => a * b
    Div => a / b
    Quot =>
      if b.abs() < 1.0e-12 {
        0.0
      } else {
        (a / b).clamp(min=-1.0e12, max=1.0e12)
      }
    Min => if b < a { b } else { a }
    Max => if a < b { b } else { a }
    Floor => by(v => v.floor())
    Fract => a - by(v => v.floor())
    Abs => a.abs()
    Sqrt => by(v => v.sqrt())
    Sin => by(@math.sin)
    Cos => by(@math.cos)
    Exp => by(@math.exp)
    Log => by(@math.ln)
    Atan2 =>
      if a != 0.0 {
        Float::from_double(@math.atan2(a.to_double(), b.to_double()))
      } else if b < 0.0 {
        3.1415927
      } else {
        0.0
      }
    Below => if a < b { 1.0 } else { 0.0 }
    Pick => if a != 0.0 { b } else { c }
    Hash => hash(a, b)
    Input | Sample(_, _) => a
  }
  // A GPU takes a subnormal number for 0.
  if v.abs() < 1.1754944e-38 {
    0.0
  } else {
    v
  }
}

///|
/// `v`, the answer to `a` and `b`, off by as much as another host may be: `way` is from -1 to 1.
fn Code::nudge(
  self : Code,
  a : Float,
  b : Float,
  v : Float,
  way : Float,
) -> Float {
  let (a, b) = (a.to_double(), b.to_double())
  let (share, bit) : (Float, Float) = match self {
    // What a `Float` can hold is the same everywhere.
    Add if a + b == v.to_double() => (0.0, 0.0)
    Sub if a - b == v.to_double() => (0.0, 0.0)
    Mul if a * b == v.to_double() => (0.0, 0.0)
    Add | Sub | Mul => (1.2e-7, 0.0)
    Div | Quot | Sqrt => (3.0e-7, 0.0)
    Exp => (1.0e-6, 0.0)
    // The 2^-11 of Vulkan. SwiftShader, which headless browsers draw with, takes half of it.
    Sin | Cos => (0.0, 4.9e-4)
    Log | Atan2 => (1.0e-6, 5.0e-7)
    _ => (0.0, 0.0)
  }
  let v = v + (v.abs() * share + bit) * way
  match self {
    Quot => v.clamp(min=-1.0e12, max=1.0e12)
    Sin | Cos => v.clamp(min=-1.0, max=1.0)
    _ => v
  }
}

///|
/// `source_head` says the same to the GPU.
fn hash(a : Float, b : Float) -> Float {
  let whole = (v : Float) => {
    v
    .to_double()
    .clamp(min=-1.0e9, max=1.0e9)
    .floor()
    .to_int()
    .reinterpret_as_uint()
  }
  let mut h = (whole(a) * 0x9E3779B1U) ^ (whole(b) * 0x85EBCA77U)
  h = (h ^ (h >> 15)) * 0x2C1B3C6DU
  h = (h ^ (h >> 12)) * 0x297A2D39U
  h = h ^ (h >> 15)
  Float::from_double((h >> 8).to_double() / 16777216.0)
}

///|
/// The picture of an effect without a GPU, for tests: straight RGBA8, empty for one with an
/// `error`. `block` is that of `Effect::block`. A pixel takes microseconds here.
///
/// With a `nudge` above 0 it is that of a host which rounds as badly as one may, another way for
/// each `nudge`.
pub fn Effect::pixels(
  self : Effect,
  block : FixedArray[Float],
  nudge~ : Int32 = 0,
  progress~ : Float = 1,
  images~ : Map[PictureInput, FixedArray[Byte]] = Map([]),
) -> FixedArray[Byte] {
  guard self.error is None else { return [] }
  let count = block[0].to_int() * block[1].to_int()
  let pixels = FixedArray::make(count * 4, b'\x00')
  for i in 0..<count {
    let nudge = if nudge == 0 { 0 } else { nudge + i }
    self
    .color(self.values(block, i, nudge, progress~, images~))
    .blit_to(pixels, len=4, dst_offset=4 * i)
  }
  pixels
}

///|
/// The operation at whose edge pixel `i` sits, row by row: rounding alone takes `floor`, `below` or
/// `hash` to another answer there, and the pixel with it. Hosts need not agree on such a one.
pub fn Effect::edge(
  self : Effect,
  block : FixedArray[Float],
  i : Int32,
) -> String? {
  let here = self.values(block, i, 0)
  let pixel = self.color(here)
  for nudge in 1..<64 {
    let there = self.values(block, i, nudge)
    let moved = self.color(there)
    if (0).until(4).any(c => (moved[c].to_int() - pixel[c].to_int()).abs() > 2) {
      for at, op in self.ops {
        if op.code.jump(here[at], there[at]) is Some(name) {
          return Some(name)
        }
      }
    }
  }
  None
}

///|
/// The name of an operation that got from `a` to `b` over an edge of its own.
fn Code::jump(self : Code, a : Float, b : Float) -> String? {
  let apart = (a - b).abs()
  match self {
    Floor if apart > 0.0 => Some("floor")
    Fract if apart > 0.5 => Some("fract")
    Below if apart > 0.0 => Some("below")
    Hash if apart > 0.0 => Some("hash")
    Atan2 if apart > 3.0 => Some("atan2")
    Quot if apart > a.abs() * 0.01 => Some("division by 0")
    Log if apart > 0.01 => Some("ln of 0")
    _ => None
  }
}

///|
/// The answers of all operations at pixel `i`.
fn Effect::values(
  self : Effect,
  block : FixedArray[Float],
  i : Int32,
  nudge : Int32,
  progress~ : Float = 1,
  images~ : Map[PictureInput, FixedArray[Byte]] = Map([]),
) -> FixedArray[Float] {
  let width = block[0].to_int()
  let x = (Float::from_int(i % width) + 0.5) / block[0]
  let y = (Float::from_int(i / width) + 0.5) / block[1]
  let values : FixedArray[Float] = FixedArray::make(self.ops.length(), 0.0)
  let of = (v : F) => self.value(values, v)
  for at, op in self.ops {
    if op.code is Input {
      values[at] = match op.a.0.to_int() {
        -1 => x
        -2 => y
        -3 => progress
        k => block[k]
      }
      continue
    }
    let (a, b) = (of(op.a), of(op.b))
    if op.code is Sample(s, k) {
      if k == 0 {
        let image = match s {
          To | Content | From if !images.contains(s) =>
            if images.contains(To) {
              images.get(To)
            } else {
              images.get(Content)
            }
          _ => images.get(s)
        }
        let rgba = sample_rgba(image, width, block[1].to_int(), a, b)
        for j in 0..<4 {
          values[at + j] = rgba[j]
        }
      }
      continue
    }
    let v = op.code.run(a, b, of(op.c))
    values[at] = if nudge == 0 {
      v
    } else {
      let way = hash(Float::from_int(at), Float::from_int(nudge))
      op.code.nudge(a, b, v, way * 2.0 - 1.0)
    }
    let v = values[at].to_double()
    guard v >= op.low && v <= op.high else {
      abort("v\{at} is \{v}, not from \{op.low} to \{op.high}")
    }
  }
  values
}

///|
fn Effect::value(self : Effect, values : FixedArray[Float], v : F) -> Float {
  if v.is_node() {
    values[v.place(self.base)]
  } else {
    Float::from_double(v.0)
  }
}

///|
fn Effect::color(self : Effect, values : FixedArray[Float]) -> FixedArray[Byte] {
  let { r, g, b, a, } = self.out
  let out : FixedArray[F] = [r, g, b, a]
  out.map(v => {
    let v = self.value(values, v).to_double().clamp(min=0.0, max=1.0)
    (v * 255.0).round().to_int().to_byte()
  })
}
