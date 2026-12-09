///|
pub let frame_magic : UInt32 = 0x5046424EU

///|
pub let frame_version : UInt32 = 1U

///|
pub let frame_header_bytes : Int32 = 64

///|
pub let cmd_stride_bytes : Int32 = 32

///|
pub let quad_stride_bytes : Int32 = 64

///|
pub let flag_full_clear : UInt32 = 1U

///|
/// Maximum nested clip stack depth enforced explicitly (spec §4.2 forbids silent truncation).
pub let max_clip_depth : Int32 = 64

///|
#derive(Eq, Debug)
pub suberror PacketError {
  ClipStackOverflow(Int32)
  ClipStackUnderflow
  UnclosedClipStack(Int32)
}

///|
#derive(Eq, Debug)
pub(all) struct NbQuad {
  x : Float
  y : Float
  w : Float
  h : Float
  r_tl : Float
  r_tr : Float
  r_br : Float
  r_bl : Float
  fill : @nb.Color
  border : @nb.Color
  border_width : Float
  shadow_blur : Float
  shadow : @nb.Color
  shadow_offset_y : Float
  shadow_offset_x : Float
}

///|
fn sanitize_quad(q : NbQuad, node_opacity : Float) -> NbQuad {
  let clean_w = @nb.sanitize_float(q.w)
  let clean_h = @nb.sanitize_float(q.h)
  let clean_bw = @nb.sanitize_float(q.border_width)
  let clean_blur = @nb.sanitize_float(q.shadow_blur)
  {
    x: @nb.sanitize_float(q.x),
    y: @nb.sanitize_float(q.y),
    w: if clean_w < 0.0 {
      0.0
    } else {
      clean_w
    },
    h: if clean_h < 0.0 {
      0.0
    } else {
      clean_h
    },
    r_tl: max_f(0.0, @nb.sanitize_float(q.r_tl)),
    r_tr: max_f(0.0, @nb.sanitize_float(q.r_tr)),
    r_br: max_f(0.0, @nb.sanitize_float(q.r_br)),
    r_bl: max_f(0.0, @nb.sanitize_float(q.r_bl)),
    fill: q.fill.with_opacity(node_opacity),
    border: q.border.with_opacity(node_opacity),
    border_width: if clean_bw < 0.0 {
      0.0
    } else {
      clean_bw
    },
    shadow_blur: if clean_blur < 0.0 {
      0.0
    } else {
      clean_blur
    },
    shadow: q.shadow.with_opacity(node_opacity),
    shadow_offset_y: @nb.sanitize_float(q.shadow_offset_y),
    shadow_offset_x: @nb.sanitize_float(q.shadow_offset_x),
  }
}

///|
/// Exact 64-bit `Double` `(x0, y0, x1, y1)` paint extents for an `NbQuad` in physical pixels,
/// avoiding `Float` `x0 + (x1 - x0)` mantissa cancellation for extreme shadow offsets.
fn quad_paint_extents_px_d(q : NbQuad) -> (Double, Double, Double, Double) {
  let x = @nb.sanitize_float(q.x).to_double()
  let y = @nb.sanitize_float(q.y).to_double()
  let raw_w = @nb.sanitize_float(q.w).to_double()
  let raw_h = @nb.sanitize_float(q.h).to_double()
  let w = if raw_w < 0.0 { 0.0 } else { raw_w }
  let h = if raw_h < 0.0 { 0.0 } else { raw_h }
  if w <= 0.0 || h <= 0.0 {
    return (x, y, x, y)
  }
  let body_x0 = x - 1.0
  let body_y0 = y - 1.0
  let body_x1 = x + w + 1.0
  let body_y1 = y + h + 1.0
  if q.shadow.a() == 0 {
    return (body_x0, body_y0, body_x1, body_y1)
  }
  let blur = @nb.sanitize_float(q.shadow_blur).to_double()
  let dx = @nb.sanitize_float(q.shadow_offset_x).to_double()
  let dy = @nb.sanitize_float(q.shadow_offset_y).to_double()
  let pad : Double = if blur > 0.0 { (blur * 3.0).ceil() + 1.0 } else { 1.0 }
  let sh_x0 = x + dx - pad
  let sh_y0 = y + dy - pad
  let sh_x1 = x + w + dx + pad
  let sh_y1 = y + h + dy + pad
  let x0 = if body_x0 < sh_x0 { body_x0 } else { sh_x0 }
  let y0 = if body_y0 < sh_y0 { body_y0 } else { sh_y0 }
  let x1 = if body_x1 > sh_x1 { body_x1 } else { sh_x1 }
  let y1 = if body_y1 > sh_y1 { body_y1 } else { sh_y1 }
  (x0, y0, x1, y1)
}

