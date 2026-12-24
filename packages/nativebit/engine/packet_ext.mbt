///|
/// NBFP v1 capability-negotiated rendering extension (`NBEX` v1) wire codec and strict validator
/// (`docs/phase2-p211-inspector-spec.md` §2).
/// Pure MoonBit, R1/R2/R3 compliant; completely unreachable from `examples/web_preview.wasm`.
pub let host_cap_none : UInt32 = 0U

///|
pub let host_cap_rounded_clip : UInt32 = 1U

///|
pub let host_cap_r8_icon_atlas : UInt32 = 2U

///|
pub let host_cap_offscreen_surface : UInt32 = 4U

///|
/// `SurfaceFit::Tile`. Never set without `host_cap_offscreen_surface`.
pub let host_cap_surface_tile : UInt32 = 32U

///|
pub let host_cap_shadow : UInt32 = 1024U

///|
pub let ext_kind_shadow : UInt32 = 9U

///|
pub let host_cap_group : UInt32 = 2048U

///|
pub let ext_kind_group : UInt32 = 10U

///|
pub let host_cap_picture_matrix : UInt32 = 4096U

///|
pub let host_cap_visual : UInt32 = 8192U

///|
pub let host_cap_all : UInt32 = 16255U

///|
/// Little-endian `"NBEX"` magic (`0x5845424EU`).
pub let sidecar_magic : UInt32 = 0x5845424EU

///|
pub let sidecar_version : UInt32 = 1U

///|
pub let sidecar_header_bytes : Int32 = 32

///|
pub let sidecar_entry_bytes : Int32 = 48

///|
pub let ext_kind_rounded_clip : UInt32 = 1U

///|
pub let ext_kind_icon_quad : UInt32 = 2U

///|
pub let ext_kind_surface_quad : UInt32 = 3U

///|
pub let max_rounded_clip_depth : Int32 = 8

///|
#derive(Eq, Debug)
pub(all) enum SidecarEntry {
  RoundedClip(
    UInt32, // cmd_ordinal -> NB_CMD_PUSH_CLIP
    Float, // x_px
    Float, // y_px
    Float, // w_px
    Float, // h_px
    Float, // r_tl_px
    Float, // r_tr_px
    Float, // r_br_px
    Float,
  ) // r_bl_px
  IconQuad(
    UInt32, // cmd_ordinal -> NB_CMD_DRAW_QUAD_RANGE(first, 1)
    UInt32, // icon_id (> 0)
    @nb.Color, // tint_rgba
    UInt32,
  ) // opacity_u16 (0..65535)
  PictureQuad(UInt32, UInt32, UInt32, UInt32, UInt32, PictureMatrix)
  SurfaceQuad(
    UInt32, // cmd_ordinal -> NB_CMD_DRAW_QUAD_RANGE(first, 1)
    UInt32, // surface_id (> 0)
    UInt32, // surface_gen (> 0)
    UInt32, // opacity_u16 (0..65535)
    UInt32,
  ) // p3: fit (0=Stretch, 1=TopLeft1to1, 2=Tile) | (straight_alpha << 8) | (nearest << 9)
  FillQuad(
    UInt32, // cmd_ordinal -> NB_CMD_DRAW_QUAD_RANGE(first, 1)
    FillShape,
    Array[(Float, @nb.Color)],
  ) // stops: offset, colour
  /// `FillQuad` over the border of the quad instead of its body.
  FillBorder(UInt32, FillShape, Array[(Float, @nb.Color)])
  /// The same over the glyphs of an NB_CMD_DRAW_SHAPE, places counted from the command's origin.
  FillText(UInt32, FillShape, Array[(Float, @nb.Color)])
  Strokes(
    UInt32, // cmd_ordinal -> NB_CMD_DRAW_QUAD_RANGE(first, 1)
    StrokePlace,
    StrokeRun,
  )
  /// The body of a quad shows what lies behind it, see `backdrop_blur.mbt`.
  BackdropBlur(UInt32, BackdropBlur)
  ShadowLayer(UInt32, Float, Bool)
  Group(UInt32, FixedArray[Float])
  Turn(UInt32, PacketTurn) // cmd_ordinal -> NB_CMD_PUSH_CLIP
}

///|
#derive(Eq, Debug)
pub(all) struct DecodedSidecarHeader {
  version : UInt32
  flags : UInt32
  frame_id : UInt32
  required_caps : UInt32
  icon_epoch : UInt32
  entry_count : UInt32
  total_bytes : UInt32
}

///|
#derive(Eq, Debug)
pub(all) struct DecodedSidecar {
  header : DecodedSidecarHeader
  entries : Array[SidecarEntry]
}

///|
#derive(Eq, Debug)
pub suberror SidecarDecodeError {
  BasePacketFailed(PacketDecodeError)
  TruncatedHeader(Int32)
  BadMagic(UInt32)
  UnsupportedVersion(UInt32)
  InvalidFlagsOrReserved
  InvalidLength(Int32, UInt32)
  FrameIdMismatch(UInt32, UInt32)
  UnsupportedCaps(UInt32, UInt32)
  InvalidOrdinal(Int32, UInt32)
  UnknownEntryKind(Int32, UInt32)
  InvalidEntryTarget(Int32, UInt32)
  InvalidEntryPayload(Int32)
  /// The entry of a box fill that breaks a rule of `box_fill_wire.mbt`, or the number of entries
  /// when they leave slots of the table over.
  InvalidFill(Int32)
  /// The entry of strokes that breaks a rule of `stroke_wire.mbt`.
  InvalidStrokes(Int32)
  /// The entry of a blur that breaks a rule of `backdrop_blur.mbt`, or goes over a limit there.
  InvalidBlur(Int32)
  /// The entry of a turn that breaks a rule of `turn_wire.mbt`.
  InvalidTurn(Int32)
  RoundedClipDepthExceeded(Int32)
  RequiredCapsMismatch(UInt32, UInt32)
  InvalidIconEpoch(UInt32, UInt32)
  InvalidBaseClipStack(PacketError)
}

