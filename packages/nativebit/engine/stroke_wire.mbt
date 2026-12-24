///|
/// The `NBEX` v1 entry of a list of strokes, and its records in the table after the entries.
///
/// ```text
/// entry    kind = 7, cmd_ordinal -> DRAW_QUAD_RANGE(first, 1) of a quad with w > 0 and h > 0
///   p0     stroke_count, 1 to 65,536
///   p1     first_slot
///   p2, p3 where the strokes' origin is, in physical px (f32)
///   p4, p5 px per unit across and down (f32, above zero)
///   p6     opacity, 0 to 65,535; p7..p9 = 0
///
/// stroke   64 B, eight slots of the table of `box_fill_wire.mbt`
///   0..31  x0 y0 x1 y1 x2 y2 x3 y3 (f32): a cubic, in units
///   32     width at the start, width at the end (f32, not negative)
///   40     dash, gap, phase (f32)
///   52     colour RGBA8
///   56     ends: bit 0 a stroke before joins the start, bit 1 one after joins the end,
///          or 4 alone: both ends are round
///   60     0
/// ```
///
/// - `stop_count` of the header counts slots of 8 B, whatever they hold, so the size and the order of
///   the table are checked as they are for fills: `first_slot` is the number of slots used so far.
/// - Every number is finite and not above 1e9 in size. `dash` and `gap` are both zero, for a solid
///   line with phase zero, or both above zero with `0 <= phase <= dash + gap`. A stroke whose widths
///   differ has no dashes. Round ends are for a solid stroke of one width.
/// - A packet has at most `max_frame_strokes` strokes in all its entries. Every host can hold that
///   many, so a packet is never refused for a time because of its size.
/// - A broken entry is `UnsupportedFeature`, as for a fill, and the window sends boxes instead.
/// - Hosts draw a stroke `max(width * min(p4, p5), 1)` px wide when its widths are equal. The quad
///   says where the strokes are and is not drawn. Clips apply as to any quad.
/// - The edge of a stroke, an end that does not join and both ends of a dash are smoothed over one
///   pixel. An end that joins is cut exactly there, so the two pieces cover each pixel once.
///   A round end is half a circle as wide as the line, beyond the end of the curve.
/// - `dash`, `gap` and `phase` are lengths along the curve in units, before `p4` and `p5`. A dash
///   along an axis that is stretched is stretched with it.
/// - A flat stroke without a length covers nothing. What a stroke covers is `StrokeCut` of
///   `stroke_shape.mbt`: pieces between cuts across the curve. A side is smoothed over one pixel
///   across the piece it belongs to, and nothing is coloured more than 2 px outside the pieces.
/// - A host draws straight pieces, `n = ceil(sqrt(3 * (m + w)))` of them, 1 to 128, even in `t`, with `m` the larger of `|p0 - 2 p1 + p2|` and `|p1 - 2 p2 + p3|` in px and `w` the width in
///   px; 1 where `m < 0.01`. The curve is then at most a quarter pixel off while `m + w` is below
///   5,461 px, and `m / 21,845` px beyond.
pub let host_cap_strokes : UInt32 = 256U

///|
pub let ext_kind_strokes : UInt32 = 7U

///|
/// The most strokes one entry has. A longer list is sent as several entries.
pub let max_entry_strokes : Int32 = 65536

///|
/// The most strokes one frame has: 16 MB of them, four full entries.
pub let max_frame_strokes : Int32 = 262144

///|
let stroke_bytes : Int32 = 64

///|
let stroke_slots : Int32 = 8

///|
let stroke_joins_start : UInt32 = 1U

///|
let stroke_joins_end : UInt32 = 2U

///|
let stroke_round_ends : UInt32 = 4U

///|
fn stroke_number_ok(v : Float) -> Bool {
  // False for NaN as well.
  v >= -1.0e9 && v <= 1.0e9
}

///|
/// Where an entry puts its strokes: `x_px = x + unit * sx`.
#derive(Eq, Debug)
pub(all) struct StrokePlace {
  x : Float
  y : Float
  sx : Float
  sy : Float
  opacity_u16 : UInt32
}

///|
fn StrokePlace::is_valid(self : StrokePlace) -> Bool {
  stroke_number_ok(self.x) &&
  stroke_number_ok(self.y) &&
  stroke_number_ok(self.sx) &&
  stroke_number_ok(self.sy) &&
  self.sx > 0.0 &&
  self.sy > 0.0 &&
  self.opacity_u16 <= 0xFFFFU
}

