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
  {
    x: @nb.sanitize_float(q.x),
    y: @nb.sanitize_float(q.y),
    w: max_f(0.0, @nb.sanitize_float(q.w)),
    h: max_f(0.0, @nb.sanitize_float(q.h)),
    r_tl: max_f(0.0, @nb.sanitize_float(q.r_tl)),
    r_tr: max_f(0.0, @nb.sanitize_float(q.r_tr)),
    r_br: max_f(0.0, @nb.sanitize_float(q.r_br)),
    r_bl: max_f(0.0, @nb.sanitize_float(q.r_bl)),
    fill: q.fill.with_opacity(node_opacity),
    border: q.border.with_opacity(node_opacity),
    border_width: max_f(0.0, @nb.sanitize_float(q.border_width)),
    shadow_blur: max_f(0.0, @nb.sanitize_float(q.shadow_blur)),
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
priv struct PixelClip {
  x0 : Int64
  y0 : Int64
  x1 : Int64
  y1 : Int64
}

///|
fn PixelClip::is_empty(self : PixelClip) -> Bool {
  self.x1 <= self.x0 || self.y1 <= self.y0
}

///|
fn PixelClip::intersects(
  self : PixelClip,
  x0 : Double,
  y0 : Double,
  x1 : Double,
  y1 : Double,
) -> Bool {
  !self.is_empty() &&
  x1 > self.x0.to_double() &&
  x0 < self.x1.to_double() &&
  y1 > self.y0.to_double() &&
  y0 < self.y1.to_double()
}

///|
/// Paint-order v1 binary command stream encoder (`docs/phase1-spec.md` §4.2).
/// Enforces empty clip-stack semantics (empty intersection pushes an empty entry
/// and skips draws until matching `PopClip`) and explicit stack depth/balance errors.
struct PacketEncoder {
  viewport_w_px : Int32
  viewport_h_px : Int32
  scale_factor : Float
  frame_id : UInt32
  clear_color : @nb.Color
  cmds : Array[EncodedCmd]
  quads : Array[NbQuad]
  mut clip_stack : FixedArray[PixelClip]
  mut clip_depth : Int32
  mut empty_clip_depth : Int32
  mut pending_quad_start : Int32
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
    clip_depth: 0,
    empty_clip_depth: 0,
    pending_quad_start: 0,
  }
}

///|
fn PacketEncoder::flush_quad_range(self : PacketEncoder) -> Unit {
  let end = self.quads.length()
  let count = end - self.pending_quad_start
  if count > 0 {
    self.cmds.push(
      DrawQuadRange(
        self.pending_quad_start.reinterpret_as_uint(),
        count.reinterpret_as_uint(),
      ),
    )
    self.pending_quad_start = end
  }
}

///|
/// Icons and surfaces must each own a single command ordinal in the sidecar.
fn PacketEncoder::push_isolated_quad(
  self : PacketEncoder,
  scaled : NbQuad,
) -> Int32 {
  self.flush_quad_range()
  self.quads.push(scaled)
  self.flush_quad_range()
  self.cmds.length() - 1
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
  let x = x_px.to_int64()
  let y = y_px.to_int64()
  let _ = self.push_clip_edges(x, y, x + w_px.to_int64(), y + h_px.to_int64())
}