///|
/// Exact status-code classification matching native C `nb_validate_ext_packet`
/// (`docs/phase2-p211-inspector-spec.md` §2.3).
pub fn SidecarDecodeError::to_submit_result(
  self : SidecarDecodeError,
) -> SubmitResult {
  match self {
    UnsupportedVersion(_)
    | UnsupportedCaps(_, _)
    | UnknownEntryKind(_, _)
    | InvalidFill(_)
    | InvalidStrokes(_)
    | InvalidBlur(_)
    | InvalidTurn(_)
    | RoundedClipDepthExceeded(_) => UnsupportedFeature
    _ => Retry
  }
}

///|
pub fn SidecarDecodeError::describe(self : SidecarDecodeError) -> String {
  match self {
    BasePacketFailed(e) => "base_packet_failed:" + e.describe()
    TruncatedHeader(n) => "sidecar_truncated_header(\{n})"
    BadMagic(m) => "sidecar_bad_magic(\{m})"
    UnsupportedVersion(v) => "sidecar_unsupported_version(\{v})"
    InvalidFlagsOrReserved => "sidecar_invalid_flags_or_reserved"
    InvalidLength(actual, expected) =>
      "sidecar_invalid_length(\{actual},\{expected})"
    FrameIdMismatch(sf, bf) => "sidecar_frame_id_mismatch(\{sf},\{bf})"
    UnsupportedCaps(req, host) => "sidecar_unsupported_caps(\{req},\{host})"
    InvalidOrdinal(ei, ord) => "sidecar_invalid_ordinal(\{ei},\{ord})"
    UnknownEntryKind(ei, kind) => "sidecar_unknown_kind(\{ei},\{kind})"
    InvalidEntryTarget(ei, ord) => "sidecar_invalid_target(\{ei},\{ord})"
    InvalidEntryPayload(ei) => "sidecar_invalid_payload(\{ei})"
    InvalidFill(ei) => "sidecar_invalid_fill(\{ei})"
    InvalidStrokes(ei) => "sidecar_invalid_strokes(\{ei})"
    InvalidBlur(ei) => "sidecar_invalid_blur(\{ei})"
    InvalidTurn(ei) => "sidecar_invalid_turn(\{ei})"
    RoundedClipDepthExceeded(ei) => "sidecar_rounded_depth_exceeded(\{ei})"
    RequiredCapsMismatch(req, seen) =>
      "sidecar_required_caps_mismatch(\{req},\{seen})"
    InvalidIconEpoch(req, ep) => "sidecar_invalid_icon_epoch(\{req},\{ep})"
    InvalidBaseClipStack(pe) =>
      match pe {
        ClipStackOverflow(d) => "base_clip_overflow(\{d})"
        ClipStackUnderflow => "base_clip_underflow"
        UnclosedClipStack(d) => "base_unclosed_clip(\{d})"
      }
  }
}

///|
/// Zero-closure `NBEX` v1 sidecar encoder paired with a single `PacketEncoder` frame.
struct SidecarEncoder {
  frame_id : UInt32
  icon_epoch : UInt32
  mut group_slots : Int32
  mut group_area : Int64
  visual : Array[UInt32]
  open_layers : Array[UInt64]
  mut skipped : (Int32, Int32, Int32)
  mut picture : Array[UInt32]?
  mut groups : Int32
  mut req_caps : UInt32
  entries : Array[SidecarEntry]
}

///|
pub fn SidecarEncoder::new(
  frame_id : UInt32,
  icon_epoch : UInt32,
) -> SidecarEncoder {
  {
    frame_id,
    icon_epoch,
    open_layers: [],
    skipped: (0, 0, 0),
    picture: None,
    groups: 0,
    visual: [],
    group_slots: 0,
    group_area: 0L,
    req_caps: 0U,
    entries: [],
  }
}

///|
pub fn SidecarEncoder::required_caps(self : SidecarEncoder) -> UInt32 {
  self.req_caps
}

///|
pub fn SidecarEncoder::is_empty(self : SidecarEncoder) -> Bool {
  self.entries.is_empty() && self.visual.is_empty()
}

///|
pub fn SidecarEncoder::push_rounded_clip(
  self : SidecarEncoder,
  cmd_ordinal : UInt32,
  x_px : Float,
  y_px : Float,
  w_px : Float,
  h_px : Float,
  r_tl_px : Float,
  r_tr_px : Float,
  r_br_px : Float,
  r_bl_px : Float,
) -> Unit {
  self.req_caps = self.req_caps | host_cap_rounded_clip
  self.entries.push(
    RoundedClip(
      cmd_ordinal, x_px, y_px, w_px, h_px, r_tl_px, r_tr_px, r_br_px, r_bl_px,
    ),
  )
}

///|
pub fn SidecarEncoder::push_icon_quad(
  self : SidecarEncoder,
  cmd_ordinal : UInt32,
  icon_id : UInt32,
  tint : @nb.Color,
  opacity_u16 : UInt32,
) -> Unit {
  self.req_caps = self.req_caps | host_cap_r8_icon_atlas
  let op = opacity_u16 & 0xFFFFU
  self.entries.push(IconQuad(cmd_ordinal, icon_id, tint, op))
}

