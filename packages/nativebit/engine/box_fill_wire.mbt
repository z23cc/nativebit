///|
/// The `NBEX` v1 entry of a box fill, and the stop table that follows the entries.
///
/// ```text
/// header   32 B   reserved@28 = stop_count, 0 unless required_caps has host_cap_box_fill or
///                 host_cap_strokes, whose records are in the same table (`stroke_wire.mbt`)
/// entries  48 B each, one per command as before
/// stops     8 B each: offset f32, colour RGBA8
///
/// entry    kind = 4, cmd_ordinal -> DRAW_QUAD_RANGE(first, 1) of a quad with w > 0 and h > 0
///   p0     shape (0 linear, 1 radial, 2 conic, 3 stripes) | stop_count << 8
///   p1     first_stop
///   p2..p6 f0..f4 (f32)
///   p7     0 the body of the quad, 1 its border; p8 and p9 = 0
/// ```
///
/// With host_cap_ink_fill in required_caps, `cmd_ordinal` may also name a DRAW_SHAPE, with p7 = 0,
/// and p7 may be 1. Without that bit both are refused, as by a host from before it.
///
/// - total_bytes = 32 + 48 * entry_count + 8 * stop_count. A sidecar without a fill has the bytes
///   it always had, and a decoder that knows fills reads it the same.
/// - The entries use the table in order and use it up: `first_stop` is the number of stops used
///   so far, and after the last entry that is `stop_count`. No entry can point outside it.
/// - An entry has 2 to 8 stops. Offsets are finite and never fall. Stripes have exactly 2, at 0 and
///   1: what lies between the lines and the lines. Numbers a shape does not use are zero.
/// - A fill that breaks a rule is `UnsupportedFeature`, not `Retry`: the bytes would be sent again
///   for ever. The window sends the flat box instead.
/// - With `p` the distance of a pixel centre from the centre of the quad, or from the origin of the
///   DRAW_SHAPE, in physical px, `t` is
///   - linear:  `f0 + p.x * f1 + p.y * f2`, with `f1` or `f2` not zero
///   - radial:  `f0 + length((p - (f1, f2)) * (f3, f4))`, with `f3` and `f4` above zero
///   - conic:   `fract(f0 + turn(p - (f1, f2)))`, where `turn` is 0 at the top, clockwise
///   - stripes: the share of `[u - 0.5, u + 0.5]` inside the lines `[k * f2, k * f2 + f1]`, with
///              `u = f0 + (p.x + p.y) / sqrt(2)` and `0 < f1 <= f2`
/// - The colour at `t` is the premultiplied sRGB interpolation of the stops around it, the last
///   stop at or before `t` winning where several share an offset, and the end colours beyond them.
///   It takes the place of the quad's fill or border colour, and the flat colour and the opacity
///   are in the stops already. On a DRAW_SHAPE it takes the place of the command's colour for
///   every glyph that is not in colour and not in a run with a colour of its own; the command's
///   opacity still applies.
///
/// Hosts do no CSS geometry of their own, so they cannot disagree about it. The angle of a pixel
/// exactly at the centre of a conic is undefined: any colour of the gradient is right there.
pub let host_cap_box_fill : UInt32 = 8U

///|
/// Fills over borders and text. Never set without `host_cap_box_fill`.
pub let host_cap_ink_fill : UInt32 = 16U

///|
let fill_place_border : UInt32 = 1U

///|
pub let ext_kind_fill_quad : UInt32 = 4U

///|
pub let sidecar_stop_bytes : Int32 = 8

///|
/// Which `t` a pixel gets: the numbers `f0..` of the wire, in order.
#derive(Eq, Debug)
pub(all) enum FillShape {
  Linear(Float, Float, Float)
  Radial(Float, Float, Float, Float, Float)
  Conic(Float, Float, Float)
  Stripes(Float, Float, Float)
}

///|
fn FillShape::numbers(self : FillShape) -> (UInt32, FixedArray[Float]) {
  match self {
    Linear(a, b, c) => (fill_linear, [a, b, c, 0.0, 0.0])
    Radial(a, b, c, d, e) => (fill_radial, [a, b, c, d, e])
    Conic(a, b, c) => (fill_conic, [a, b, c, 0.0, 0.0])
    Stripes(a, b, c) => (fill_stripes, [a, b, c, 0.0, 0.0])
  }
}

///|
fn FillShape::is_valid(self : FillShape) -> Bool {
  self.numbers().1.all(is_finite_f32) &&
  (match self {
    Linear(_, x, y) => x != 0.0 || y != 0.0
    Radial(_, _, _, x, y) => x > 0.0 && y > 0.0
    Conic(_, _, _) => true
    Stripes(_, width, period) => width > 0.0 && width <= period
  })
}