///|
/// Use the exact scissor submitted to the host for all descendant culling.
/// Keep the edges wide until the viewport clamp, even for a collapsed axis.
fn PacketEncoder::push_clip_edges(
  self : PacketEncoder,
  x0 : Int64,
  y0 : Int64,
  x1 : Int64,
  y1 : Int64,
) -> PixelClip raise PacketError {
  guard self.clip_depth < max_clip_depth else {
    raise ClipStackOverflow(max_clip_depth)
  }
  self.flush_quad_range()
  let vw = self.viewport_w_px.to_int64()
  let vh = self.viewport_h_px.to_int64()
  let mut left = clamp_i64(x0, 0L, vw)
  let mut top = clamp_i64(y0, 0L, vh)
  let mut right = clamp_i64(x1, 0L, vw)
  let mut bottom = clamp_i64(y1, 0L, vh)
  if self.clip_depth > 0 {
    let parent = self.clip_stack[self.clip_depth - 1]
    if parent.x0 > left {
      left = parent.x0
    }
    if parent.y0 > top {
      top = parent.y0
    }
    if parent.x1 < right {
      right = parent.x1
    }
    if parent.y1 < bottom {
      bottom = parent.y1
    }
  }
  let clip : PixelClip = {
    x0: left,
    y0: top,
    x1: if right > left {
      right
    } else {
      left
    },
    y1: if bottom > top {
      bottom
    } else {
      top
    },
  }
  // The depth cap bounds the stack, so one buffer serves the whole frame
  // without per-type growth code in the Wasm build.
  if self.clip_stack.length() == 0 {
    self.clip_stack = FixedArray::make(max_clip_depth, clip)
  }
  self.clip_stack[self.clip_depth] = clip
  self.clip_depth += 1
  if clip.is_empty() {
    self.empty_clip_depth += 1
  }
  self.cmds.push(
    PushClip(
      left.to_int(),
      top.to_int(),
      (clip.x1 - left).to_int(),
      (clip.y1 - top).to_int(),
      0U,
    ),
  )
  clip
}

///|
pub fn PacketEncoder::pop_clip(self : PacketEncoder) -> Unit raise PacketError {
  self.flush_quad_range()
  guard self.clip_depth > 0 else { raise ClipStackUnderflow }
  self.clip_depth -= 1
  if self.clip_stack[self.clip_depth].is_empty() {
    self.empty_clip_depth = self.empty_clip_depth - 1
  }
  self.cmds.push(PopClip)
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
  self.quads.push(scaled)
}

///|
/// Cull after opacity quantization so zero-alpha shadows cannot expand the bounds.
fn PacketEncoder::push_clipped_quad(
  self : PacketEncoder,
  q : NbQuad,
  opacity : Float,
  clip : PixelClip,
) -> Unit {
  let scaled = sanitize_quad(q, opacity)
  if scaled.w <= 0.0 || scaled.h <= 0.0 || quad_is_fully_transparent(scaled) {
    return
  }
  let (x0, y0, x1, y1) = quad_paint_extents_px_d(scaled)
  if clip.intersects(x0, y0, x1, y1) {
    self.quads.push(scaled)
  }
}

///|
/// Return the number of commands currently buffered in the encoder (excluding any unflushed quad range).
/// Call right after `push_clip` and subtract 1 to get the exact `cmd_ordinal` of that `PushClip`.
pub fn PacketEncoder::current_cmd_count(self : PacketEncoder) -> Int32 {
  self.cmds.length()
}

///|
/// Emit an isolated single-quad `DrawQuadRange(q, 1)` placeholder for an `NB_EXT_ICON_QUAD`
/// (`docs/phase2-p211-inspector-spec.md` §2.4).
/// Pre-validates post-opacity visibility BEFORE flushing so a culled icon returns `-1`
/// without corrupting ordinals or aliasing a previous quad range.
pub fn PacketEncoder::push_icon_quad(
  self : PacketEncoder,
  q : NbQuad,
  node_opacity : Float,
) -> Int32 {
  if self.empty_clip_depth > 0 {
    return -1
  }
  let scaled = sanitize_quad(q, node_opacity)
  if scaled.w <= 0.0 || scaled.h <= 0.0 || quad_is_fully_transparent(scaled) {
    return -1
  }
  self.push_isolated_quad(scaled)
}