///|
pub fn SidecarEncoder::push_surface_quad(
  self : SidecarEncoder,
  cmd_ordinal : UInt32,
  surface_id : UInt32,
  surface_gen : UInt32,
  opacity_u16 : UInt32,
  fit : SurfaceFit,
  straight_alpha~ : Bool = false,
) -> Unit {
  self.req_caps = self.req_caps | fit.caps()
  let op = opacity_u16 & 0xFFFFU
  let flags = fit.to_wire() | (if straight_alpha { 0x100U } else { 0U })
  self.entries.push(
    SurfaceQuad(cmd_ordinal, surface_id, surface_gen, op, flags),
  )
}

///|
/// The size of a sidecar, or `None` when no array can hold it. Every entry has at most eight
/// stops, so the number of stops fits as long as the size of the entries does.
fn sidecar_bytes(entries : Int32, stops : Int32) -> Int32? {
  let bytes = sidecar_header_bytes.to_int64() +
    entries.to_int64() * sidecar_entry_bytes.to_int64() +
    stops.to_int64() * sidecar_stop_bytes.to_int64()
  if bytes > 0x7FFF_FFFFL {
    None
  } else {
    Some(bytes.to_int())
  }
}

///|
/// Serialize the `NBEX` v1 sidecar. Returns an empty 0-byte array when no extension entries exist.
pub fn SidecarEncoder::finish(self : SidecarEncoder) -> FixedArray[Byte] {
  let count = self.entries.length()
  if self.is_empty() {
    return FixedArray::make(0, b'\x00')
  }
  // Counted from what is written below: the writes are unchecked.
  let mut stop_count = 0
  for entry in self.entries {
    match entry {
      FillQuad(_, _, stops) | FillBorder(_, _, stops) | FillText(_, _, stops) =>
        stop_count += stops.length()
      Strokes(_, _, run) => stop_count += run.count * stroke_slots
      _ => ()
    }
  }
  guard sidecar_bytes(count, stop_count) is Some(total_bytes) else {
    abort("SidecarEncoder: size exceeds Int32 allocation limit")
  }
  let stops_off = sidecar_header_bytes + count * sidecar_entry_bytes
  let mut next_stop = 0
  guard total_bytes <= 2147483647 - self.visual.length() * 4 else {
    abort("NBEX visual table too large")
  }
  let total_bytes = total_bytes + self.visual.length() * 4
  let buf = FixedArray::make(total_bytes, b'\x00')
  let icon_ep = if (self.req_caps & host_cap_r8_icon_atlas) != 0U {
    self.icon_epoch
  } else {
    0U
  }
  buf.unsafe_write_uint32_le(0, sidecar_magic)
  write_u16_le(buf, 4, sidecar_version)
  let tail = total_bytes - self.visual.length() * 4
  for i, word in self.visual {
    buf.unsafe_write_uint32_le(tail + i * 4, word)
  }
  write_u16_le(buf, 6, (self.visual.length() / 8).reinterpret_as_uint())
  buf.unsafe_write_uint32_le(8, self.frame_id)
  buf.unsafe_write_uint32_le(12, self.req_caps)
  buf.unsafe_write_uint32_le(16, icon_ep)
  buf.unsafe_write_uint32_le(20, count.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(24, total_bytes.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(28, stop_count.reinterpret_as_uint())

  for i = 0; i < count; i = i + 1 {
    let off = sidecar_header_bytes + i * sidecar_entry_bytes
    match self.entries[i] {
      RoundedClip(ord, x, y, w, h, rtl, rtr, rbr, rbl) => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_rounded_clip)
        buf.unsafe_write_uint32_le(off + 8, x.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 12, y.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 16, w.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 20, h.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 24, rtl.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 28, rtr.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 32, rbr.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 36, rbl.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 40, 0U)
        buf.unsafe_write_uint32_le(off + 44, 0U)
      }
      IconQuad(ord, icon_id, tint, op_u16) => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_icon_quad)
        buf.unsafe_write_uint32_le(off + 8, icon_id)
        buf.unsafe_write_uint32_le(off + 12, tint.to_uint())
        buf.unsafe_write_uint32_le(off + 16, op_u16 & 0xFFFFU)
        // p3..p9 remain zero
      }
      SurfaceQuad(ord, sid, sgen, op_u16, flags_u32)
      | PictureQuad(ord, sid, sgen, op_u16, flags_u32, _) as draw => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_surface_quad)
        buf.unsafe_write_uint32_le(off + 8, sid)
        buf.unsafe_write_uint32_le(off + 12, sgen)
        buf.unsafe_write_uint32_le(off + 16, op_u16 & 0xFFFFU)
        buf.unsafe_write_uint32_le(off + 20, flags_u32)
        if draw is PictureQuad(_, _, _, _, _, m) {
          buf.unsafe_write_uint32_le(off + 24, 1U)
          buf.unsafe_write_uint32_le(
            off + 28,
            m.brightness.reinterpret_as_uint(),
          )
          buf.unsafe_write_uint32_le(off + 32, m.contrast.reinterpret_as_uint())
          buf.unsafe_write_uint32_le(
            off + 36,
            m.grayscale.reinterpret_as_uint(),
          )
        }
      }
      FillQuad(ord, shape, stops)
      | FillBorder(ord, shape, stops)
      | FillText(ord, shape, stops) as entry => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_fill_quad)
        write_fill_entry(buf, off, stops_off, next_stop, shape, stops)
        if entry is FillBorder(_, _, _) {
          buf.unsafe_write_uint32_le(off + 36, fill_place_border)
        }
        next_stop += stops.length()
      }
      Strokes(ord, place, run) => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_strokes)
        write_strokes_entry(buf, off, stops_off, next_stop, place, run)
        next_stop += run.count * stroke_slots
      }
      BackdropBlur(ord, blur) => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_backdrop_blur)
        write_blur_entry(buf, off, blur)
      }
      Group(ord, p) => {
        buf.unsafe_write_uint32_le(off, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_group)
        for i in 0..<10 {
          buf.unsafe_write_uint32_le(
            off + 8 + i * 4,
            p[i].reinterpret_as_uint(),
          )
        }
      }
      ShadowLayer(ord, spread, inset) => {
        buf.unsafe_write_uint32_le(off, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_shadow)
        buf.unsafe_write_uint32_le(off + 8, spread.reinterpret_as_uint())
        buf.unsafe_write_uint32_le(off + 12, if inset { 1U } else { 0U })
      }
      Turn(ord, turn) => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_turn)
        for i, word in turn.words() {
          buf.unsafe_write_uint32_le(
            off + 8 + i * 4,
            word.reinterpret_as_uint(),
          )
        }
      }
    }
  }
  buf
}