///|
/// Shared CPU/GPU asymmetric bounding box for an `NbQuad` in physical pixels.
/// Never mutates the original body rect stored in `NbQuad`.
/// `shadow_blur` is Gaussian sigma (px); pad = ceil(3.0 * sigma) + 1 when sigma > 0, else 1px.
pub fn quad_paint_bounds_px(q : NbQuad) -> @nb.Rect {
  let (x0, y0, x1, y1) = quad_paint_extents_px_d(q)
  @nb.Rect::new(
    Float::from_double(x0),
    Float::from_double(y0),
    Float::from_double(x1 - x0),
    Float::from_double(y1 - y0),
  )
}

///|
/// Returns true if a quad has zero visual contribution and can be culled on CPU.
/// Exempts shadow-only quads (`shadow.a() > 0`).
pub fn quad_is_fully_transparent(q : NbQuad) -> Bool {
  q.fill.a() == 0 &&
  (q.border.a() == 0 || q.border_width <= 0.0) &&
  q.shadow.a() == 0
}

///|
#derive(Eq, Debug)
enum EncodedCmd {
  PushClip(Int32, Int32, Int32, Int32, UInt32)
  PopClip
  DrawQuadRange(UInt32, UInt32)
  DrawShape(UInt32, UInt32, UInt32, Float, Float, @nb.Color, UInt32, UInt32)
}

///|
/// Paint-order v1 binary command stream encoder (`docs/phase1-spec.md` §4.2).
/// Enforces empty clip-stack semantics (empty intersection pushes an empty entry
/// and skips draws until matching `PopClip`) and explicit stack depth/balance errors.
pub struct PacketEncoder {
  priv viewport_w_px : Int32
  priv viewport_h_px : Int32
  priv scale_factor : Float
  priv frame_id : UInt32
  priv clear_color : @nb.Color
  priv cmds : Array[EncodedCmd]
  priv quads : Array[NbQuad]
  priv clip_stack : Array[(Int32, Int32, Int32, Int32)]
  priv mut empty_clip_depth : Int32
  priv mut pending_quad_start : Int32
  priv mut pending_quad_count : Int32
}

///|
pub fn PacketEncoder::new(
  frame_id : UInt32,
  viewport_w_px : Int32,
  viewport_h_px : Int32,
  scale_factor : Float,
  clear_color : @nb.Color,
) -> PacketEncoder {
  let clean_w = if viewport_w_px < 0 { 0 } else { viewport_w_px }
  let clean_h = if viewport_h_px < 0 { 0 } else { viewport_h_px }
  let clean_scale = @nb.sanitize_float(scale_factor)
  {
    viewport_w_px: clean_w,
    viewport_h_px: clean_h,
    scale_factor: if clean_scale > 0.0 {
      clean_scale
    } else {
      1.0
    },
    frame_id,
    clear_color,
    cmds: [],
    quads: [],
    clip_stack: [],
    empty_clip_depth: 0,
    pending_quad_start: 0,
    pending_quad_count: 0,
  }
}

///|
fn PacketEncoder::flush_quad_range(self : PacketEncoder) -> Unit {
  if self.pending_quad_count > 0 {
    self.cmds.push(
      DrawQuadRange(
        self.pending_quad_start.reinterpret_as_uint(),
        self.pending_quad_count.reinterpret_as_uint(),
      ),
    )
    self.pending_quad_start = self.quads.length()
    self.pending_quad_count = 0
  }
}