///|
/// Emit an isolated single-quad `DrawQuadRange(q, 1)` placeholder for an `NB_EXT_SURFACE_QUAD`
/// (`docs/phase3-spec.md` §3.3.1).
/// Unlike `push_quad` / `push_icon_quad`, NEVER culls a surface because its placeholder `fill`
/// is transparent: only `empty_clip_depth > 0`, `w <= 0 || h <= 0`, or `node_opacity <= 0.0` culls.
pub fn PacketEncoder::push_surface_quad(
  self : PacketEncoder,
  q : NbQuad,
  node_opacity : Float,
) -> Int32 {
  if self.empty_clip_depth > 0 {
    return -1
  }
  let clean_op = if node_opacity != node_opacity {
    (0.0 : Float)
  } else {
    node_opacity.clamp(min=0.0, max=1.0)
  }
  if clean_op <= 0.0 {
    return -1
  }
  let scaled = sanitize_quad(q, clean_op)
  if scaled.w <= 0.0 || scaled.h <= 0.0 {
    return -1
  }
  if self.clip_depth > 0 {
    let clip = self.clip_stack[self.clip_depth - 1]
    let x = scaled.x.to_double()
    let y = scaled.y.to_double()
    if !clip.intersects(
        x,
        y,
        x + scaled.w.to_double(),
        y + scaled.h.to_double(),
      ) {
      return -1
    }
  }
  self.push_isolated_quad(scaled)
}

///|
/// The binary16 of a shape's `zoom`, held to the normal positive range so that hosts decode it
/// with one shift. 1 is stored as 0.
fn zoom_bits(zoom : Double) -> UInt32 {
  let least : Float = 0.00006103515625
  let zoom = Float::from_double(zoom)
  let zoom = if zoom > least { min_f(zoom, 65504.0) } else { least }
  let bits = (zoom.reinterpret_as_uint() + 0x1000U) >> 13
  if bits == 0x1FC00U {
    0U
  } else {
    bits - 0x1C000U
  }
}

///|
/// Whether `bits` can be the zoom of a shape: what `zoom_bits` gives and the hosts accept.
fn zoom_bits_valid(bits : UInt32) -> Bool {
  bits == 0U || (bits >= 0x400U && bits < 0x7C00U)
}

///|
/// The scale hosts draw a shape at when `PacketEncoder::push_shape` is asked for `zoom`: the
/// nearest one a packet can hold. Boxes that line up with zoomed text are scaled by this value.
pub fn shape_zoom(zoom : Double) -> Double {
  let bits = zoom_bits(zoom)
  if bits == 0U {
    1.0
  } else {
    Float::reinterpret_from_uint((bits + 0x1C000U) << 13).to_double()
  }
}