///|
fn is_finite_f32(f : Float) -> Bool {
  !f.is_nan() && !f.is_inf()
}

///|
/// Stage P1a: Legacy base v1 structural check mirroring C `nb_validate_packet_v1` line-for-line
/// (runs BEFORE Stage P1b sidecar header version/caps checks so mixed malformed-viewport +
/// unsupported-sidecar-version packets follow the exact frozen §2.3 order:
/// Legacy Base P1a -> Sidecar Header P1b -> Strict Base P1.5 -> Sidecar Entries P2).
fn validate_legacy_base_p1a(
  bytes : FixedArray[Byte],
) -> (UInt32, UInt32) raise SidecarDecodeError {
  let len = bytes.length()
  if len < frame_header_bytes {
    raise BasePacketFailed(TruncatedHeader(len))
  }
  let magic = pkt_read_u32_le(bytes, 0)
  if magic != frame_magic {
    raise BasePacketFailed(BadMagic(magic))
  }
  let version = pkt_read_u16_le(bytes, 4)
  if version != frame_version {
    raise BasePacketFailed(UnsupportedVersion(version))
  }
  let flags = pkt_read_u16_le(bytes, 6)
  if (flags & 1U.lnot()) != 0U {
    raise BasePacketFailed(InvalidHeaderFlags(flags))
  }
  let frame_id = pkt_read_u32_le(bytes, 8)
  let scale_bits = pkt_read_u32_le(bytes, 24)
  let scale_factor = Float::reinterpret_from_uint(scale_bits)
  if !is_finite_f32(scale_factor) || scale_factor <= 0.0 {
    raise BasePacketFailed(InvalidScaleFactor(scale_bits))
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
  if cmd_offset != frame_header_bytes.reinterpret_as_uint() {
    raise BasePacketFailed(InvalidOffsets(cmd_offset, quad_offset, total_bytes))
  }
  if aux_offset != 0U || aux_bytes != 0U || res0 != 0U || res1 != 0U {
    raise BasePacketFailed(NonZeroAuxOrReserved)
  }
  let cmd_bytes = cmd_count.to_uint64() * 32UL
  let expected_quad_offset = (frame_header_bytes.to_uint64() + cmd_bytes + 15UL) &
    15UL.lnot()
  let quad_bytes = quad_count.to_uint64() * 64UL
  let expected_total = expected_quad_offset + quad_bytes
  if quad_offset.to_uint64() != expected_quad_offset ||
    total_bytes.to_uint64() != expected_total ||
    expected_total != len.to_uint64() {
    raise BasePacketFailed(InvalidOffsets(cmd_offset, quad_offset, total_bytes))
  }

  let cmd_count_i = cmd_count.reinterpret_as_int()
  let mut clip_depth = 0
  for ci = 0; ci < cmd_count_i; ci = ci + 1 {
    let off = frame_header_bytes + ci * 32
    let tag = pkt_read_u32_le(bytes, off)
    let w1 = pkt_read_u32_le(bytes, off + 4)
    let w2 = pkt_read_u32_le(bytes, off + 8)
    let w3 = pkt_read_u32_le(bytes, off + 12)
    let w4 = pkt_read_u32_le(bytes, off + 16)
    let w5 = pkt_read_u32_le(bytes, off + 20)
    let w6 = pkt_read_u32_le(bytes, off + 24)
    let w7 = pkt_read_u32_le(bytes, off + 28)
    if tag == 0U {
      if w5 != 0U || w6 != 0U || w7 != 0U {
        raise BasePacketFailed(NonZeroCommandReserved(ci, tag))
      }
      if clip_depth >= max_clip_depth {
        raise InvalidBaseClipStack(ClipStackOverflow(max_clip_depth))
      }
      clip_depth = clip_depth + 1
    } else if tag == 1U {
      if w1 != 0U ||
        w2 != 0U ||
        w3 != 0U ||
        w4 != 0U ||
        w5 != 0U ||
        w6 != 0U ||
        w7 != 0U {
        raise BasePacketFailed(NonZeroCommandReserved(ci, tag))
      }
      if clip_depth <= 0 {
        raise InvalidBaseClipStack(ClipStackUnderflow)
      }
      clip_depth = clip_depth - 1
    } else if tag == 2U {
      if w3 != 0U || w4 != 0U || w5 != 0U || w6 != 0U || w7 != 0U {
        raise BasePacketFailed(NonZeroCommandReserved(ci, tag))
      }
      if w1.to_uint64() + w2.to_uint64() > quad_count.to_uint64() {
        raise BasePacketFailed(InvalidQuadRange(ci, w1, w2))
      }
    } else if tag == 3U {
      if !zoom_bits_valid(w7 >> 16) {
        raise BasePacketFailed(NonZeroCommandReserved(ci, w7 >> 16))
      }
      let ox = Float::reinterpret_from_uint(w4)
      let oy = Float::reinterpret_from_uint(w5)
      if !is_finite_f32(ox) {
        raise BasePacketFailed(NonFiniteFloat(ci, 4))
      }
      if !is_finite_f32(oy) {
        raise BasePacketFailed(NonFiniteFloat(ci, 5))
      }
    } else {
      raise BasePacketFailed(UnknownCommandTag(ci, tag))
    }
  }
  if clip_depth != 0 {
    raise InvalidBaseClipStack(UnclosedClipStack(clip_depth))
  }

  let quad_off_i = quad_offset.reinterpret_as_int()
  let quad_count_i = quad_count.reinterpret_as_int()
  for qi = 0; qi < quad_count_i; qi = qi + 1 {
    let q_res = pkt_read_u32_le(bytes, quad_off_i + qi * 64 + 60)
    if q_res != 0U {
      raise BasePacketFailed(NonZeroQuadReserved(qi, q_res))
    }
  }
  (frame_id, cmd_count)
}

///|
/// Strict bijective `NBEX` v1 preflight validator & decoder (`docs/phase2-p211-inspector-spec.md` §2.3):
/// - Empty `sidecar_bytes` validates `base_bytes` via `decode_packet` and returns `(decoded, None)`.
/// - Non-empty `sidecar_bytes` enforces exact frozen order:
///   Stage P1a (legacy base v1 structural + clip balance/depth <= 64) ->
///   Stage P1b (sidecar header magic/version/caps/bounds/frame_id) ->
///   Stage P1.5 (strict base: `viewport <= INT32_MAX`, all 12 `NbQuad` floats finite, sequential full `DrawQuadRange`) ->
///   Stage P2 (synchronized sidecar entries), identically to C `nb_validate_ext_packet`.
pub fn decode_sidecar_ext(
  base_bytes : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
  host_caps : UInt32,
) -> (DecodedPacket, DecodedSidecar?) raise SidecarDecodeError {
  let slen = sidecar_bytes.length()
  if slen == 0 {
    let base = decode_packet(base_bytes) catch {
      err => raise BasePacketFailed(err)
    }
    return (base, None)
  }

  // Stage P1a: Legacy base v1 structural validation (mirrors C nb_validate_packet_v1)
  let (base_frame_id, cmd_count_u32) = validate_legacy_base_p1a(base_bytes)

  // Stage P1b: Sidecar header magic, version, flags/reserved, overflow-free size, frame_id, required_caps
  if slen < sidecar_header_bytes {
    raise TruncatedHeader(slen)
  }
  let magic = pkt_read_u32_le(sidecar_bytes, 0)
  if magic != sidecar_magic {
    raise BadMagic(magic)
  }
  let version = pkt_read_u16_le(sidecar_bytes, 4)
  if version != sidecar_version {
    raise UnsupportedVersion(version)
  }
  let flags = pkt_read_u16_le(sidecar_bytes, 6)
  let frame_id = pkt_read_u32_le(sidecar_bytes, 8)
  let required_caps = pkt_read_u32_le(sidecar_bytes, 12)
  let icon_epoch = pkt_read_u32_le(sidecar_bytes, 16)
  let entry_count = pkt_read_u32_le(sidecar_bytes, 20)
  let total_bytes = pkt_read_u32_le(sidecar_bytes, 24)
  let stop_count = pkt_read_u32_le(sidecar_bytes, 28)
  if (flags != 0U) != ((required_caps & host_cap_visual) != 0U) ||
    (
      stop_count != 0U &&
      (required_caps & (host_cap_box_fill | host_cap_strokes)) == 0U
    ) {
    raise InvalidFlagsOrReserved
  }
  let expected_total = sidecar_header_bytes.to_uint64() +
    entry_count.to_uint64() * sidecar_entry_bytes.to_uint64() +
    stop_count.to_uint64() * sidecar_stop_bytes.to_uint64() +
    flags.to_uint64() * 32UL
  if entry_count > cmd_count_u32 ||
    total_bytes.to_uint64() != expected_total ||
    slen.to_uint64() != expected_total {
    raise InvalidLength(slen, total_bytes)
  }
  if frame_id != base_frame_id {
    raise FrameIdMismatch(frame_id, base_frame_id)
  }
  if (required_caps & host_caps.lnot()) != 0U {
    raise UnsupportedCaps(required_caps, host_caps)
  }

  // Stage P1.5: Strict base-packet decode (viewport <= INT32_MAX, all 12 NbQuad floats finite,
  // full sequential DrawQuadRange coverage; clip balance/depth <= 64 already checked in P1a).
  let base = decode_packet(base_bytes) catch {
    err => raise BasePacketFailed(err)
  }

  // Stage P2: Synchronized base-cmd + sidecar-entry scan
  let entry_count_i = entry_count.reinterpret_as_int()
  let entries : Array[SidecarEntry] = Array(capacity=entry_count_i)
  let clips : OpenClips = { kinds: [], rounded: 0, turned: 0, }
  let mut seen_caps = 0U
  if flags != 0U {
    seen_caps = host_cap_visual
    guard flags <= 4096U else { raise InvalidFlagsOrReserved }
    let mut owner = 0
    let mut vertices = 0
    let mut rule = 0U
    let mut blend = 0U
    let mut prev = -1
    let mut start = 0U
    let mut end = 0U
    let mut count = 0
    let mut skip = 0
    for i in 0..<flags.reinterpret_as_int() {
      if skip > 0 {
        skip -= 1
        continue
      }
      let off = slen - (flags.reinterpret_as_int() - i) * 32
      let word = j => pkt_read_u32_le(sidecar_bytes, off + j * 4)
      let ord = word(0).reinterpret_as_int()
      guard ord >= 0 && ord >= prev && ord < base.cmds.length() else {
        raise InvalidEntryPayload(i)
      }
      // Surface: smoothing (2), tone (9), filters (3). Group: 2, 3, path (4), picture (7/8), projection (5/6).
      if word(1) == 3U ||
        word(1) == 4U ||
        word(1) == 5U ||
        word(1) == 7U ||
        word(1) == 9U {
        if ord != prev {
          vertices = 0
        }
        let f = j => Float::reinterpret_from_uint(word(j))
        let field = j => {
          pkt_read_u32_le(
            sidecar_bytes,
            sidecar_header_bytes + owner * sidecar_entry_bytes + j,
          )
        }
        while owner < entry_count_i && field(0) < word(0) {
          owner += 1
        }
        if word(1) == 9U {
          guard owner < entry_count_i &&
            field(0) == word(0) &&
            field(4) == ext_kind_surface_quad &&
            (ord != prev || pkt_read_u32_le(sidecar_bytes, off - 28) == 2U) &&
            base.cmds[ord] is DrawQuadRange(_, 1U) &&
            word(2) <= 2U &&
            f(5).abs() <= 24 &&
            (word(3) | word(4) | word(6) | word(7)) == 0U else {
            raise InvalidEntryPayload(i)
          }
          count = 0
          prev = ord
          continue
        }
        if word(1) == 7U {
          skip = valid_picture(word, (slen - off) / 32)
          let next = 8 * (skip + 1)
          guard owner < entry_count_i &&
            field(0) == word(0) &&
            field(4) == ext_kind_group &&
            skip > 0 &&
            (
              off + next * 4 == slen ||
              word(next) != word(0) ||
              word(next + 1) == 5U
            ) else {
            raise InvalidEntryPayload(i)
          }
          prev = ord
          continue
        }
        if word(1) == 5U {
          guard owner < entry_count_i &&
            field(0) == word(0) &&
            field(4) == ext_kind_group &&
            off + 64 <= slen &&
            word(8) == word(0) &&
            word(9) == 6U &&
            f(13) == 0 &&
            f(14) == 0 &&
            f(15) == 0 &&
            (off + 64 == slen || word(16) != word(0)) &&
            [2, 3, 4, 5, 6, 7, 10, 11, 12].all(k => f(k).abs() <= 1.0e12) &&
            f(12) + min_f(0, f(10)) + min_f(0, f(11)) > 0 else {
            raise InvalidEntryPayload(i)
          }
          skip = 1
          prev = ord
          continue
        }
        if word(1) == 4U {
          if vertices == 0 {
            rule = word(3)
          }
          guard owner < entry_count_i &&
            field(0) == word(0) &&
            field(4) == ext_kind_group &&
            Float::reinterpret_from_uint(field(16)) <= 8192 &&
            Float::reinterpret_from_uint(field(20)) <= 8192 &&
            vertices < 512 &&
            word(2) <= 1 &&
            (vertices > 0 || word(2) == 1) &&
            rule <= 1 &&
            word(3) == rule &&
            (word(4) | word(5)) == 0 &&
            f(6).abs() <= 16 &&
            f(7).abs() <= 16 else {
            raise InvalidEntryPayload(i)
          }
          vertices += 1
          prev = ord
          continue
        }
        guard vertices == 0 else { raise InvalidEntryPayload(i) }
        count = if ord == prev { count + 1 } else { 1 }
        if count == 1 {
          blend = word(3)
        }
        guard owner < entry_count_i &&
          field(0) == word(0) &&
          count <= 8 &&
          word(3) == blend &&
          blend <= 15 &&
          valid_filter(word(2), f(5), f(6), f(7), word(4)) &&
          (
            field(4) == ext_kind_group ||
            (field(4) == ext_kind_surface_quad && word(2) < 9 && blend == 0)
          ) else {
          raise InvalidEntryPayload(i)
        }
        prev = ord
        continue
      }
      if word(1) == 2U {
        count = 0
        let s = Float::reinterpret_from_uint(word(5))
        guard ord != prev &&
          (
            base.cmds[ord] is DrawQuadRange(_, _) ||
            base.cmds[ord] is PushClip(_, _, _, _, _)
          ) &&
          s > 0 &&
          s <= 1 &&
          (word(2) | word(3) | word(4) | word(6) | word(7)) == 0U else {
          raise InvalidEntryPayload(i)
        }
        prev = ord
        continue
      }
      if ord != prev || word(2) >= end {
        count = 0
      }
      guard count < 4 &&
        (count == 0 || (word(2) == start && word(3) == end)) &&
        base.cmds[ord] is DrawShape(_, _, _, _, _, _, _, _) &&
        word(1) == 1U &&
        word(2) < word(3) &&
        Float::reinterpret_from_uint(word(5)) >= 0 &&
        Float::reinterpret_from_uint(word(5)) <= 100 &&
        Float::reinterpret_from_uint(word(6)).abs() <= 16384 &&
        Float::reinterpret_from_uint(word(7)).abs() <= 16384 else {
        raise InvalidEntryPayload(i)
      }
      start = word(2)
      end = word(3)
      count += 1
      prev = ord
    }
  }
  let mut prev_ordinal = 0U
  let mut next_stop = 0U
  let mut stroke_room = max_frame_strokes
  let mut groups = 0
  let mut blurs = 0
  let mut blur_px = 0L
  let mut ci = 0

  for ei = 0; ei < entry_count_i; ei = ei + 1 {
    let off = sidecar_header_bytes + ei * sidecar_entry_bytes
    let ord = pkt_read_u32_le(sidecar_bytes, off + 0)
    let kind = pkt_read_u32_le(sidecar_bytes, off + 4)
    if ord >= cmd_count_u32 || (ei > 0 && ord <= prev_ordinal) {
      raise InvalidOrdinal(ei, ord)
    }
    let ord_i = ord.reinterpret_as_int()
    while ci < ord_i {
      clips.pass(base.cmds[ci])
      ci = ci + 1
    }

    if kind == ext_kind_rounded_clip {
      seen_caps = seen_caps | host_cap_rounded_clip
      match base.cmds[ord_i] {
        PushClip(_, _, _, _, _) => ()
        _ => raise InvalidEntryTarget(ei, ord)
      }
      let p8 = pkt_read_u32_le(sidecar_bytes, off + 40)
      let p9 = pkt_read_u32_le(sidecar_bytes, off + 44)
      if p8 != 0U || p9 != 0U {
        raise InvalidEntryPayload(ei)
      }
      let x = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 8),
      )
      let y = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 12),
      )
      let w = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 16),
      )
      let h = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 20),
      )
      let rtl = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 24),
      )
      let rtr = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 28),
      )
      let rbr = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 32),
      )
      let rbl = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 36),
      )
      let all_finite = is_finite_f32(x) &&
        is_finite_f32(y) &&
        is_finite_f32(w) &&
        is_finite_f32(h) &&
        is_finite_f32(rtl) &&
        is_finite_f32(rtr) &&
        is_finite_f32(rbr) &&
        is_finite_f32(rbl)
      let valid_dims = w > 0.0 && h > 0.0
      let valid_radii = rtl >= 0.0 &&
        rtr >= 0.0 &&
        rbr >= 0.0 &&
        rbl >= 0.0 &&
        (rtl > 0.0 || rtr > 0.0 || rbr > 0.0 || rbl > 0.0)
      if !all_finite || !valid_dims || !valid_radii {
        raise InvalidEntryPayload(ei)
      }
      if clips.rounded >= max_rounded_clip_depth {
        raise RoundedClipDepthExceeded(ei)
      }
      clips.push(kind)
      ci = ord_i + 1
      entries.push(RoundedClip(ord, x, y, w, h, rtl, rtr, rbr, rbl))
    } else if kind == ext_kind_icon_quad {
      seen_caps = seen_caps | host_cap_r8_icon_atlas
      match base.cmds[ord_i] {
        DrawQuadRange(first, count) if count == 1U => {
          let q = base.quads[first.reinterpret_as_int()]
          if !(q.w > 0.0 && q.h > 0.0) {
            raise InvalidEntryPayload(ei)
          }
        }
        _ => raise InvalidEntryTarget(ei, ord)
      }
      let icon_id = pkt_read_u32_le(sidecar_bytes, off + 8)
      let tint = @nb.Color(pkt_read_u32_le(sidecar_bytes, off + 12))
      let op_word = pkt_read_u32_le(sidecar_bytes, off + 16)
      if icon_id == 0U || op_word >> 16 != 0U {
        raise InvalidEntryPayload(ei)
      }
      for pi = 3; pi < 10; pi = pi + 1 {
        if pkt_read_u32_le(sidecar_bytes, off + 8 + pi * 4) != 0U {
          raise InvalidEntryPayload(ei)
        }
      }
      ci = ord_i + 1
      entries.push(IconQuad(ord, icon_id, tint, op_word))
    } else if kind == ext_kind_surface_quad {
      match base.cmds[ord_i] {
        DrawQuadRange(first, count) if count == 1U => {
          let q = base.quads[first.reinterpret_as_int()]
          if !(q.w > 0.0 && q.h > 0.0) {
            raise InvalidEntryPayload(ei)
          }
        }
        _ => raise InvalidEntryTarget(ei, ord)
      }
      let surface_id = pkt_read_u32_le(sidecar_bytes, off + 8)
      let surface_gen = pkt_read_u32_le(sidecar_bytes, off + 12)
      let op_word = pkt_read_u32_le(sidecar_bytes, off + 16)
      let flags_word = pkt_read_u32_le(sidecar_bytes, off + 20)
      if surface_id == 0U ||
        surface_gen == 0U ||
        op_word >> 16 != 0U ||
        flags_word >> 10 != 0U {
        raise InvalidEntryPayload(ei)
      }
      guard SurfaceFit::from_wire(flags_word & 0xFFU) is Some(fit) else {
        raise InvalidEntryPayload(ei)
      }
      seen_caps = seen_caps | fit.caps()
      let matrix = (required_caps & host_cap_picture_matrix) != 0U &&
        pkt_read_u32_le(sidecar_bytes, off + 24) == 1U
      for pi = (if matrix { 8 } else { 4 }); pi < 10; pi = pi + 1 {
        if pkt_read_u32_le(sidecar_bytes, off + 8 + pi * 4) != 0U {
          raise InvalidEntryPayload(ei)
        }
      }
      ci = ord_i + 1
      if matrix {
        let read = i => {
          Float::reinterpret_from_uint(pkt_read_u32_le(sidecar_bytes, off + i))
        }
        let m : PictureMatrix = {
          brightness: read(28),
          contrast: read(32),
          grayscale: read(36),
        }
        guard m.brightness >= 0 &&
          m.brightness <= 8 &&
          m.contrast >= 0 &&
          m.contrast <= 8 &&
          m.grayscale >= 0 &&
          m.grayscale <= 1 else {
          raise InvalidEntryPayload(ei)
        }
        seen_caps = seen_caps | host_cap_picture_matrix
        entries.push(
          PictureQuad(ord, surface_id, surface_gen, op_word, flags_word, m),
        )
      } else {
        entries.push(
          SurfaceQuad(ord, surface_id, surface_gen, op_word, flags_word),
        )
      }
    } else if kind == ext_kind_fill_quad {
      seen_caps = seen_caps | host_cap_box_fill
      let stops_off = sidecar_header_bytes + entry_count_i * sidecar_entry_bytes
      let on_text = match base.cmds[ord_i] {
        DrawShape(_, _, _, _, _, _, _, _) => true
        DrawQuadRange(first, 1U) => {
          let q = base.quads[first.reinterpret_as_int()]
          guard q.w > 0.0 && q.h > 0.0 else { raise InvalidFill(ei) }
          false
        }
        _ => raise InvalidFill(ei)
      }
      let place = pkt_read_u32_le(sidecar_bytes, off + 36)
      let on_border = !on_text && place == fill_place_border
      guard (place == 0U || on_border) &&
        read_fill_entry(sidecar_bytes, off, stops_off, next_stop, stop_count)
        is Some((shape, stops)) else {
        raise InvalidFill(ei)
      }
      if on_text || on_border {
        // A host that has never seen the bit reads neither of the two.
        guard (required_caps & host_cap_ink_fill) != 0U else {
          raise InvalidFill(ei)
        }
        seen_caps = seen_caps | host_cap_ink_fill
      }
      next_stop = next_stop + stops.length().reinterpret_as_uint()
      ci = ord_i + 1
      entries.push(
        if on_text {
          FillText(ord, shape, stops)
        } else if on_border {
          FillBorder(ord, shape, stops)
        } else {
          FillQuad(ord, shape, stops)
        },
      )
    } else if kind == ext_kind_strokes {
      seen_caps = seen_caps | host_cap_strokes
      let stops_off = sidecar_header_bytes + entry_count_i * sidecar_entry_bytes
      guard base.cmds[ord_i] is DrawQuadRange(first, 1U) &&
        base.quads[first.reinterpret_as_int()] is q &&
        q.w > 0.0 &&
        q.h > 0.0 &&
        read_strokes_entry(
          sidecar_bytes, off, stops_off, next_stop, stop_count, stroke_room,
        )
        is Some((place, run)) else {
        raise InvalidStrokes(ei)
      }
      next_stop = next_stop + (run.count * stroke_slots).reinterpret_as_uint()
      stroke_room -= run.count
      ci = ord_i + 1
      entries.push(Strokes(ord, place, run))
    } else if kind == ext_kind_backdrop_blur {
      seen_caps = seen_caps | host_cap_backdrop_blur
      let vw = base.header.viewport_w_px
      let vh = base.header.viewport_h_px
      blurs = blurs + 1
      guard blurs <= max_backdrop_blurs &&
        clips.turned == 0 &&
        !clips.kinds.contains(ext_kind_group) &&
        base.header.clear_color.a() == 255 &&
        base.cmds[ord_i] is DrawQuadRange(first, 1U) &&
        base.quads[first.reinterpret_as_int()] is q &&
        q.w > 0.0 &&
        q.h > 0.0 &&
        read_blur_entry(sidecar_bytes, off, vw, vh) is Some(blur) else {
        raise InvalidBlur(ei)
      }
      blur_px = blur_px + blur.area()
      guard blur_px <= 2L * vw.to_int64() * vh.to_int64() else {
        raise InvalidBlur(ei)
      }
      ci = ord_i + 1
      entries.push(BackdropBlur(ord, blur))
    } else if kind == ext_kind_shadow {
      let spread = Float::reinterpret_from_uint(
        pkt_read_u32_le(sidecar_bytes, off + 8),
      )
      let inset = pkt_read_u32_le(sidecar_bytes, off + 12)
      guard base.cmds[ord_i] is DrawQuadRange(first, 1U) &&
        base.quads[first.reinterpret_as_int()] is q &&
        q.w > 0.0 &&
        q.h > 0.0 &&
        spread.abs() <= 16777216.0 &&
        inset <= 1U else {
        raise InvalidEntryPayload(ei)
      }
      for i in 2..<10 {
        guard pkt_read_u32_le(sidecar_bytes, off + 8 + i * 4) == 0U else {
          raise InvalidEntryPayload(ei)
        }
      }
      seen_caps = seen_caps | host_cap_shadow
      ci = ord_i + 1
      entries.push(ShadowLayer(ord, spread, inset == 1U))
    } else if kind == ext_kind_group {
      groups += 1
      let p = FixedArray::makei(10, i => {
        Float::reinterpret_from_uint(
          pkt_read_u32_le(sidecar_bytes, off + 8 + 4 * i),
        )
      })
      guard groups <= 64 &&
        base.cmds[ord_i] is PushClip(_, _, _, _, _) &&
        clips.turned == 0 &&
        clips.kinds.filter(k => k == kind).length() < 2 &&
        valid_group(p) else {
        raise InvalidEntryPayload(ei)
      }
      seen_caps = seen_caps | host_cap_group
      clips.push(kind)
      ci = ord_i + 1
      entries.push(Group(ord, p))
    } else if kind == ext_kind_turn {
      seen_caps = seen_caps | host_cap_turn
      guard base.cmds[ord_i] is PushClip(_, _, _, _, _) &&
        clips.turned < max_turn_depth &&
        read_turn_entry(sidecar_bytes, off) is Some(turn) else {
        raise InvalidTurn(ei)
      }
      clips.push(kind)
      ci = ord_i + 1
      entries.push(Turn(ord, turn))
    } else {
      raise UnknownEntryKind(ei, kind)
    }
    prev_ordinal = ord
  }

  if next_stop != stop_count {
    raise InvalidFill(entry_count_i)
  }
  if seen_caps != required_caps {
    raise RequiredCapsMismatch(required_caps, seen_caps)
  }
  let uses_icons = (required_caps & host_cap_r8_icon_atlas) != 0U
  if (!uses_icons && icon_epoch != 0U) || (uses_icons && icon_epoch == 0U) {
    raise InvalidIconEpoch(required_caps, icon_epoch)
  }
  (
    base,
    Some({
      header: {
        version,
        flags,
        frame_id,
        required_caps,
        icon_epoch,
        entry_count,
        total_bytes,
      },
      entries,
    }),
  )
}

///|
let surface_nearest : UInt32 = 0x200U