///|
/// Adds the fill of the command at `cmd_ordinal`: an isolated quad, or a `DrawShape` when `place`
/// is `fill_text`. `shape` is valid and `stops` are two to eight in order. They are copied, so
/// nothing outside can change them before `finish`.
fn SidecarEncoder::push_fill(
  self : SidecarEncoder,
  place : UInt32,
  cmd_ordinal : UInt32,
  shape : FillShape,
  stops : Array[(Float, @nb.Color)],
) -> Unit {
  self.req_caps = self.req_caps | fill_caps(place)
  let stops = stops.copy()
  self.entries.push(
    if place == fill_text {
      FillText(cmd_ordinal, shape, stops)
    } else if place == fill_border {
      FillBorder(cmd_ordinal, shape, stops)
    } else {
      FillQuad(cmd_ordinal, shape, stops)
    },
  )
}

///|
/// What a host needs to draw a fill at `place`: 0, `fill_border` or `fill_text`.
fn fill_caps(place : UInt32) -> UInt32 {
  if place == 0U {
    host_cap_box_fill
  } else {
    host_cap_box_fill | host_cap_ink_fill
  }
}

///|
/// Writes the words of an entry after its ordinal and kind, and its stops from `first_stop` on.
fn write_fill_entry(
  buf : FixedArray[Byte],
  off : Int32,
  stops_off : Int32,
  first_stop : Int32,
  shape : FillShape,
  stops : Array[(Float, @nb.Color)],
) -> Unit {
  let (tag, numbers) = shape.numbers()
  let n = stops.length()
  buf.unsafe_write_uint32_le(off + 8, tag | (n.reinterpret_as_uint() << 8))
  buf.unsafe_write_uint32_le(off + 12, first_stop.reinterpret_as_uint())
  for i, v in numbers {
    buf.unsafe_write_uint32_le(off + 16 + 4 * i, v.reinterpret_as_uint())
  }
  for i, stop in stops {
    let at = stops_off + (first_stop + i) * sidecar_stop_bytes
    buf.unsafe_write_uint32_le(at, stop.0.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(at + 4, stop.1.to_uint())
  }
}

///|
/// Reads what `write_fill_entry` wrote; `None` when it breaks a rule above. The caller has
/// checked the target and p7, and that the table holds `stop_count` stops.
fn read_fill_entry(
  bytes : FixedArray[Byte],
  off : Int32,
  stops_off : Int32,
  first_stop : UInt32,
  stop_count : UInt32,
) -> (FillShape, Array[(Float, @nb.Color)])? {
  let word = (i : Int32) => pkt_read_u32_le(bytes, off + 8 + 4 * i)
  let head = word(0)
  let n = head >> 8
  guard n >= 2U &&
    n <= max_fill_stops.reinterpret_as_uint() &&
    word(1) == first_stop &&
    n <= stop_count - first_stop &&
    (word(8) | word(9)) == 0U else {
    return None
  }
  let f = (i : Int32) => Float::reinterpret_from_uint(word(2 + i))
  let tag = head & 0xFFU
  let shape : FillShape = if tag == fill_radial {
    Radial(f(0), f(1), f(2), f(3), f(4))
  } else {
    guard (word(5) | word(6)) == 0U else { return None }
    if tag == fill_linear {
      Linear(f(0), f(1), f(2))
    } else if tag == fill_conic {
      Conic(f(0), f(1), f(2))
    } else if tag == fill_stripes && n == 2U {
      Stripes(f(0), f(1), f(2))
    } else {
      return None
    }
  }
  guard shape.is_valid() else { return None }
  let stops : Array[(Float, @nb.Color)] = []
  for i in 0..<n.reinterpret_as_int() {
    let at = stops_off +
      (first_stop.reinterpret_as_int() + i) * sidecar_stop_bytes
    let offset = Float::reinterpret_from_uint(pkt_read_u32_le(bytes, at))
    guard is_finite_f32(offset) &&
      (i == 0 || offset >= stops[i - 1].0) &&
      (tag != fill_stripes || offset == Float::from_int(i)) else {
      return None
    }
    stops.push((offset, @nb.Color(pkt_read_u32_le(bytes, at + 4))))
  }
  Some((shape, stops))
}

///|
/// Opens the group around a flat box or text with its fill as attributes: SVG has no conic
/// gradient and interpolates straight alpha, so an export states the fill instead of drawing one
/// that differs. `place` names what it lies over when that is not `bg`.
fn write_fill_svg_group(
  shape : FillShape,
  stops : Array[(Float, @nb.Color)],
  buf : StringBuilder,
  place? : String,
) -> Unit {
  buf.write_string("<g")
  if place is Some(name) {
    buf.write_string(" data-fill-place=\"\{name}\"")
  }
  let (tag, numbers) = shape.numbers()
  let names = ["linear", "radial", "conic", "stripes"]
  buf.write_string(
    " data-fill=\"\{names[tag.reinterpret_as_int()]}\" data-fill-bits=\"",
  )
  for i, v in numbers {
    if i > 0 {
      buf.write_char(',')
    }
    write_u32_hex8(v.reinterpret_as_uint(), buf)
  }
  buf.write_string("\" data-stops=\"")
  for i, stop in stops {
    if i > 0 {
      buf.write_char(',')
    }
    write_u32_hex8(stop.0.reinterpret_as_uint(), buf)
    buf.write_char(':')
    write_color_hex(stop.1, buf)
  }
  buf.write_string("\">")
}