///|
fn clamp_i64(v : Int64, lo : Int64, hi : Int64) -> Int64 {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
pub fn PacketEncoder::push_clip(
  self : PacketEncoder,
  x_px : Int32,
  y_px : Int32,
  w_px : Int32,
  h_px : Int32,
) -> Unit raise PacketError {
  guard self.clip_stack.length() < max_clip_depth else {
    raise ClipStackOverflow(max_clip_depth)
  }
  self.flush_quad_range()
  let vw = self.viewport_w_px.to_int64()
  let vh = self.viewport_h_px.to_int64()
  let x0_raw = x_px.to_int64()
  let y0_raw = y_px.to_int64()
  let x1_raw = if w_px <= 0 { x0_raw } else { x0_raw + w_px.to_int64() }
  let y1_raw = if h_px <= 0 { y0_raw } else { y0_raw + h_px.to_int64() }
  let mut rx0 = clamp_i64(x0_raw, 0L, vw)
  let mut ry0 = clamp_i64(y0_raw, 0L, vh)
  let mut rx1 = clamp_i64(x1_raw, 0L, vw)
  let mut ry1 = clamp_i64(y1_raw, 0L, vh)
  if self.clip_stack.length() > 0 {
    let (px, py, pw, ph) = self.clip_stack[self.clip_stack.length() - 1]
    let px0 = px.to_int64()
    let py0 = py.to_int64()
    let px1 = px0 + pw.to_int64()
    let py1 = py0 + ph.to_int64()
    if px0 > rx0 {
      rx0 = px0
    }
    if py0 > ry0 {
      ry0 = py0
    }
    if px1 < rx1 {
      rx1 = px1
    }
    if py1 < ry1 {
      ry1 = py1
    }
  }
  let rw = if rx1 > rx0 { (rx1 - rx0).to_int() } else { 0 }
  let rh = if ry1 > ry0 { (ry1 - ry0).to_int() } else { 0 }
  let ix = rx0.to_int()
  let iy = ry0.to_int()
  self.clip_stack.push((ix, iy, rw, rh))
  if rw <= 0 || rh <= 0 {
    self.empty_clip_depth = self.empty_clip_depth + 1
  }
  // Always emit PushClip (clip_idx = 0 in v1) so Push/Pop remain strictly balanced.
  self.cmds.push(PushClip(ix, iy, rw, rh, 0U))
}

///|
pub fn PacketEncoder::pop_clip(self : PacketEncoder) -> Unit raise PacketError {
  self.flush_quad_range()
  match self.clip_stack.pop() {
    Some((_, _, w, h)) => {
      if w <= 0 || h <= 0 {
        self.empty_clip_depth = self.empty_clip_depth - 1
      }
      self.cmds.push(PopClip)
    }
    None => raise ClipStackUnderflow
  }
}

///|
pub fn PacketEncoder::push_quad(
  self : PacketEncoder,
  q : NbQuad,
  node_opacity : Float,
) -> Unit {
  if self.empty_clip_depth > 0 {
    return
  }
  let scaled = sanitize_quad(q, node_opacity)
  if scaled.w <= 0.0 || scaled.h <= 0.0 || quad_is_fully_transparent(scaled) {
    return
  }
  if self.pending_quad_count == 0 {
    self.pending_quad_start = self.quads.length()
  }
  self.quads.push(scaled)
  self.pending_quad_count = self.pending_quad_count + 1
}

///|
pub fn PacketEncoder::push_shape(
  self : PacketEncoder,
  shape_id : UInt32,
  line_start : UInt32,
  line_count : UInt32,
  origin_x_px : Float,
  origin_y_px : Float,
  color : @nb.Color,
  node_opacity : Float,
) -> Unit {
  if self.empty_clip_depth > 0 || line_count == 0U {
    return
  }
  self.flush_quad_range()
  let clamped = if node_opacity != node_opacity {
    (0.0 : Float)
  } else {
    node_opacity.clamp(min=0.0, max=1.0)
  }
  let op_u16 = (clamped * (65535.0 : Float))
    .round()
    .to_int()
    .clamp(min=0, max=65535)
    .reinterpret_as_uint()
  self.cmds.push(
    DrawShape(
      shape_id,
      line_start,
      line_count,
      @nb.sanitize_float(origin_x_px),
      @nb.sanitize_float(origin_y_px),
      color,
      op_u16,
      0U,
    ),
  )
}

///|
fn write_u16_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
}