///|
/// The records of one entry, left in the bytes they came in: they are copied as a block, so moving
/// ten thousand strokes costs no more than their bytes.
struct StrokeRun {
  bytes : FixedArray[Byte]
  /// Where the first record is, in bytes.
  at : Int32
  count : Int32
}

///|
pub impl Eq for StrokeRun with fn equal(self, other) {
  guard self.count == other.count else { return false }
  for i in 0..<(self.count * stroke_bytes) {
    guard self.bytes[self.at + i] == other.bytes[other.at + i] else {
      return false
    }
  }
  true
}

///|
pub impl Debug for StrokeRun with fn to_repr(self) {
  Debug::to_repr(self.strokes())
}

///|
pub fn StrokeRun::length(self : StrokeRun) -> Int32 {
  self.count
}

///|
/// The strokes as they are in the packet, their numbers rounded to 32 bits.
pub fn StrokeRun::strokes(self : StrokeRun) -> Array[Stroke] {
  Array::makei(self.count, i => self.stroke(i))
}

///|
fn StrokeRun::stroke(self : StrokeRun, i : Int32) -> Stroke {
  let at = self.at + i * stroke_bytes
  let f = (k : Int32) => stroke_float(self.bytes, at, k).to_double()
  {
    x0: f(0),
    y0: f(1),
    x1: f(2),
    y1: f(3),
    x2: f(4),
    y2: f(5),
    x3: f(6),
    y3: f(7),
    width: f(8),
    end_width: f(9),
    dash: f(10),
    gap: f(11),
    phase: f(12),
    round: pkt_read_u32_le(self.bytes, at + 56) == stroke_round_ends,
    color: @nb.Color(pkt_read_u32_le(self.bytes, at + 52)),
  }
}

///|
fn stroke_float(bytes : FixedArray[Byte], at : Int32, k : Int32) -> Float {
  Float::reinterpret_from_uint(pkt_read_u32_le(bytes, at + 4 * k))
}

///|
/// Whether the record at `at` keeps the rules above. The encoder asks too, so it never sends one a
/// host would refuse.
fn stroke_record_ok(bytes : FixedArray[Byte], at : Int32) -> Bool {
  for k in 0..<13 {
    guard stroke_number_ok(stroke_float(bytes, at, k)) else { return false }
  }
  let f = (k : Int32) => stroke_float(bytes, at, k)
  let solid = f(10) == 0.0 && f(11) == 0.0 && f(12) == 0.0
  let dashed = f(10) > 0.0 &&
    f(11) > 0.0 &&
    f(12) >= 0.0 &&
    f(12) <= f(10) + f(11) &&
    f(8) == f(9)
  let ends = pkt_read_u32_le(bytes, at + 56)
  f(8) >= 0.0 &&
  f(9) >= 0.0 &&
  (solid || dashed) &&
  (
    ends < stroke_round_ends ||
    (ends == stroke_round_ends && solid && f(8) == f(9))
  ) &&
  pkt_read_u32_le(bytes, at + 60) == 0U
}

///|
fn write_stroke_record(
  bytes : FixedArray[Byte],
  at : Int32,
  s : Stroke,
) -> Unit {
  let numbers = [
    s.x0,
    s.y0,
    s.x1,
    s.y1,
    s.x2,
    s.y2,
    s.x3,
    s.y3,
    s.width,
    s.end_width,
    s.dash,
    s.gap,
    s.phase,
  ]
  for k, v in numbers {
    bytes.unsafe_write_uint32_le(
      at + 4 * k,
      Float::from_double(v).reinterpret_as_uint(),
    )
  }
  bytes.unsafe_write_uint32_le(at + 52, s.color.to_uint())
  bytes.unsafe_write_uint32_le(
    at + 56,
    if s.round {
      stroke_round_ends
    } else {
      0U
    },
  )
  bytes.unsafe_write_uint32_le(at + 60, 0U)
}

///|
/// Marks the ends where two records meet with one width. Round ones lie over each other there.
fn join_stroke_records(
  bytes : FixedArray[Byte],
  before : Int32,
  after : Int32,
) -> Unit {
  let w = (at : Int32, k : Int32) => stroke_float(bytes, at, k)
  let round = (at : Int32) => {
    pkt_read_u32_le(bytes, at + 56) == stroke_round_ends
  }
  guard !round(before) &&
    !round(after) &&
    w(before, 6) == w(after, 0) &&
    w(before, 7) == w(after, 1) &&
    w(before, 9) == w(after, 8) else {
    return
  }
  bytes.unsafe_write_uint32_le(
    before + 56,
    pkt_read_u32_le(bytes, before + 56) | stroke_joins_end,
  )
  bytes.unsafe_write_uint32_le(after + 56, stroke_joins_start)
}

