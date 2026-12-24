// `pack` holds, little endian: how many glyphs have a code point and how many there are, the MATH
// constants, the code points in order, where the record of each glyph begins, and the records.
// scripts/generate_math_font.py writes it.

///|
const CONSTANTS : Int32 = 35

///|
const PIECE_BITS : Int32 = 13

///|
fn byte(at : Int32) -> Int32 {
  pack[at >> PIECE_BITS][at & ((1 << PIECE_BITS) - 1)].to_int()
}

///|
fn u16(at : Int32) -> Int32 {
  byte(at) | (byte(at + 1) << 8)
}

///|
fn u24(at : Int32) -> Int32 {
  u16(at) | (byte(at + 2) << 16)
}

///|
let encoded : Int32 = u16(0)

///|
let glyph_count : Int32 = u16(2)

///|
const CODE_POINTS : Int32 = 4 + CONSTANTS * 2

///|
let offsets : Int32 = CODE_POINTS + encoded * 3

///|
let records : Int32 = offsets + glyph_count * 3

///|
/// A constant of the MATH table in em. The order is that of `CONSTANTS` in the script.
fn constant(i : Int32) -> Double {
  let v = u16(4 + i * 2)
  (if v > 32767 { v - 65536 } else { v }).to_double() / 1000
}

///|
let axis_height : Double = constant(0)

///|
let fraction_rule : Double = constant(1)

///|
/// The one for a formula of its own line follows the one for a line of text, here and below.
let numerator_up : (Double, Double) = (constant(2), constant(3))

///|
let denominator_down : (Double, Double) = (constant(4), constant(5))

///|
let numerator_gap : (Double, Double) = (constant(6), constant(7))

///|
let denominator_gap : (Double, Double) = (constant(8), constant(9))

///|
let superscript_up : Double = constant(10)

///|
let superscript_up_cramped : Double = constant(11)

///|
let superscript_bottom_min : Double = constant(12)

///|
let superscript_drop_max : Double = constant(13)

///|
let subscript_down : Double = constant(14)

///|
let subscript_top_max : Double = constant(15)

///|
let subscript_drop_min : Double = constant(16)

///|
let scripts_gap_min : Double = constant(17)

///|
let space_after_script : Double = constant(18)

///|
let upper_limit_gap : Double = constant(19)

///|
let upper_limit_rise : Double = constant(20)

///|
let lower_limit_gap : Double = constant(21)

///|
let lower_limit_drop : Double = constant(22)

///|
let radical_gap : (Double, Double) = (constant(23), constant(24))

///|
let radical_rule : Double = constant(25)

///|
let radical_kern_before : Double = constant(26)

///|
let radical_kern_after : Double = constant(27)

///|
let accent_base_height : Double = constant(28)

///|
let overbar_gap : Double = constant(29)

///|
let overbar_rule : Double = constant(30)

///|
let underbar_gap : Double = constant(31)

///|
let underbar_rule : Double = constant(32)

///|
let display_operator_height : Double = constant(33)

///|
let connector_overlap : Double = constant(34)

///|
/// The number of the glyph for a code point.
fn glyph_of(cp : Int32) -> Int32? {
  let mut lo = 0
  let mut hi = encoded
  while lo < hi {
    let mid = (lo + hi) / 2
    if u24(CODE_POINTS + mid * 3) < cp {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  if lo < encoded && u24(CODE_POINTS + lo * 3) == cp {
    Some(lo)
  } else {
    None
  }
}

///|
priv struct Reader {
  mut at : Int32
}

///|
/// A zigzag number, 7 bits a byte and the lowest first.
fn Reader::int(self : Reader) -> Int32 {
  let mut n = 0
  let mut shift = 0
  while true {
    let b = byte(self.at)
    self.at += 1
    n = n | ((b & 127) << shift)
    shift += 7
    if b < 128 {
      break
    }
  }
  (n >> 1) ^ -(n & 1)
}

///|
fn Reader::em(self : Reader) -> Double {
  self.int().to_double() / 1000
}

///|
/// A part of a delimiter that can be as long as it has to. One that `extends` repeats.
priv struct Part {
  glyph : Int32
  length : Double
  extends : Bool
}

///|
/// How a glyph grows along one axis: other glyphs and how long they are, then parts to put together.
priv struct Growth {
  sizes : Array[(Int32, Double)]
  parts : Array[Part]
}

///|
/// The metrics of a glyph in em.
priv struct Metrics {
  width : Double
  height : Double
  depth : Double
  italic : Double
  /// The x at which an accent over it is centred.
  accent : Double
  tall : Growth
  wide : Growth
  /// Where its outline begins in `pack`.
  outline : Int32
}

///|
fn Reader::growth(self : Reader) -> Growth {
  let sizes = Array::makei(self.int(), _ => (self.int(), self.em()))
  let parts = Array::makei(self.int(), _ => {
    let glyph = self.int()
    let length = self.em()
    { glyph, length, extends: self.int() == 1, }
  })
  { sizes, parts, }
}

///|
/// The glyphs that formulas have used, at most all of them.
let known : Map[Int32, Metrics] = Map([])

///|
fn metrics(glyph : Int32) -> Metrics {
  if known.get(glyph) is Some(m) {
    return m
  }
  let r : Reader = { at: records + u24(offsets + glyph * 3), }
  let width = r.em()
  let height = r.em()
  let depth = -r.em()
  let italic = r.em()
  let accent = r.em()
  let tall = r.growth()
  let wide = r.growth()
  let m = { width, height, depth, italic, accent, tall, wide, outline: r.at, }
  known[glyph] = m
  m
}

///|
/// Where the ink of the glyphs that formulas have used begins and ends, from their origin in em.
let known_ink : Map[Int32, (Double, Double)] = Map([])

///|
fn ink(glyph : Int32) -> (Double, Double) {
  known_ink.get_or_init(glyph, () => {
    let path = @vector.Path::new()
    add_outline(path, glyph, 0, 0, 1) |> ignore
    let { x, w, .. } = path.bounds(tolerance=0.001)
    (x, x + w)
  })
}

///|
/// Adds the outline of `glyph` to `path`, at `size` px per em with its origin at (`x`, `y`). The y of
/// `path` points down. Returns where the outline ends in `pack`.
fn add_outline(
  path : @vector.Path,
  glyph : Int32,
  x : Double,
  y : Double,
  size : Double,
) -> Int32 {
  let r : Reader = { at: metrics(glyph).outline, }
  let k = size / 1000
  let mut px = 0
  let mut py = 0
  let point = () => {
    px += r.int()
    py += r.int()
    (x + px.to_double() * k, y - py.to_double() * k)
  }
  for _ in 0..<r.int() {
    match r.int() {
      0 => {
        let (x, y) = point()
        path.move_to(x, y)
      }
      1 => {
        let (x, y) = point()
        path.line_to(x, y)
      }
      2 => {
        let (x1, y1) = point()
        let (x, y) = point()
        path.quad_to(x1, y1, x, y)
      }
      3 => {
        let (x1, y1) = point()
        let (x2, y2) = point()
        let (x, y) = point()
        path.cubic_to(x1, y1, x2, y2, x, y)
      }
      _ => path.close()
    }
  }
  r.at
}