///|
/// Serialize the complete NBFP v1 packet (64B FrameHeader + 32B Opcodes + 64B NbQuads).
/// Raises `UnclosedClipStack` if any `push_clip` was not matched by `pop_clip`.
pub fn PacketEncoder::finish(
  self : PacketEncoder,
) -> FixedArray[Byte] raise PacketError {
  guard self.clip_stack.length() == 0 else {
    raise UnclosedClipStack(self.clip_stack.length())
  }
  self.flush_quad_range()
  let cmd_count = self.cmds.length()
  let quad_count = self.quads.length()
  let cmd_offset = frame_header_bytes
  let cmd_bytes = cmd_count * cmd_stride_bytes
  let quad_offset = (cmd_offset + cmd_bytes + 15) & (15).lnot()
  let total_bytes = quad_offset + quad_count * quad_stride_bytes
  let buf = FixedArray::make(total_bytes, b'\x00')

  // FrameHeader (64 bytes, Little-Endian)
  buf.unsafe_write_uint32_le(0, frame_magic)
  write_u16_le(buf, 4, frame_version)
  write_u16_le(buf, 6, flag_full_clear)
  buf.unsafe_write_uint32_le(8, self.frame_id)
  buf.unsafe_write_uint32_le(12, self.clear_color.to_uint())
  buf.unsafe_write_uint32_le(16, self.viewport_w_px.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(20, self.viewport_h_px.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(24, self.scale_factor.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(28, cmd_count.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(32, quad_count.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(36, cmd_offset.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(40, quad_offset.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(44, total_bytes.reinterpret_as_uint())
  // 48..52 aux_offset = 0, 52..56 aux_bytes = 0, 56..64 reserved = 0

  // CommandStream (32 bytes each)
  for i = 0; i < cmd_count; i = i + 1 {
    let off = cmd_offset + i * cmd_stride_bytes
    match self.cmds[i] {
      PushClip(x, y, w, h, clip_idx) => {
        buf.unsafe_write_uint32_le(off + 0, 0U)
        buf.unsafe_write_uint32_le(off + 4, x.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 8, y.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 12, w.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 16, h.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 20, clip_idx)
      }
      PopClip => buf.unsafe_write_uint32_le(off + 0, 1U)
      DrawQuadRange(first, count) => {
        buf.unsafe_write_uint32_le(off + 0, 2U)
        buf.unsafe_write_uint32_le(off + 4, first)
        buf.unsafe_write_uint32_le(off + 8, count)
      }
      DrawShape(shape_id, line_start, line_count, ox, oy, color, op_u16, flags) => {
        buf.unsafe_write_uint32_le(off + 0, 3U)
        buf.unsafe_write_uint32_le(off + 4, shape_id)
        buf.unsafe_write_uint32_le(off + 8, line_start)
        buf.unsafe_write_uint32_le(off + 12, line_count)
        buf.unsafe_write_uint32_le(off + 16, ox.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 20, oy.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 24, color.to_uint())
        write_u16_le(buf, off + 28, op_u16)
        write_u16_le(buf, off + 30, flags)
      }
    }
  }

  // QuadPayload (64 bytes each)
  for i = 0; i < quad_count; i = i + 1 {
    let q = self.quads[i]
    let off = quad_offset + i * quad_stride_bytes
    buf.unsafe_write_uint32_le(off + 0, q.x.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 4, q.y.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 8, q.w.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 12, q.h.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 16, q.r_tl.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 20, q.r_tr.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 24, q.r_br.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 28, q.r_bl.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 32, q.fill.to_uint())
    buf.unsafe_write_uint32_le(off + 36, q.border.to_uint())
    buf.unsafe_write_uint32_le(off + 40, q.border_width.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 44, q.shadow_blur.reinterpret_as_uint())
    buf.unsafe_write_uint32_le(off + 48, q.shadow.to_uint())
    buf.unsafe_write_uint32_le(
      off + 52,
      q.shadow_offset_y.reinterpret_as_uint(),
    )
    buf.unsafe_write_uint32_le(
      off + 56,
      q.shadow_offset_x.reinterpret_as_uint(),
    )
    buf.unsafe_write_uint32_le(off + 60, 0U)
  }
  buf
}
