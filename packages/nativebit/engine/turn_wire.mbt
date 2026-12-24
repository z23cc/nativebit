///|
/// The sidecar entry of a turned group: `ext_kind_turn` on a `PUSH_CLIP`, whose `POP_CLIP` ends it.
///
/// What a host draws up to there is in flat pixels, and the entry's matrix puts it in the window. The
/// command holds the scissor in the window, `w1..w4` as always. In the group a `PUSH_CLIP` and the
/// rounded clip on it are in flat pixels: they start again from the entry's `clip`, count within the
/// group alone, and may lie outside the viewport. What was open around the group cuts it as well,
/// each clip where its own group is.
///
/// The matrix goes to the window also for a group in a group. Its determinant is 1. A quarter turn has
/// only 0, 1 and -1 in it and moves by whole pixels.
///
/// `nb_wire.h` holds the native hosts to the same rules.
pub let host_cap_turn : UInt32 = 512U

///|
pub let ext_kind_turn : UInt32 = 8U

///|
/// `x * xx + y * yx + tx` and `x * xy + y * yy + ty` make a window pixel of a flat one.
#derive(Eq, Debug)
pub(all) struct PacketTurn {
  xx : Float
  xy : Float
  yx : Float
  yy : Float
  tx : Float
  ty : Float
  /// The clip the group begins with, in flat pixels.
  clip : @nb.Rect
}

///|
fn SidecarEncoder::push_turn(
  self : SidecarEncoder,
  cmd_ordinal : UInt32,
  turn : PacketTurn,
) -> Unit {
  self.req_caps = self.req_caps | host_cap_turn
  self.entries.push(Turn(cmd_ordinal, turn))
}

///|
fn PacketTurn::words(self : PacketTurn) -> FixedArray[Float] {
  let { xx, xy, yx, yy, tx, ty, clip, } = self
  [xx, xy, yx, yy, tx, ty, clip.x, clip.y, clip.w, clip.h]
}

///|
/// Opens a `<g>` with the matrix of `turn`, counted from the group `around` it as SVG does.
fn write_turn_svg(
  around : PacketTurn?,
  turn : PacketTurn,
  buf : StringBuilder,
) -> Unit {
  let { xx, xy, yx, yy, tx, ty, .. } = turn
  let from = match around {
    Some(o) =>
      (x : Float, y : Float) => (x * o.yy - y * o.yx, y * o.xx - x * o.xy)
    None => (x : Float, y : Float) => (x, y)
  }
  let (ox, oy) = match around {
    Some(o) => (o.tx, o.ty)
    None => ((0.0 : Float), (0.0 : Float))
  }
  let pair = (p : (Float, Float)) => {
    write_f32_px_fixed(p.0, buf)
    buf.write_char(' ')
    write_f32_px_fixed(p.1, buf)
  }
  let large : Float = 10000.0
  buf.write_string("<g data-turn=\"1\" transform=\"translate(")
  pair(from(tx - ox, ty - oy))
  // Two digits are too few for a sine.
  buf.write_string(") scale(0.0001) matrix(")
  pair(from(xx * large, xy * large))
  buf.write_char(' ')
  pair(from(yx * large, yy * large))
  buf.write_string(" 0 0)\">")
}

///|
/// The clips open at one command of a packet: for each the kind of the entry on it, or 0.
priv struct OpenClips {
  kinds : Array[UInt32]
  mut rounded : Int32
  mut turned : Int32
}

///|
fn OpenClips::push(self : OpenClips, kind : UInt32) -> Unit {
  self.count(kind, 1)
  self.kinds.push(kind)
}

///|
/// Goes past a command that has no entry.
fn OpenClips::pass(self : OpenClips, cmd : DecodedCmd) -> Unit {
  match cmd {
    PushClip(_, _, _, _, _) => self.kinds.push(0U)
    PopClip => if self.kinds.pop() is Some(kind) { self.count(kind, -1) }
    _ => ()
  }
}

///|
fn OpenClips::count(self : OpenClips, kind : UInt32, by : Int32) -> Unit {
  if kind == ext_kind_rounded_clip {
    self.rounded += by
  } else if kind == ext_kind_turn {
    self.turned += by
  }
}

///|
/// The turn at `off`, or `None` when it breaks a rule.
fn read_turn_entry(bytes : FixedArray[Byte], off : Int32) -> PacketTurn? {
  let p = FixedArray::makei(10, i => {
    Float::reinterpret_from_uint(pkt_read_u32_le(bytes, off + 8 + i * 4))
  })
  let within = (from : Int32, to : Int32, most : Double) => {
    for i in from..<to {
      // Not a number is within nothing.
      guard p[i].to_double().abs() <= most else { return false }
    }
    true
  }
  guard within(0, 4, max_turn_stretch) &&
    within(4, 6, max_turn_shift_px) &&
    within(6, 8, max_flat_px) &&
    within(8, 10, 2.0 * max_flat_px) &&
    p[8] >= 0.0 &&
    p[9] >= 0.0 else {
    return None
  }
  let area = p[0].to_double() * p[3].to_double() -
    p[1].to_double() * p[2].to_double()
  guard area > 0.99 && area < 1.01 else { return None }
  Some({
    xx: p[0],
    xy: p[1],
    yx: p[2],
    yy: p[3],
    tx: p[4],
    ty: p[5],
    clip: @nb.Rect::new(p[6], p[7], p[8], p[9]),
  })
}