///|
/// Adds the strokes of the isolated quad at `cmd_ordinal`. `place` and every record are valid.
fn SidecarEncoder::push_strokes(
  self : SidecarEncoder,
  cmd_ordinal : UInt32,
  place : StrokePlace,
  run : StrokeRun,
) -> Unit {
  self.req_caps = self.req_caps | host_cap_strokes
  self.entries.push(Strokes(cmd_ordinal, place, run))
}

///|
fn write_strokes_entry(
  buf : FixedArray[Byte],
  off : Int32,
  stops_off : Int32,
  first_slot : Int32,
  place : StrokePlace,
  run : StrokeRun,
) -> Unit {
  let words = [
    run.count.reinterpret_as_uint(),
    first_slot.reinterpret_as_uint(),
    place.x.reinterpret_as_uint(),
    place.y.reinterpret_as_uint(),
    place.sx.reinterpret_as_uint(),
    place.sy.reinterpret_as_uint(),
    place.opacity_u16,
  ]
  for i, v in words {
    buf.unsafe_write_uint32_le(off + 8 + 4 * i, v)
  }
  run.bytes.blit_to(
    buf,
    len=run.count * stroke_bytes,
    src_offset=run.at,
    dst_offset=stops_off + first_slot * sidecar_stop_bytes,
  )
}

///|
/// Reads what `write_strokes_entry` wrote; `None` when it breaks a rule above. The caller has
/// checked the target and that the table holds `slot_count` slots. `room` is how many strokes the
/// frame may still have.
fn read_strokes_entry(
  bytes : FixedArray[Byte],
  off : Int32,
  stops_off : Int32,
  first_slot : UInt32,
  slot_count : UInt32,
  room : Int32,
) -> (StrokePlace, StrokeRun)? {
  let word = (i : Int32) => pkt_read_u32_le(bytes, off + 8 + 4 * i)
  let f = (i : Int32) => Float::reinterpret_from_uint(word(i))
  let n = word(0)
  let place : StrokePlace = {
    x: f(2),
    y: f(3),
    sx: f(4),
    sy: f(5),
    opacity_u16: word(6),
  }
  guard n >= 1U &&
    n <= max_entry_strokes.reinterpret_as_uint() &&
    n <= room.reinterpret_as_uint() &&
    word(1) == first_slot &&
    n * stroke_slots.reinterpret_as_uint() <= slot_count - first_slot &&
    (word(7) | word(8) | word(9)) == 0U &&
    place.is_valid() else {
    return None
  }
  let run : StrokeRun = {
    bytes,
    at: stops_off + first_slot.reinterpret_as_int() * sidecar_stop_bytes,
    count: n.reinterpret_as_int(),
  }
  for i in 0..<run.count {
    guard stroke_record_ok(bytes, run.at + i * stroke_bytes) else {
      return None
    }
  }
  Some((place, run))
}

///|
/// The strokes as paths in the units of the node. A tapered one has its two widths as attributes and
/// is drawn with their mean: SVG has no stroke that changes its width.
fn write_strokes_svg(
  place : StrokePlace,
  run : StrokeRun,
  buf : StringBuilder,
) -> Unit {
  buf.write_string(
    "<g fill=\"none\" data-strokes=\"\{run.count}\" opacity=\"\{place.opacity_u16.to_double() / 65535.0}\" transform=\"translate(\{place.x} \{place.y}) scale(\{place.sx} \{place.sy})\">",
  )
  for s in run.strokes() {
    buf.write_string(
      "<path d=\"M\{s.x0} \{s.y0}C\{s.x1} \{s.y1} \{s.x2} \{s.y2} \{s.x3} \{s.y3}\" stroke=\"",
    )
    write_color_hex(s.color, buf)
    buf.write_string("\" stroke-width=\"\{(s.width + s.end_width) * 0.5}\"")
    if s.width != s.end_width {
      buf.write_string(" data-widths=\"\{s.width} \{s.end_width}\"")
    }
    if s.dash > 0.0 {
      buf.write_string(
        " stroke-dasharray=\"\{s.dash} \{s.gap}\" stroke-dashoffset=\"\{s.phase}\"",
      )
    }
    if s.round {
      buf.write_string(" stroke-linecap=\"round\"")
    }
    buf.write_string("/>")
  }
  buf.write_string("</g>")
}