///|
/// Draws lines of a shape with their top left at a pixel origin. `zoom` scales the glyphs and
/// the baseline on top of the frame's scale factor, without shaping again.
pub fn PacketEncoder::push_shape(
  self : PacketEncoder,
  shape_id : UInt32,
  line_start : UInt32,
  line_count : UInt32,
  origin_x_px : Float,
  origin_y_px : Float,
  color : @nb.Color,
  node_opacity : Float,
  zoom~ : Double = 1.0,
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
      zoom_bits(zoom),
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
  guard self.clip_depth == 0 else { raise UnclosedClipStack(self.clip_depth) }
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
      DrawShape(shape_id, line_start, line_count, ox, oy, color, op_u16, zoom) => {
        buf.unsafe_write_uint32_le(off + 0, 3U)
        buf.unsafe_write_uint32_le(off + 4, shape_id)
        buf.unsafe_write_uint32_le(off + 8, line_start)
        buf.unsafe_write_uint32_le(off + 12, line_count)
        buf.unsafe_write_uint32_le(off + 16, ox.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 20, oy.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 24, color.to_uint())
        write_u16_le(buf, off + 28, op_u16)
        write_u16_le(buf, off + 30, zoom)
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

///|
/// Errors raised by `decode_packet` when an NBFP v1 binary buffer fails structural,
/// alignment, reserved-word, range, or finite-float validation (`docs/phase2-batch2-spec.md` §1.1).
#derive(Eq, Debug)
pub suberror PacketDecodeError {
  TruncatedHeader(Int32)
  BadMagic(UInt32)
  UnsupportedVersion(UInt32)
  InvalidHeaderFlags(UInt32)
  InvalidViewport(Int32, Int32)
  InvalidScaleFactor(UInt32)
  InvalidOffsets(UInt32, UInt32, UInt32)
  LengthMismatch(Int32, Int32)
  NonZeroAuxOrReserved
  UnknownCommandTag(Int32, UInt32)
  NonZeroCommandReserved(Int32, UInt32)
  InvalidQuadRange(Int32, UInt32, UInt32)
  NonFiniteFloat(Int32, Int32)
  NonZeroQuadReserved(Int32, UInt32)
  InvalidClipStack(PacketError)
}

///|
/// Decoded NBFP v1 frame header (64B wire layout).
#derive(Eq, Debug)
pub(all) struct DecodedFrameHeader {
  version : UInt32
  flags : UInt32
  frame_id : UInt32
  clear_color : @nb.Color
  viewport_w_px : Int32
  viewport_h_px : Int32
  scale_factor : Float
  cmd_count : UInt32
  quad_count : UInt32
  cmd_offset : UInt32
  quad_offset : UInt32
  total_bytes : UInt32
}

///|
/// Decoded NBFP v1 command record (32B wire layout).
#derive(Eq, Debug)
pub(all) enum DecodedCmd {
  PushClip(Int32, Int32, Int32, Int32, UInt32)
  PopClip
  DrawQuadRange(UInt32, UInt32)
  DrawShape(UInt32, UInt32, UInt32, Float, Float, @nb.Color, UInt32, UInt32)
}

///|
/// Complete lossless representation of a validated NBFP v1 packet.
/// Preserves raw IEEE-754 float bit patterns (including `-0.0`) so
/// `encode -> decode_packet -> encode_decoded` is byte-for-byte identical.
#derive(Eq, Debug)
pub(all) struct DecodedPacket {
  header : DecodedFrameHeader
  cmds : Array[DecodedCmd]
  quads : Array[NbQuad]
}

///|
fn pkt_read_u16_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() | (buf[off + 1].to_uint() << 8)
}

///|
fn pkt_read_u32_le(buf : FixedArray[Byte], off : Int32) -> UInt32 {
  buf[off].to_uint() |
  (buf[off + 1].to_uint() << 8) |
  (buf[off + 2].to_uint() << 16) |
  (buf[off + 3].to_uint() << 24)
}

///|
fn pkt_read_i32_le(buf : FixedArray[Byte], off : Int32) -> Int32 {
  pkt_read_u32_le(buf, off).reinterpret_as_int()
}

///|
fn pkt_read_finite_f32(
  buf : FixedArray[Byte],
  off : Int32,
  item_idx : Int32,
  field_idx : Int32,
) -> Float raise PacketDecodeError {
  let bits = pkt_read_u32_le(buf, off)
  let f = Float::reinterpret_from_uint(bits)
  if f.is_nan() || f.is_inf() {
    raise NonFiniteFloat(item_idx, field_idx)
  }
  f
}

///|
/// Strictly decode and validate an NBFP v1 binary packet (`docs/phase2-batch2-spec.md` §1.1).
/// Enforces exact Metal header/offset equations, 16B `quad_offset` alignment, 64B `NbQuad` stride,
/// zeroed aux/reserved/padding words, sequential non-overlapping `[0, quad_count)` coverage,
/// and finite floats on every command and quad.
pub fn decode_packet(
  bytes : FixedArray[Byte],
) -> DecodedPacket raise PacketDecodeError {
  let len = bytes.length()
  if len < frame_header_bytes {
    raise TruncatedHeader(len)
  }
  let magic = pkt_read_u32_le(bytes, 0)
  if magic != frame_magic {
    raise BadMagic(magic)
  }
  let version = pkt_read_u16_le(bytes, 4)
  if version != frame_version {
    raise UnsupportedVersion(version)
  }
  let flags = pkt_read_u16_le(bytes, 6)
  if (flags & 1U.lnot()) != 0U {
    raise InvalidHeaderFlags(flags)
  }
  let frame_id = pkt_read_u32_le(bytes, 8)
  let clear_color = @nb.Color(pkt_read_u32_le(bytes, 12))
  let viewport_w_px = pkt_read_i32_le(bytes, 16)
  let viewport_h_px = pkt_read_i32_le(bytes, 20)
  if viewport_w_px < 0 || viewport_h_px < 0 {
    raise InvalidViewport(viewport_w_px, viewport_h_px)
  }
  let scale_bits = pkt_read_u32_le(bytes, 24)
  let scale_factor = Float::reinterpret_from_uint(scale_bits)
  if scale_factor.is_nan() || scale_factor.is_inf() || scale_factor <= 0.0 {
    raise InvalidScaleFactor(scale_bits)
  }
  let cmd_count = pkt_read_u32_le(bytes, 28)
  let quad_count = pkt_read_u32_le(bytes, 32)
  let cmd_offset = pkt_read_u32_le(bytes, 36)
  let quad_offset = pkt_read_u32_le(bytes, 40)
  let total_bytes = pkt_read_u32_le(bytes, 44)
  let aux_offset = pkt_read_u32_le(bytes, 48)
  let aux_bytes = pkt_read_u32_le(bytes, 52)
  let res0 = pkt_read_u32_le(bytes, 56)
  let res1 = pkt_read_u32_le(bytes, 60)
  if aux_offset != 0U || aux_bytes != 0U || res0 != 0U || res1 != 0U {
    raise NonZeroAuxOrReserved
  }

  let cmd_bytes_u64 = cmd_count.to_uint64() * cmd_stride_bytes.to_uint64()
  let expected_quad_off = (
      frame_header_bytes.to_uint64() + cmd_bytes_u64 + 15UL
    ) &
    15UL.lnot()
  let quad_bytes_u64 = quad_count.to_uint64() * quad_stride_bytes.to_uint64()
  let expected_total = expected_quad_off + quad_bytes_u64
  if cmd_offset.to_uint64() != frame_header_bytes.to_uint64() ||
    quad_offset.to_uint64() != expected_quad_off ||
    total_bytes.to_uint64() != expected_total {
    raise InvalidOffsets(cmd_offset, quad_offset, total_bytes)
  }
  if len.to_uint64() != expected_total {
    raise LengthMismatch(len, total_bytes.reinterpret_as_int())
  }
  // Check any alignment padding between command stream and quad payload is zero
  let cmd_end = (frame_header_bytes.to_uint64() + cmd_bytes_u64).to_int()
  let q_off_i = quad_offset.reinterpret_as_int()
  for p = cmd_end; p < q_off_i; p = p + 1 {
    if bytes[p] != b'\x00' {
      raise NonZeroAuxOrReserved
    }
  }

  let cmds : Array[DecodedCmd] = []
  let cmd_count_i = cmd_count.reinterpret_as_int()
  let mut expected_next_quad = 0UL
  let quad_count_u64 = quad_count.to_uint64()
  for ci = 0; ci < cmd_count_i; ci = ci + 1 {
    let off = frame_header_bytes + ci * cmd_stride_bytes
    let tag = pkt_read_u32_le(bytes, off)
    match tag {
      0U => {
        let x = pkt_read_i32_le(bytes, off + 4)
        let y = pkt_read_i32_le(bytes, off + 8)
        let w = pkt_read_i32_le(bytes, off + 12)
        let h = pkt_read_i32_le(bytes, off + 16)
        let w5 = pkt_read_u32_le(bytes, off + 20)
        let w6 = pkt_read_u32_le(bytes, off + 24)
        let w7 = pkt_read_u32_le(bytes, off + 28)
        if w5 != 0U || w6 != 0U || w7 != 0U {
          let bad = if w5 != 0U { w5 } else if w6 != 0U { w6 } else { w7 }
          raise NonZeroCommandReserved(ci, bad)
        }
        cmds.push(PushClip(x, y, w, h, w5))
      }
      1U => {
        for wi = 1; wi < 8; wi = wi + 1 {
          let wv = pkt_read_u32_le(bytes, off + wi * 4)
          if wv != 0U {
            raise NonZeroCommandReserved(ci, wv)
          }
        }
        cmds.push(PopClip)
      }
      2U => {
        let first = pkt_read_u32_le(bytes, off + 4)
        let count = pkt_read_u32_le(bytes, off + 8)
        for wi = 3; wi < 8; wi = wi + 1 {
          let wv = pkt_read_u32_le(bytes, off + wi * 4)
          if wv != 0U {
            raise NonZeroCommandReserved(ci, wv)
          }
        }
        let first_u64 = first.to_uint64()
        let end_u64 = first_u64 + count.to_uint64()
        if count == 0U ||
          first_u64 != expected_next_quad ||
          end_u64 > quad_count_u64 {
          raise InvalidQuadRange(ci, first, count)
        }
        expected_next_quad = end_u64
        cmds.push(DrawQuadRange(first, count))
      }
      3U => {
        let shape_id = pkt_read_u32_le(bytes, off + 4)
        let line_start = pkt_read_u32_le(bytes, off + 8)
        let line_count = pkt_read_u32_le(bytes, off + 12)
        let ox = pkt_read_finite_f32(bytes, off + 16, ci, 4)
        let oy = pkt_read_finite_f32(bytes, off + 20, ci, 5)
        let color = @nb.Color(pkt_read_u32_le(bytes, off + 24))
        let op_u16 = pkt_read_u16_le(bytes, off + 28)
        let zoom = pkt_read_u16_le(bytes, off + 30)
        if !zoom_bits_valid(zoom) {
          raise NonZeroCommandReserved(ci, zoom)
        }
        cmds.push(
          DrawShape(
            shape_id, line_start, line_count, ox, oy, color, op_u16, zoom,
          ),
        )
      }
      _ => raise UnknownCommandTag(ci, tag)
    }
  }
  if expected_next_quad != quad_count_u64 {
    raise InvalidQuadRange(-1, expected_next_quad.to_uint(), quad_count)
  }

  let quads : Array[NbQuad] = []
  let quad_count_i = quad_count.reinterpret_as_int()
  for qi = 0; qi < quad_count_i; qi = qi + 1 {
    let off = q_off_i + qi * quad_stride_bytes
    let qx = pkt_read_finite_f32(bytes, off + 0, qi, 0)
    let qy = pkt_read_finite_f32(bytes, off + 4, qi, 1)
    let qw = pkt_read_finite_f32(bytes, off + 8, qi, 2)
    let qh = pkt_read_finite_f32(bytes, off + 12, qi, 3)
    let r_tl = pkt_read_finite_f32(bytes, off + 16, qi, 4)
    let r_tr = pkt_read_finite_f32(bytes, off + 20, qi, 5)
    let r_br = pkt_read_finite_f32(bytes, off + 24, qi, 6)
    let r_bl = pkt_read_finite_f32(bytes, off + 28, qi, 7)
    let fill = @nb.Color(pkt_read_u32_le(bytes, off + 32))
    let border = @nb.Color(pkt_read_u32_le(bytes, off + 36))
    let border_width = pkt_read_finite_f32(bytes, off + 40, qi, 10)
    let shadow_blur = pkt_read_finite_f32(bytes, off + 44, qi, 11)
    let shadow = @nb.Color(pkt_read_u32_le(bytes, off + 48))
    let shadow_offset_y = pkt_read_finite_f32(bytes, off + 52, qi, 13)
    let shadow_offset_x = pkt_read_finite_f32(bytes, off + 56, qi, 14)
    let q_reserved = pkt_read_u32_le(bytes, off + 60)
    if q_reserved != 0U {
      raise NonZeroQuadReserved(qi, q_reserved)
    }
    quads.push({
      x: qx,
      y: qy,
      w: qw,
      h: qh,
      r_tl,
      r_tr,
      r_br,
      r_bl,
      fill,
      border,
      border_width,
      shadow_blur,
      shadow,
      shadow_offset_y,
      shadow_offset_x,
    })
  }
  {
    header: {
      version,
      flags,
      frame_id,
      clear_color,
      viewport_w_px,
      viewport_h_px,
      scale_factor,
      cmd_count,
      quad_count,
      cmd_offset,
      quad_offset,
      total_bytes,
    },
    cmds,
    quads,
  }
}

///|
/// Losslessly serialize a `DecodedPacket` back into NBFP v1 bytes without re-running
/// `PacketEncoder` sanitization, clip intersection, or quad batching.
/// Preserves exact IEEE-754 float bit patterns including `-0.0`.
pub fn encode_decoded(pkt : DecodedPacket) -> FixedArray[Byte] {
  let cmd_count = pkt.cmds.length()
  let quad_count = pkt.quads.length()
  let cmd_offset_u64 = frame_header_bytes.to_uint64()
  let cmd_bytes_u64 = cmd_count.to_uint64() * cmd_stride_bytes.to_uint64()
  let quad_offset_u64 = (cmd_offset_u64 + cmd_bytes_u64 + 15UL) & 15UL.lnot()
  let total_bytes_u64 = quad_offset_u64 +
    quad_count.to_uint64() * quad_stride_bytes.to_uint64()
  if total_bytes_u64 > 2_147_483_647UL {
    abort("encode_decoded: packet size exceeds Int32 allocation limit")
  }
  let cmd_offset = frame_header_bytes
  let quad_offset = quad_offset_u64.to_int()
  let total_bytes = total_bytes_u64.to_int()
  let buf = FixedArray::make(total_bytes, b'\x00')
  let h = pkt.header

  buf.unsafe_write_uint32_le(0, frame_magic)
  write_u16_le(buf, 4, h.version)
  write_u16_le(buf, 6, h.flags)
  buf.unsafe_write_uint32_le(8, h.frame_id)
  buf.unsafe_write_uint32_le(12, h.clear_color.to_uint())
  buf.unsafe_write_uint32_le(16, h.viewport_w_px.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(20, h.viewport_h_px.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(24, h.scale_factor.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(28, cmd_count.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(32, quad_count.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(36, cmd_offset.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(40, quad_offset.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(44, total_bytes.reinterpret_as_uint())

  for i = 0; i < cmd_count; i = i + 1 {
    let off = cmd_offset + i * cmd_stride_bytes
    match pkt.cmds[i] {
      PushClip(x, y, w, h_c, clip_idx) => {
        buf.unsafe_write_uint32_le(off + 0, 0U)
        buf.unsafe_write_uint32_le(off + 4, x.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 8, y.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 12, w.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 16, h_c.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 20, clip_idx)
      }
      PopClip => buf.unsafe_write_uint32_le(off + 0, 1U)
      DrawQuadRange(first, count) => {
        buf.unsafe_write_uint32_le(off + 0, 2U)
        buf.unsafe_write_uint32_le(off + 4, first)
        buf.unsafe_write_uint32_le(off + 8, count)
      }
      DrawShape(shape_id, line_start, line_count, ox, oy, color, op_u16, zoom) => {
        buf.unsafe_write_uint32_le(off + 0, 3U)
        buf.unsafe_write_uint32_le(off + 4, shape_id)
        buf.unsafe_write_uint32_le(off + 8, line_start)
        buf.unsafe_write_uint32_le(off + 12, line_count)
        buf.unsafe_write_uint32_le(off + 16, ox.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 20, oy.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 24, color.to_uint())
        write_u16_le(buf, off + 28, op_u16)
        write_u16_le(buf, off + 30, zoom)
      }
    }
  }

  for i = 0; i < quad_count; i = i + 1 {
    let q = pkt.quads[i]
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
