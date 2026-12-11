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
pub let host_cap_all : UInt32 = 7U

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
  SurfaceQuad(
    UInt32, // cmd_ordinal -> NB_CMD_DRAW_QUAD_RANGE(first, 1)
    UInt32, // surface_id (> 0)
    UInt32, // surface_gen (> 0)
    UInt32, // opacity_u16 (0..65535)
    UInt32,
  ) // p3: fit (0=Stretch, 1=TopLeft1to1) | (straight_alpha << 8)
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
pub struct SidecarEncoder {
  priv frame_id : UInt32
  priv icon_epoch : UInt32
  priv mut req_caps : UInt32
  priv entries : Array[SidecarEntry]
}

///|
pub fn SidecarEncoder::new(
  frame_id : UInt32,
  icon_epoch : UInt32,
) -> SidecarEncoder {
  { frame_id, icon_epoch, req_caps: 0U, entries: [], }
}

///|
pub fn SidecarEncoder::required_caps(self : SidecarEncoder) -> UInt32 {
  self.req_caps
}

///|
pub fn SidecarEncoder::is_empty(self : SidecarEncoder) -> Bool {
  self.entries.is_empty()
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
  self.req_caps = self.req_caps | host_cap_offscreen_surface
  let op = opacity_u16 & 0xFFFFU
  let flags = fit.to_wire() | (if straight_alpha { 0x100U } else { 0U })
  self.entries.push(
    SurfaceQuad(cmd_ordinal, surface_id, surface_gen, op, flags),
  )
}

///|
/// Serialize the `NBEX` v1 sidecar. Returns an empty 0-byte array when no extension entries exist.
pub fn SidecarEncoder::finish(self : SidecarEncoder) -> FixedArray[Byte] {
  let count = self.entries.length()
  if count == 0 {
    return FixedArray::make(0, b'\x00')
  }
  let total_bytes = sidecar_header_bytes + count * sidecar_entry_bytes
  let buf = FixedArray::make(total_bytes, b'\x00')
  let icon_ep = if (self.req_caps & host_cap_r8_icon_atlas) != 0U {
    self.icon_epoch
  } else {
    0U
  }
  buf.unsafe_write_uint32_le(0, sidecar_magic)
  write_u16_le(buf, 4, sidecar_version)
  write_u16_le(buf, 6, 0U)
  buf.unsafe_write_uint32_le(8, self.frame_id)
  buf.unsafe_write_uint32_le(12, self.req_caps)
  buf.unsafe_write_uint32_le(16, icon_ep)
  buf.unsafe_write_uint32_le(20, count.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(24, total_bytes.reinterpret_as_uint())
  buf.unsafe_write_uint32_le(28, 0U)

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
      SurfaceQuad(ord, sid, sgen, op_u16, flags_u32) => {
        buf.unsafe_write_uint32_le(off + 0, ord)
        buf.unsafe_write_uint32_le(off + 4, ext_kind_surface_quad)
        buf.unsafe_write_uint32_le(off + 8, sid)
        buf.unsafe_write_uint32_le(off + 12, sgen)
        buf.unsafe_write_uint32_le(off + 16, op_u16 & 0xFFFFU)
        buf.unsafe_write_uint32_le(off + 20, flags_u32)
        // p4..p9 remain zero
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
      if w7 >> 16 != 0U {
        raise BasePacketFailed(NonZeroCommandReserved(ci, tag))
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
  let reserved = pkt_read_u32_le(sidecar_bytes, 28)
  if flags != 0U || reserved != 0U {
    raise InvalidFlagsOrReserved
  }
  let expected_total = sidecar_header_bytes.to_uint64() +
    entry_count.to_uint64() * sidecar_entry_bytes.to_uint64()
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
  let clip_is_rounded : Array[Bool] = []
  let mut rounded_depth = 0
  let mut seen_caps = 0U
  let mut prev_ordinal = 0U
  let mut ci = 0
  let cmd_count = base.cmds.length()

  for ei = 0; ei < entry_count_i; ei = ei + 1 {
    let off = sidecar_header_bytes + ei * sidecar_entry_bytes
    let ord = pkt_read_u32_le(sidecar_bytes, off + 0)
    let kind = pkt_read_u32_le(sidecar_bytes, off + 4)
    if ord >= cmd_count_u32 || (ei > 0 && ord <= prev_ordinal) {
      raise InvalidOrdinal(ei, ord)
    }
    let ord_i = ord.reinterpret_as_int()
    while ci < ord_i {
      match base.cmds[ci] {
        PushClip(_, _, _, _, _) => clip_is_rounded.push(false)
        PopClip =>
          match clip_is_rounded.pop() {
            Some(true) => rounded_depth = rounded_depth - 1
            _ => ()
          }
        _ => ()
      }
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
      if rounded_depth >= max_rounded_clip_depth {
        raise RoundedClipDepthExceeded(ei)
      }
      clip_is_rounded.push(true)
      rounded_depth = rounded_depth + 1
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
      seen_caps = seen_caps | host_cap_offscreen_surface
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
        (flags_word & 0x101U.lnot()) != 0U {
        raise InvalidEntryPayload(ei)
      }
      for pi = 4; pi < 10; pi = pi + 1 {
        if pkt_read_u32_le(sidecar_bytes, off + 8 + pi * 4) != 0U {
          raise InvalidEntryPayload(ei)
        }
      }
      ci = ord_i + 1
      entries.push(
        SurfaceQuad(ord, surface_id, surface_gen, op_word, flags_word),
      )
    } else {
      raise UnknownEntryKind(ei, kind)
    }
    prev_ordinal = ord
  }

  while ci < cmd_count {
    match base.cmds[ci] {
      PushClip(_, _, _, _, _) => clip_is_rounded.push(false)
      PopClip =>
        match clip_is_rounded.pop() {
          Some(true) => rounded_depth = rounded_depth - 1
          _ => ()
        }
      _ => ()
    }
    ci = ci + 1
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
/// Cold extension state owned by `SceneColdState` (`docs/phase2-p211-inspector-spec.md` §1.3, §3–§4).
/// Completely absent from `examples/web_preview.wasm`'s call graph.
priv struct SceneExtState {
  icon_sources : Map[UInt64, IconSource]
  resolved_icons : Map[UInt64, UInt32]
  mut resolved_icon_epoch : UInt32
  surface_specs : Map[UInt64, SurfaceSpec]
  mut ext_node_count : Int32
  mut candidate_frame_id : UInt32
  mut candidate_caps_used : UInt32
  mut negotiated_caps : UInt32
  candidate_rclip_child_scissor : Map[UInt64, @nb.Rect]
  accepted_rclip_child_scissor : Map[UInt64, @nb.Rect]
  candidate_rclip_floats : Array[Float]
  candidate_rclip_of : Map[UInt64, UInt32]
  accepted_rclip_floats : Array[Float]
  accepted_rclip_of : Map[UInt64, UInt32]
  captured_rclip_floats : Array[Float]
  hover_latched_rclip_floats : Array[Float]
}

///|
fn SceneExtState::new() -> SceneExtState {
  {
    icon_sources: Map([]),
    resolved_icons: Map([]),
    resolved_icon_epoch: 0U,
    surface_specs: Map([]),
    ext_node_count: 0,
    candidate_frame_id: 0U,
    candidate_caps_used: 0U,
    negotiated_caps: 0U,
    candidate_rclip_child_scissor: Map([]),
    accepted_rclip_child_scissor: Map([]),
    candidate_rclip_floats: [],
    candidate_rclip_of: Map([]),
    accepted_rclip_floats: [],
    accepted_rclip_of: Map([]),
    captured_rclip_floats: [],
    hover_latched_rclip_floats: [],
  }
}

///|
fn SceneColdState::ensure_ext(self : SceneColdState) -> SceneExtState {
  match self.ext {
    Some(e) => e
    None => {
      let e = SceneExtState::new()
      self.ext = Some(e)
      e
    }
  }
}

///|
/// Attach a declarative `IconSource` and logical tint color onto a `Box` node in `FrameArena`.
/// Stored strictly in cold metadata (`ArenaColdData`) so `push_box`/`web_preview.wasm` stay untouched.
pub fn FrameArena::set_icon(
  self : FrameArena,
  node_idx : Int32,
  source : IconSource,
  tint : @nb.Color,
) -> Unit {
  if node_idx < 0 || node_idx >= self.kinds.length() {
    return
  }
  let ac = self.ensure_cold()
  ac.icon_tints[node_idx] = tint.to_uint()
  match ac.icon_sources {
    Some(m) => m[node_idx] = source
    None => {
      let m : Map[Int32, IconSource] = Map([])
      m[node_idx] = source
      ac.icon_sources = Some(m)
    }
  }
}

///|
/// Attach a declarative `SurfaceSpec` onto a `Box` node in `FrameArena` (`docs/phase3-spec.md` §3.3.1).
/// Stored strictly in cold metadata (`ArenaColdData`) so `push_box`/`web_preview.wasm` stay untouched.
pub fn FrameArena::set_surface(
  self : FrameArena,
  node_idx : Int32,
  spec : SurfaceSpec,
) -> Unit {
  if node_idx < 0 || node_idx >= self.kinds.length() {
    return
  }
  let ac = self.ensure_cold()
  match ac.surface_specs {
    Some(m) => m[node_idx] = spec
    None => {
      let m : Map[Int32, SurfaceSpec] = Map([])
      m[node_idx] = spec
      ac.surface_specs = Some(m)
    }
  }
}

///|
fn Scene::slot_has_surface(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          ext.surface_specs.contains(
            pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }),
          )
        None => false
      }
    None => false
  }
}

///|
fn Scene::slot_has_icon(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          ext.icon_sources.contains(
            pack_stable_id({ idx: slot, gen: self.slot_gen[slot], }),
          )
        None => false
      }
    None => false
  }
}

///|
fn Scene::sync_ext_walk(
  self : Scene,
  arena : FrameArena,
  ac : ArenaColdData,
  ext : SceneExtState,
  arena_idx : Int32,
  slot : Int32,
) -> Unit {
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let pk = pack_stable_id(id)
  match ac.icon_sources {
    Some(srcs) =>
      if srcs.get(arena_idx) is Some(src) {
        ext.icon_sources[pk] = src
        match ac.icon_tints.get(arena_idx) {
          Some(tint_u32) => {
            let cur_ts = self.text_styles[slot]
            self.text_styles[slot] = { ..cur_ts, color: @nb.Color(tint_u32), }
          }
          None => ()
        }
      }
    None => ()
  }
  match ac.surface_specs {
    Some(specs) =>
      if specs.get(arena_idx) is Some(spec) {
        ext.surface_specs[pk] = spec
      }
    None => ()
  }
  let mut ac_child = arena.first_child[arena_idx]
  let mut sc_child = self.first_child[slot]
  while ac_child >= 0 && sc_child >= 0 {
    self.sync_ext_walk(arena, ac, ext, ac_child, sc_child)
    ac_child = arena.next_sibling[ac_child]
    sc_child = self.next_sibling[sc_child]
  }
}

///|
/// Synchronize cold P2.11 icon declarations, icon tints (`self.text_styles[slot].color`),
/// and `ext_node_count` after `Scene::reconcile`. Runtime-only; unreachable from `web_preview.wasm`.
fn Scene::sync_ext_after_reconcile(self : Scene, arena : FrameArena) -> Unit {
  let has_arena_icons = match arena.cold {
    Some(ac) =>
      match ac.icon_sources {
        Some(srcs) => !srcs.is_empty()
        None => false
      }
    None => false
  }
  let has_arena_surfaces = match arena.cold {
    Some(ac) =>
      match ac.surface_specs {
        Some(specs) => !specs.is_empty()
        None => false
      }
    None => false
  }
  let mut rounded_count = 0
  for s = 0; s < self.alive.length(); s = s + 1 {
    if self.alive[s] && (self.control_flags[s] & ctrl_clip_rounded) != 0U {
      rounded_count = rounded_count + 1
    }
  }
  if !has_arena_icons && !has_arena_surfaces && rounded_count == 0 {
    match self.cold {
      Some(scold) =>
        match scold.ext {
          Some(ext) => {
            ext.icon_sources.clear()
            ext.resolved_icons.clear()
            ext.surface_specs.clear()
            ext.ext_node_count = 0
          }
          None => ()
        }
      None => ()
    }
    return
  }

  let ext = self.ensure_cold().ensure_ext()
  ext.icon_sources.clear()
  ext.surface_specs.clear()
  if (has_arena_icons || has_arena_surfaces) &&
    arena.root >= 0 &&
    self.is_valid(self.root) {
    match arena.cold {
      Some(ac) => self.sync_ext_walk(arena, ac, ext, arena.root, self.root.idx)
      None => ()
    }
  }
  let mut ext_total = rounded_count
  for pk, _ in ext.icon_sources {
    let id = unpack_stable_id(pk)
    if self.is_valid(id) &&
      (self.control_flags[id.idx] & ctrl_clip_rounded) == 0U {
      ext_total = ext_total + 1
    }
  }
  for pk, _ in ext.surface_specs {
    let id = unpack_stable_id(pk)
    if self.is_valid(id) &&
      (self.control_flags[id.idx] & ctrl_clip_rounded) == 0U &&
      !ext.icon_sources.contains(pk) {
      ext_total = ext_total + 1
    }
  }
  ext.ext_node_count = ext_total
}

///|
/// Number of currently alive nodes using `ctrl_clip_rounded` or an `IconSource`.
pub fn Scene::ext_node_count(self : Scene) -> Int32 {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.ext_node_count
        None => 0
      }
    None => 0
  }
}

///|
/// True iff this frame must route through `Scene::encode_ext` instead of hot `Scene::encode`.
/// Independent of `host_caps` so base-only (`0U`) still emits icon placeholders and square hit parity.
pub fn Scene::needs_ext_encode(self : Scene) -> Bool {
  self.needs_presented_encode() || self.ext_node_count() > 0
}

///|
/// Capabilities negotiated for the last `Accepted` frame.
pub fn Scene::negotiated_caps(self : Scene) -> UInt32 {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.negotiated_caps
        None => 0U
      }
    None => 0U
  }
}

///|
/// Enumerate all currently alive surface nodes `(StableId, SurfaceRef)` for per-consumer
/// `Runtime::poll_surfaces` revision invalidation (`docs/phase3-spec.md` §3.3.3).
pub fn Scene::active_surface_refs(
  self : Scene,
) -> Array[(StableId, SurfaceRef)] {
  let out : Array[(StableId, SurfaceRef)] = []
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          for pk, spec in ext.surface_specs {
            let id = unpack_stable_id(pk)
            if self.is_valid(id) {
              out.push((id, spec.surface))
            }
          }
        None => ()
      }
    None => ()
  }
  out
}

///|
/// Enumerate all currently alive icon nodes `(StableId, IconSource)` for host/port resolution.
pub fn Scene::active_icon_sources(
  self : Scene,
) -> Array[(StableId, IconSource)] {
  let out : Array[(StableId, IconSource)] = []
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          for pk, src in ext.icon_sources {
            let id = unpack_stable_id(pk)
            if self.is_valid(id) {
              out.push((id, src))
            }
          }
        None => ()
      }
    None => ()
  }
  out
}

///|
/// Supply resolved host icon handles (`pack_stable_id(id) -> icon_id`) and `icon_epoch` before `encode_ext`.
pub fn Scene::set_resolved_icons(
  self : Scene,
  resolved : Map[UInt64, UInt32],
  icon_epoch : UInt32,
) -> Unit {
  if resolved.is_empty() && self.ext_node_count() == 0 {
    match self.cold {
      Some(scold) =>
        match scold.ext {
          Some(ext) => {
            ext.resolved_icons.clear()
            ext.resolved_icon_epoch = icon_epoch
          }
          None => ()
        }
      None => ()
    }
    return
  }
  let ext = self.ensure_cold().ensure_ext()
  ext.resolved_icons.clear()
  for pk, icon_id in resolved {
    ext.resolved_icons[pk] = icon_id
  }
  ext.resolved_icon_epoch = icon_epoch
}

///|
/// Convenience helper for engine tests/callers: resolve all active icon nodes directly via an `IconPort`.
pub fn[P : IconPort] Scene::resolve_icons_with_port(
  self : Scene,
  port : P,
) -> Unit {
  let active = self.active_icon_sources()
  let ep = port.icon_epoch()
  let resolved : Map[UInt64, UInt32] = Map([])
  for pair in active {
    let (id, src) = pair
    match port.resolve_icon(src) {
      Some(m) =>
        if m.icon_id > 0U && m.icon_epoch == ep {
          resolved[pack_stable_id(id)] = m.icon_id
        } else if m.icon_id > 0U {
          port.release_icon(m.icon_id, m.icon_epoch)
        }
      None => ()
    }
  }
  self.set_resolved_icons(resolved, ep)
}

///|
fn Scene::discard_ext_candidates(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          ext.candidate_frame_id = 0U
          ext.candidate_caps_used = 0U
          ext.candidate_rclip_child_scissor.clear()
          ext.candidate_rclip_floats.clear()
          ext.candidate_rclip_of.clear()
        }
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::commit_ext_accepted(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          if ext.candidate_frame_id == self.frame_id && self.frame_id != 0U {
            ext.negotiated_caps = ext.candidate_caps_used
            ext.accepted_rclip_child_scissor.clear()
            for pk, r in ext.candidate_rclip_child_scissor {
              ext.accepted_rclip_child_scissor[pk] = r
            }
            ext.accepted_rclip_floats.clear()
            for f in ext.candidate_rclip_floats {
              ext.accepted_rclip_floats.push(f)
            }
            ext.accepted_rclip_of.clear()
            for pk, packed in ext.candidate_rclip_of {
              ext.accepted_rclip_of[pk] = packed
            }
          } else {
            // This Accepted frame was encoded by plain Scene::encode (or had no valid ext encode
            // for self.frame_id): clear accepted ext geometry so visible square geometry matches hits.
            ext.negotiated_caps = host_cap_none
            ext.accepted_rclip_child_scissor.clear()
            ext.accepted_rclip_floats.clear()
            ext.accepted_rclip_of.clear()
          }
          ext.candidate_frame_id = 0U
          ext.candidate_caps_used = 0U
          ext.candidate_rclip_child_scissor.clear()
          ext.candidate_rclip_floats.clear()
          ext.candidate_rclip_of.clear()
        }
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::accepted_rclip_child_scissor_for(
  self : Scene,
  pk : UInt64,
) -> @nb.Rect? {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.accepted_rclip_child_scissor.get(pk)
        None => None
      }
    None => None
  }
}

///|
fn clamp_d_ext(v : Double, lo : Double, hi : Double) -> Double {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

///|
/// Exact 4-corner rounded-rectangle SDF admission test matching MSL `sd_rounded_box <= 0.0`
/// (`docs/phase2-p211-inspector-spec.md` §3.3).
pub fn point_in_rounded_rect(
  x : Float,
  y : Float,
  bx : Float,
  by : Float,
  bw : Float,
  bh : Float,
  r_tl : Float,
  r_tr : Float,
  r_br : Float,
  r_bl : Float,
) -> Bool {
  if bw <= 0.0 || bh <= 0.0 {
    return false
  }
  let xd = x.to_double()
  let yd = y.to_double()
  let hx = bw.to_double() * 0.5
  let hy = bh.to_double() * 0.5
  let px = xd - (bx.to_double() + hx)
  let py = yd - (by.to_double() + hy)
  let raw_r = if px >= 0.0 {
    if py >= 0.0 {
      r_br.to_double()
    } else {
      r_tr.to_double()
    }
  } else if py >= 0.0 {
    r_bl.to_double()
  } else {
    r_tl.to_double()
  }
  let half_min = if hx < hy { hx } else { hy }
  let r = clamp_d_ext(raw_r, 0.0, half_min)
  let ax = if px < 0.0 { -px } else { px }
  let ay = if py < 0.0 { -py } else { py }
  let qx = ax - hx + r
  let qy = ay - hy + r
  let dx = if qx > 0.0 { qx } else { 0.0 }
  let dy = if qy > 0.0 { qy } else { 0.0 }
  let m = if qx > qy { qx } else { qy }
  let inner = if m < 0.0 { m } else { 0.0 }
  let sdf = (dx * dx + dy * dy).sqrt() + inner - r
  sdf <= 0.0
}

///|
fn point_in_rclip_floats(
  floats : Array[Float],
  start_shape : Int32,
  count : Int32,
  x : Float,
  y : Float,
) -> Bool {
  if count <= 0 {
    return true
  }
  let end_f = (start_shape + count) * 8
  if start_shape < 0 || end_f > floats.length() {
    return true
  }
  for si = 0; si < count; si = si + 1 {
    let base = (start_shape + si) * 8
    if !point_in_rounded_rect(
        x,
        y,
        floats[base + 0],
        floats[base + 1],
        floats[base + 2],
        floats[base + 3],
        floats[base + 4],
        floats[base + 5],
        floats[base + 6],
        floats[base + 7],
      ) {
      return false
    }
  }
  true
}

///|
fn Scene::point_in_rclip_for_id(
  self : Scene,
  id : StableId,
  x : Float,
  y : Float,
) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          match ext.accepted_rclip_of.get(pack_stable_id(id)) {
            Some(packed) => {
              let start_shape = (packed >> 4).reinterpret_as_int()
              let count = (packed & 0xFU).reinterpret_as_int()
              point_in_rclip_floats(
                ext.accepted_rclip_floats,
                start_shape,
                count,
                x,
                y,
              )
            }
            None => true
          }
        None => true
      }
    None => true
  }
}

///|
fn Scene::copy_rclip_shapes_for_id(
  self : Scene,
  id : StableId,
  dst : Array[Float],
) -> Unit {
  dst.clear()
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          match ext.accepted_rclip_of.get(pack_stable_id(id)) {
            Some(packed) => {
              let start_shape = (packed >> 4).reinterpret_as_int()
              let count = (packed & 0xFU).reinterpret_as_int()
              let base = start_shape * 8
              let n_floats = count * 8
              if base >= 0 &&
                base + n_floats <= ext.accepted_rclip_floats.length() {
                for i = 0; i < n_floats; i = i + 1 {
                  dst.push(ext.accepted_rclip_floats[base + i])
                }
              }
            }
            None => ()
          }
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::snapshot_captured_rclip(self : Scene, id : StableId) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          self.copy_rclip_shapes_for_id(id, ext.captured_rclip_floats)
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::clear_captured_rclip(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.captured_rclip_floats.clear()
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::point_in_captured_rclip(self : Scene, x : Float, y : Float) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          let count = ext.captured_rclip_floats.length() / 8
          point_in_rclip_floats(ext.captured_rclip_floats, 0, count, x, y)
        }
        None => true
      }
    None => true
  }
}

///|
fn Scene::snapshot_hover_latched_rclip(self : Scene, id : StableId) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) =>
          self.copy_rclip_shapes_for_id(id, ext.hover_latched_rclip_floats)
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::clear_hover_latched_rclip(self : Scene) -> Unit {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => ext.hover_latched_rclip_floats.clear()
        None => ()
      }
    None => ()
  }
}

///|
fn Scene::point_in_hover_latched_rclip(
  self : Scene,
  x : Float,
  y : Float,
) -> Bool {
  match self.cold {
    Some(scold) =>
      match scold.ext {
        Some(ext) => {
          let count = ext.hover_latched_rclip_floats.length() / 8
          point_in_rclip_floats(ext.hover_latched_rclip_floats, 0, count, x, y)
        }
        None => true
      }
    None => true
  }
}

///|
/// Single unified Runtime-only hit admission predicate honoring both rectangular scissor/bounds
/// and identity-keyed frozen rounded clip chains (`docs/phase2-p211-inspector-spec.md` §3.3).
pub fn Scene::hit_admits_ext(
  self : Scene,
  e : AcceptedHitEntry,
  x_pt : Float,
  y_pt : Float,
) -> Bool {
  point_in_rect(x_pt, y_pt, e.clip) &&
  point_in_rect(x_pt, y_pt, e.rect) &&
  self.point_in_rclip_for_id(e.id, x_pt, y_pt)
}

///|
fn Scene::hit_test_entry_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action : Bool,
  require_scrollable : Bool,
) -> AcceptedHitEntry? {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if require_action && !e.has_action {
      continue
    }
    if require_scrollable && !e.scrollable {
      continue
    }
    if self.hit_admits_ext(e, x, y) {
      return Some(e)
    }
  }
  None
}

///|
/// Runtime-only hit test over frozen last-`Accepted` snapshot honoring rounded clip chains.
pub fn Scene::hit_test_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action~ : Bool = false,
) -> StableId {
  match self.hit_test_entry_accepted_ext(x_pt, y_pt, require_action, false) {
    Some(e) => e.id
    None => StableId::invalid()
  }
}

///|
fn Scene::hit_test_click_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> HitProbe {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !self.hit_admits_ext(e, x, y) {
      continue
    }
    if (e.control_flags & ctrl_disabled) != 0U {
      return BlockedDisabled
    }
    if e.has_action {
      return Hit(e)
    }
  }
  Miss
}

///|
fn Scene::hit_test_focus_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> HitProbe {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !self.hit_admits_ext(e, x, y) {
      continue
    }
    if (e.control_flags & ctrl_disabled) != 0U {
      return BlockedDisabled
    }
    if (e.control_flags & ctrl_focusable) != 0U {
      return Hit(e)
    }
  }
  Miss
}

///|
fn Scene::hit_test_interactive_accepted_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> AcceptedHitEntry? {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    let interactive = e.has_action ||
      (e.control_flags & (ctrl_focusable | ctrl_disabled)) != 0U ||
      e.has_style_deltas
    if !interactive {
      continue
    }
    if self.hit_admits_ext(e, x, y) {
      return Some(e)
    }
  }
  None
}

///|
fn Scene::refresh_hover_ext(self : Scene) -> Bool {
  if self.is_hover_suppressed() || !self.has_pointer_pos {
    return self.set_hovered(StableId::invalid())
  }
  let target = match
    self.hit_test_interactive_accepted_ext(
      self.last_pointer_x,
      self.last_pointer_y,
    ) {
    Some(e) =>
      if (e.control_flags & ctrl_disabled) != 0U {
        StableId::invalid()
      } else {
        e.id
      }
    None => StableId::invalid()
  }
  self.set_hovered(target)
}

///|
/// Runtime-only pointer dispatcher honoring rounded clip admission and value-copied captured
/// rounded-clip shapes across `Down` -> `Move` -> `Up` (even across intervening `Accepted` frames).
/// Unreachable from `examples/web_preview.wasm`.
pub fn Scene::apply_pointer_ext(
  self : Scene,
  seq_id : UInt32,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
) -> PointerOutcome {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  match phase {
    Down => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      match self.hit_test_focus_accepted_ext(x, y) {
        Hit(fe) =>
          if self.is_valid(fe.id) {
            let _ = self.set_focused(fe.id, false)
          }
        BlockedDisabled => ()
        Miss => {
          let _ = self.set_focused(StableId::invalid(), false)
        }
      }
      match self.hit_test_click_accepted_ext(x, y) {
        BlockedDisabled => {
          self.clear_pointer_capture()
          self.clear_captured_rclip()
          let _ = self.set_hovered(StableId::invalid())
          NoOp
        }
        Hit(e) => {
          let prev_cap = self.captured_pointer
          self.captured_pointer = e.id
          self.captured_seq_id = seq_id
          self.captured_rect = e.rect
          self.captured_clip = e.clip
          self.captured_action_scope = e.action_scope
          self.captured_action_slot = e.action_slot
          self.captured_control_flags = e.control_flags
          self.captured_text_origin_x = e.text_origin_x
          self.captured_text_origin_y = e.text_origin_y
          self.captured_inner_clip = e.inner_clip
          self.pointer_in_captured = true
          self.snapshot_captured_rclip(e.id)
          let _ = self.sync_id_and_mark_paint(prev_cap)
          let _ = self.sync_id_and_mark_paint(e.id)
          let _ = self.refresh_hover_ext()
          if (e.control_flags & ctrl_text_input) != 0U {
            TextInputDown(
              e.id,
              x,
              y,
              e.text_origin_x,
              e.text_origin_y,
              e.inner_clip,
            )
          } else {
            Captured(e.id, e.action_scope, e.action_slot)
          }
        }
        Miss =>
          match self.hit_test_interactive_accepted_ext(x, y) {
            Some(se) if (se.control_flags & ctrl_disabled) == 0U &&
              (
                (se.control_flags & ctrl_text_input) != 0U ||
                se.has_style_deltas
              ) => {
              let prev_cap = self.captured_pointer
              self.captured_pointer = se.id
              self.captured_seq_id = seq_id
              self.captured_rect = se.rect
              self.captured_clip = se.clip
              self.captured_action_scope = -1
              self.captured_action_slot = -1
              self.captured_control_flags = se.control_flags
              self.captured_text_origin_x = se.text_origin_x
              self.captured_text_origin_y = se.text_origin_y
              self.captured_inner_clip = se.inner_clip
              self.pointer_in_captured = true
              self.snapshot_captured_rclip(se.id)
              let _ = self.sync_id_and_mark_paint(prev_cap)
              let _ = self.sync_id_and_mark_paint(se.id)
              let _ = self.refresh_hover_ext()
              if (se.control_flags & ctrl_text_input) != 0U {
                TextInputDown(
                  se.id,
                  x,
                  y,
                  se.text_origin_x,
                  se.text_origin_y,
                  se.inner_clip,
                )
              } else {
                NoOp
              }
            }
            _ => {
              self.clear_pointer_capture()
              self.clear_captured_rclip()
              self.captured_seq_id = seq_id
              let _ = self.refresh_hover_ext()
              NoOp
            }
          }
      }
    }
    Move => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if self.captured_pointer.is_present() {
        let inside = point_in_rect(x, y, self.captured_rect) &&
          point_in_rect(x, y, self.captured_clip) &&
          self.point_in_captured_rclip(x, y)
        if inside != self.pointer_in_captured {
          self.pointer_in_captured = inside
          let _ = self.sync_id_and_mark_paint(self.captured_pointer)
        }
        if (self.captured_control_flags & ctrl_text_input) != 0U {
          let _ = self.refresh_hover_ext()
          return TextInputDrag(
            self.captured_pointer,
            x,
            y,
            self.captured_text_origin_x,
            self.captured_text_origin_y,
            self.captured_inner_clip,
          )
        }
      }
      let _ = self.refresh_hover_ext()
      NoOp
    }
    Up => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if seq_id == 0U || seq_id != self.captured_seq_id {
        let _ = self.refresh_hover_ext()
        return NoOp
      }
      let cap = self.captured_pointer
      let cap_rect = self.captured_rect
      let cap_clip = self.captured_clip
      let cap_scope = self.captured_action_scope
      let cap_slot = self.captured_action_slot
      let cap_flags = self.captured_control_flags
      let cap_rclip_ok = self.point_in_captured_rclip(x, y)
      self.clear_pointer_capture()
      self.clear_captured_rclip()
      let _ = self.refresh_hover_ext()
      if (cap_flags & ctrl_text_input) != 0U {
        return NoOp
      }
      guard cap.is_present() && cap_slot >= 0 else { return NoOp }
      if self.is_valid(cap) &&
        (self.control_flags[cap.idx] & ctrl_disabled) != 0U {
        return NoOp
      }
      if point_in_rect(x, y, cap_rect) &&
        point_in_rect(x, y, cap_clip) &&
        cap_rclip_ok {
        ClickCompleted(cap, cap_scope, cap_slot)
      } else {
        NoOp
      }
    }
    Cancel =>
      if seq_id != 0U && seq_id == self.captured_seq_id {
        self.clear_pointer_capture()
        self.clear_captured_rclip()
        Cancelled
      } else {
        NoOp
      }
  }
}

///|
/// Runtime-only scroll dispatcher honoring rounded clip admission (`docs/phase2-p211-inspector-spec.md` §3.3).
/// Unreachable from `examples/web_preview.wasm`.
pub fn Scene::apply_scroll_ext(
  self : Scene,
  now_ns : UInt64,
  phase : ScrollPhase,
  momentum_phase : MomentumPhase,
  precise : Bool,
  x_pt : Float,
  y_pt : Float,
  dx_pt : Float,
  dy_pt : Float,
) -> Bool {
  if phase is Cancelled {
    self.precise_settle_slot = -1
    self.precise_settle_deadline_ns = 0UL
    self.os_momentum_active = false
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_target = StableId::invalid()
    self.flush_other_scroll_settled(-1)
    let _ = self.refresh_hover_ext()
    return false
  }

  let hit_entry = self.hit_test_entry_accepted_ext(x_pt, y_pt, false, true)
  let hit_slot = match hit_entry {
    Some(e) => if self.is_valid(e.id) { e.id.idx } else { -1 }
    None => -1
  }

  let moved = match hit_entry {
    Some(e) =>
      if self.is_valid(e.id) {
        let m = self.scroll_slot_by(e.id.idx, dx_pt, dy_pt)
        if m {
          self.scroll_pending_scope[e.id.idx] = e.action_scope
          self.scroll_pending_slot[e.id.idx] = e.action_slot
        }
        m
      } else {
        false
      }
    None => false
  }

  let mut owner_slot = -1
  match momentum_phase {
    Began | Changed => {
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.os_momentum_active = true
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      owner_slot = if hit_slot >= 0 {
        hit_slot
      } else {
        self.last_scrolled_slot
      }
    }
    Ended => {
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.os_momentum_active = false
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      owner_slot = -1
    }
    None => {
      self.os_momentum_active = false
      if precise {
        self.inertia_vx = 0.0
        self.inertia_vy = 0.0
        self.inertia_target = StableId::invalid()
        if phase is Began || phase is Changed {
          self.precise_settle_slot = -1
          self.precise_settle_deadline_ns = 0UL
          owner_slot = hit_slot
        } else {
          let settle_slot = if hit_slot >= 0 {
            hit_slot
          } else {
            self.last_scrolled_slot
          }
          if settle_slot >= 0 &&
            settle_slot < self.scroll_pending_settle.length() &&
            self.scroll_pending_settle[settle_slot] {
            self.precise_settle_slot = settle_slot
            self.precise_settle_deadline_ns = now_ns + precise_settle_grace_ns
            owner_slot = settle_slot
          } else {
            self.precise_settle_slot = -1
            self.precise_settle_deadline_ns = 0UL
            owner_slot = -1
          }
        }
      } else {
        self.precise_settle_slot = -1
        self.precise_settle_deadline_ns = 0UL
        if moved && hit_slot >= 0 {
          let vx = @nb.sanitize_float(dx_pt) * (8.0 : Float)
          let vy = @nb.sanitize_float(dy_pt) * (8.0 : Float)
          if vx.abs() >= (0.5 : Float) || vy.abs() >= (0.5 : Float) {
            self.inertia_target = {
              idx: hit_slot,
              gen: self.slot_gen[hit_slot],
            }
            self.inertia_vx = vx
            self.inertia_vy = vy
            self.inertia_last_ns = now_ns
            owner_slot = hit_slot
          } else {
            self.inertia_vx = 0.0
            self.inertia_vy = 0.0
            self.inertia_target = StableId::invalid()
            owner_slot = -1
          }
        } else if self.has_active_scroll_inertia() {
          owner_slot = self.inertia_target.idx
        } else {
          owner_slot = -1
        }
      }
    }
  }

  self.flush_other_scroll_settled(owner_slot)
  let _ = self.refresh_hover_ext()
  moved
}

///|
/// Single-producer presentation + capability-negotiated `NBEX` v1 encoder
/// (`docs/phase2-p211-inspector-spec.md` §3.1, §4.1).
/// Returns `(base_v1_bytes, sidecar_bytes, sidecar_required_caps)`.
/// Freezes both intersected child hardware scissors (`candidate_rclip_child_scissor`) and
/// unsnapped rounded clip chains (`candidate_rclip_of` / `candidate_rclip_floats`) to be
/// atomically promoted strictly on `SubmitResult::Accepted`.
pub fn Scene::encode_ext(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color : @nb.Color,
  effective_caps : UInt32,
) -> (FixedArray[Byte], FixedArray[Byte], UInt32) raise PacketError {
  let clean_scale = @nb.sanitize_float(scale_factor)
  let scale : Float = if clean_scale > 0.0 { clean_scale } else { 1.0 }
  let vw_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_w_pt)), scale)
  let vh_px = snap_edge_px(max_f(0.0, @nb.sanitize_float(viewport_h_pt)), scale)
  let vw_i64 = vw_px.to_int64()
  let vh_i64 = vh_px.to_int64()
  let fid = self.next_frame_id()
  let enc = PacketEncoder::new(fid, vw_px, vh_px, scale, clear_color)

  let scold = self.ensure_cold()
  let st_opt = scold.springs
  let ext = scold.ensure_ext()
  ext.candidate_frame_id = 0U
  ext.candidate_caps_used = effective_caps
  ext.candidate_rclip_child_scissor.clear()
  ext.candidate_rclip_floats.clear()
  ext.candidate_rclip_of.clear()

  let sidecar = SidecarEncoder::new(fid, ext.resolved_icon_epoch)
  let active_rclips : Array[Float] = []

  if self.is_valid(self.root) {
    self.encode_node_ext(
      self.root.idx,
      0.0,
      0.0,
      Affine2D::identity(),
      1.0,
      st_opt,
      ext,
      effective_caps,
      scale,
      vw_i64,
      vh_i64,
      0L,
      0L,
      vw_i64,
      vh_i64,
      active_rclips,
      enc,
      sidecar,
    )
  }

  let base_bytes = enc.finish()
  let sidecar_bytes = sidecar.finish()
  // Stamp candidate_frame_id strictly after both base and sidecar finish without raising.
  ext.candidate_frame_id = fid
  (base_bytes, sidecar_bytes, sidecar.required_caps())
}

///|
fn Scene::encode_node_ext(
  self : Scene,
  slot : Int32,
  parent_layout_x : Double,
  parent_layout_y : Double,
  parent_m : Affine2D,
  parent_opacity : Float,
  st_opt : SpringState?,
  ext : SceneExtState,
  effective_caps : UInt32,
  scale : Float,
  vw_px : Int64,
  vh_px : Int64,
  clip_x0 : Int64,
  clip_y0 : Int64,
  clip_x1 : Int64,
  clip_y1 : Int64,
  active_rclips : Array[Float],
  enc : PacketEncoder,
  sidecar : SidecarEncoder,
) -> Unit raise PacketError {
  let r = self.rects[slot]
  let abs_x = parent_layout_x + r.x.to_double()
  let abs_y = parent_layout_y + r.y.to_double()
  let w_d = r.w.to_double()
  let h_d = r.h.to_double()
  let xforms_opt = match st_opt {
    Some(st) => Some(st.candidate_local_xforms)
    None => None
  }
  let m = match self.local_xform_from(xforms_opt, slot) {
    Some(lxf) => compose_node_affine(parent_m, abs_x, abs_y, w_d, h_d, lxf)
    None => parent_m
  }

  let rp = self.candidate_paint_for(st_opt, slot)
  let own_op = @nb.sanitize_float(rp.opacity).clamp(min=0.0, max=1.0)
  let eff_opacity : Float = (parent_opacity * own_op).clamp(min=0.0, max=1.0)
  if eff_opacity <= 0.0 {
    return
  }

  let scale_d = scale.to_double()
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]
  let bw_pt = max_f(0.0, @nb.sanitize_float(st.border_width))
  let bw_d = bw_pt.to_double()
  let min_ms_d = if m.sx <= m.sy { m.sx } else { m.sy }
  let min_ms_f = Float::from_double(min_ms_d)
  let msx_f = Float::from_double(m.sx)
  let msy_f = Float::from_double(m.sy)

  let (px0_pt, py0_pt, pw_pt, ph_pt) = m.map_rect_d(abs_x, abs_y, w_d, h_d)
  let px0 = snap_edge_px_i64_d(px0_pt, scale_d)
  let py0 = snap_edge_px_i64_d(py0_pt, scale_d)
  let px1 = snap_edge_px_i64_d(px0_pt + pw_pt, scale_d)
  let py1 = snap_edge_px_i64_d(py0_pt + ph_pt, scale_d)
  let pw = if px1 > px0 { px1 - px0 } else { 0L }
  let ph = if py1 > py0 { py1 - py0 } else { 0L }

  let pk = pack_stable_id({ idx: slot, gen: self.slot_gen[slot], })
  let cap_rclip_on = (effective_caps & host_cap_rounded_clip) != 0U
  let is_opt_in_rounded = (flags & ctrl_clip_rounded) != 0U

  // Record node's own rounded-clip hit chain: active ancestor inner shapes (<= 8) + optional own outer shape.
  let anc_count = active_rclips.length() / 8
  let mut has_own_outer = false
  let mut own_x : Float = 0.0
  let mut own_y : Float = 0.0
  let mut own_w : Float = 0.0
  let mut own_h : Float = 0.0
  let mut own_rtl : Float = 0.0
  let mut own_rtr : Float = 0.0
  let mut own_rbr : Float = 0.0
  let mut own_rbl : Float = 0.0
  if cap_rclip_on && is_opt_in_rounded && pw > 0L && ph > 0L {
    let ow_l = pw.to_double() / scale_d
    let oh_l = ph.to_double() / scale_d
    let half_min_l = (if ow_l < oh_l { ow_l } else { oh_l }) * 0.5
    let rtl_l = clamp_d_ext(
      max_d(0.0, rp.radius.tl.to_double() * min_ms_d),
      0.0,
      half_min_l,
    )
    let rtr_l = clamp_d_ext(
      max_d(0.0, rp.radius.tr.to_double() * min_ms_d),
      0.0,
      half_min_l,
    )
    let rbr_l = clamp_d_ext(
      max_d(0.0, rp.radius.br.to_double() * min_ms_d),
      0.0,
      half_min_l,
    )
    let rbl_l = clamp_d_ext(
      max_d(0.0, rp.radius.bl.to_double() * min_ms_d),
      0.0,
      half_min_l,
    )
    if rtl_l > 0.0 || rtr_l > 0.0 || rbr_l > 0.0 || rbl_l > 0.0 {
      has_own_outer = true
      own_x = Float::from_double(px0.to_double() / scale_d)
      own_y = Float::from_double(py0.to_double() / scale_d)
      own_w = Float::from_double(ow_l)
      own_h = Float::from_double(oh_l)
      own_rtl = Float::from_double(rtl_l)
      own_rtr = Float::from_double(rtr_l)
      own_rbr = Float::from_double(rbr_l)
      own_rbl = Float::from_double(rbl_l)
    }
  }
  let total_rclips = anc_count + (if has_own_outer { 1 } else { 0 })
  if total_rclips > 0 {
    let start_shape = ext.candidate_rclip_floats.length() / 8
    for f in active_rclips {
      ext.candidate_rclip_floats.push(f)
    }
    if has_own_outer {
      ext.candidate_rclip_floats.push(own_x)
      ext.candidate_rclip_floats.push(own_y)
      ext.candidate_rclip_floats.push(own_w)
      ext.candidate_rclip_floats.push(own_h)
      ext.candidate_rclip_floats.push(own_rtl)
      ext.candidate_rclip_floats.push(own_rtr)
      ext.candidate_rclip_floats.push(own_rbr)
      ext.candidate_rclip_floats.push(own_rbl)
    }
    ext.candidate_rclip_of[pk] = (start_shape.reinterpret_as_uint() << 4) |
      (total_rclips.reinterpret_as_uint() & 0xFU)
  }

  let surface_opt : SurfaceSpec? = if ext.surface_specs.is_empty() {
    None
  } else {
    ext.surface_specs.get(pk)
  }
  if rp.has_quad && surface_opt is None {
    let quad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: rp.radius.tl * min_ms_f * scale,
      r_tr: rp.radius.tr * min_ms_f * scale,
      r_br: rp.radius.br * min_ms_f * scale,
      r_bl: rp.radius.bl * min_ms_f * scale,
      fill: rp.bg,
      border: rp.border_color,
      border_width: bw_pt * min_ms_f * scale,
      shadow_blur: rp.shadow_blur_pt * min_ms_f * scale,
      shadow: rp.shadow_color,
      shadow_offset_y: rp.shadow_offset_y_pt * msy_f * scale,
      shadow_offset_x: rp.shadow_offset_x_pt * msx_f * scale,
    }
    let scaled = sanitize_quad(quad, eff_opacity)
    if scaled.w > 0.0 && scaled.h > 0.0 && !quad_is_fully_transparent(scaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(scaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        enc.push_quad(quad, eff_opacity)
      }
    }
  }

  // Controlled host offscreen surface quad (`docs/phase3-spec.md` §3.3.1):
  // NEVER culled because placeholder `bg` is transparent; carries presented radii for `surfacePSO`.
  match surface_opt {
    Some(spec) if pw > 0L && ph > 0L => {
      let sx0 = px0.to_double()
      let sy0 = py0.to_double()
      let sx1 = (px0 + pw).to_double()
      let sy1 = (py0 + ph).to_double()
      if rect_intersects_clip_i64(
          sx0, sy0, sx1, sy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        let squad : NbQuad = {
          x: Float::from_double(sx0),
          y: Float::from_double(sy0),
          w: Float::from_double(pw.to_double()),
          h: Float::from_double(ph.to_double()),
          r_tl: rp.radius.tl * min_ms_f * scale,
          r_tr: rp.radius.tr * min_ms_f * scale,
          r_br: rp.radius.br * min_ms_f * scale,
          r_bl: rp.radius.bl * min_ms_f * scale,
          fill: rp.bg,
          border: @nb.Color::transparent(),
          border_width: 0.0,
          shadow_blur: 0.0,
          shadow: @nb.Color::transparent(),
          shadow_offset_y: 0.0,
          shadow_offset_x: 0.0,
        }
        let cap_surface_on = (effective_caps & host_cap_offscreen_surface) != 0U
        if cap_surface_on && spec.surface.is_valid() {
          let ord = enc.push_surface_quad(squad, eff_opacity)
          if ord >= 0 {
            let op_u16 = (eff_opacity.clamp(min=0.0, max=1.0) *
              (65535.0 : Float))
              .round()
              .to_int()
              .clamp(min=0, max=65535)
              .reinterpret_as_uint()
            sidecar.push_surface_quad(
              ord.reinterpret_as_uint(),
              spec.surface.id,
              spec.surface.gen,
              op_u16,
              spec.fit,
              straight_alpha=spec.straight_alpha,
            )
          }
        } else {
          enc.push_quad(squad, eff_opacity)
        }
      }
    }
    _ => ()
  }

  // Declarative R8 icon box (`docs/phase2-p211-inspector-spec.md` §4.1)
  if ext.icon_sources.contains(pk) && pw > 0L && ph > 0L {
    let tint = if rp.has_text_color {
      rp.text_color
    } else {
      self.text_styles[slot].color
    }
    let iquad : NbQuad = {
      x: Float::from_double(px0.to_double()),
      y: Float::from_double(py0.to_double()),
      w: Float::from_double(pw.to_double()),
      h: Float::from_double(ph.to_double()),
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: tint,
      border: @nb.Color::transparent(),
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    }
    let iscaled = sanitize_quad(iquad, eff_opacity)
    if iscaled.w > 0.0 && iscaled.h > 0.0 && !quad_is_fully_transparent(iscaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(iscaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        let cap_icon_on = (effective_caps & host_cap_r8_icon_atlas) != 0U
        match ext.resolved_icons.get(pk) {
          Some(icon_id) if cap_icon_on &&
            icon_id > 0U &&
            ext.resolved_icon_epoch > 0U => {
            let ord = enc.push_icon_quad(iquad, eff_opacity)
            if ord >= 0 {
              let op_u16 = (eff_opacity.clamp(min=0.0, max=1.0) *
                (65535.0 : Float))
                .round()
                .to_int()
                .clamp(min=0, max=65535)
                .reinterpret_as_uint()
              sidecar.push_icon_quad(
                ord.reinterpret_as_uint(),
                icon_id,
                tint,
                op_u16,
              )
            }
          }
          _ => enc.push_quad(iquad, eff_opacity)
        }
      }
    }
  }

  let ow_pt = max_f(0.0, @nb.sanitize_float(rp.outline_width_pt))
  if ow_pt > 0.0 && rp.outline_color.a() > 0 && r.w > 0.0 && r.h > 0.0 {
    let ooff_pt = @nb.sanitize_float(rp.outline_offset_pt)
    let expand_pt = ooff_pt + ow_pt
    let expand_d = expand_pt.to_double()
    let (ox0_pt, oy0_pt, ow_pt_m, oh_pt_m) = m.map_rect_d(
      abs_x - expand_d,
      abs_y - expand_d,
      w_d + expand_d * 2.0,
      h_d + expand_d * 2.0,
    )
    let ox0 = snap_edge_px_i64_d(ox0_pt, scale_d)
    let oy0 = snap_edge_px_i64_d(oy0_pt, scale_d)
    let ox1 = snap_edge_px_i64_d(ox0_pt + ow_pt_m, scale_d)
    let oy1 = snap_edge_px_i64_d(oy0_pt + oh_pt_m, scale_d)
    let ow_px = if ox1 > ox0 { ox1 - ox0 } else { 0L }
    let oh_px = if oy1 > oy0 { oy1 - oy0 } else { 0L }
    let expand_px = max_f(0.0, expand_pt * min_ms_f * scale)
    let or_tl = if rp.radius.tl > 0.0 {
      rp.radius.tl * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_tr = if rp.radius.tr > 0.0 {
      rp.radius.tr * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_br = if rp.radius.br > 0.0 {
      rp.radius.br * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let or_bl = if rp.radius.bl > 0.0 {
      rp.radius.bl * min_ms_f * scale + expand_px
    } else {
      0.0
    }
    let oquad : NbQuad = {
      x: Float::from_double(ox0.to_double()),
      y: Float::from_double(oy0.to_double()),
      w: Float::from_double(ow_px.to_double()),
      h: Float::from_double(oh_px.to_double()),
      r_tl: or_tl,
      r_tr: or_tr,
      r_br: or_br,
      r_bl: or_bl,
      fill: @nb.Color::transparent(),
      border: rp.outline_color,
      border_width: ow_pt * min_ms_f * scale,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    }
    let oscaled = sanitize_quad(oquad, eff_opacity)
    if oscaled.w > 0.0 && oscaled.h > 0.0 && !quad_is_fully_transparent(oscaled) {
      let (qx0, qy0, qx1, qy1) = quad_paint_extents_px_d(oscaled)
      if rect_intersects_clip_i64(
          qx0, qy0, qx1, qy1, clip_x0, clip_y0, clip_x1, clip_y1,
        ) {
        enc.push_quad(oquad, eff_opacity)
      }
    }
  }

  let (sx, sy) = self.effective_scroll(slot)
  let clipped = st.overflow is Clip
  let mut child_cx0 = clip_x0
  let mut child_cy0 = clip_y0
  let mut child_cx1 = clip_x1
  let mut child_cy1 = clip_y1
  let mut pushed_rclip = false

  if clipped {
    if is_opt_in_rounded {
      let ox0_d = px0.to_double()
      let oy0_d = py0.to_double()
      let ow_px_d = pw.to_double()
      let oh_px_d = ph.to_double()
      let bw_px = max_d(0.0, bw_d * min_ms_d * scale_d)
      let ix = ox0_d + bw_px
      let iy = oy0_d + bw_px
      let iw = ow_px_d - 2.0 * bw_px
      let ih = oh_px_d - 2.0 * bw_px
      // Collapsed-axis empty clip guard (`docs/phase2-p211-inspector-spec.md` §3.1.2)
      if iw <= 0.0 || ih <= 0.0 {
        enc.push_clip(0, 0, 0, 0)
        ext.candidate_rclip_child_scissor[pk] = @nb.Rect::zero()
        enc.pop_clip()
        return
      }
      let raw_cx0 = ix.floor().to_int64()
      let raw_cy0 = iy.floor().to_int64()
      let raw_cx1 = (ix + iw).ceil().to_int64()
      let raw_cy1 = (iy + ih).ceil().to_int64()
      push_clamped_clip_i64(
        enc, raw_cx0, raw_cy0, raw_cx1, raw_cy1, vw_px, vh_px,
      )
      let clamped_x0 = clamp_i64(raw_cx0, 0L, vw_px)
      let clamped_y0 = clamp_i64(raw_cy0, 0L, vh_px)
      let clamped_x1 = clamp_i64(raw_cx1, 0L, vw_px)
      let clamped_y1 = clamp_i64(raw_cy1, 0L, vh_px)
      if clamped_x0 > child_cx0 {
        child_cx0 = clamped_x0
      }
      if clamped_y0 > child_cy0 {
        child_cy0 = clamped_y0
      }
      if clamped_x1 < child_cx1 {
        child_cx1 = clamped_x1
      }
      if clamped_y1 < child_cy1 {
        child_cy1 = clamped_y1
      }
      if child_cx1 <= child_cx0 || child_cy1 <= child_cy0 {
        ext.candidate_rclip_child_scissor[pk] = @nb.Rect::zero()
        enc.pop_clip()
        return
      }
      // Freeze the actual intersected hardware scissor for descendants (preserving self e.clip = inherited_clip).
      ext.candidate_rclip_child_scissor[pk] = @nb.Rect::new(
        Float::from_double(child_cx0.to_double() / scale_d),
        Float::from_double(child_cy0.to_double() / scale_d),
        Float::from_double((child_cx1 - child_cx0).to_double() / scale_d),
        Float::from_double((child_cy1 - child_cy0).to_double() / scale_d),
      )
      let half_min_px = (if iw < ih { iw } else { ih }) * 0.5
      let ir_tl = clamp_d_ext(
        max_d(0.0, rp.radius.tl.to_double() * min_ms_d * scale_d - bw_px),
        0.0,
        half_min_px,
      )
      let ir_tr = clamp_d_ext(
        max_d(0.0, rp.radius.tr.to_double() * min_ms_d * scale_d - bw_px),
        0.0,
        half_min_px,
      )
      let ir_br = clamp_d_ext(
        max_d(0.0, rp.radius.br.to_double() * min_ms_d * scale_d - bw_px),
        0.0,
        half_min_px,
      )
      let ir_bl = clamp_d_ext(
        max_d(0.0, rp.radius.bl.to_double() * min_ms_d * scale_d - bw_px),
        0.0,
        half_min_px,
      )
      let cur_rdepth = active_rclips.length() / 8
      if cap_rclip_on &&
        (ir_tl > 0.0 || ir_tr > 0.0 || ir_br > 0.0 || ir_bl > 0.0) &&
        cur_rdepth < max_rounded_clip_depth {
        let clip_ord = (enc.current_cmd_count() - 1).reinterpret_as_uint()
        sidecar.push_rounded_clip(
          clip_ord,
          Float::from_double(ix),
          Float::from_double(iy),
          Float::from_double(iw),
          Float::from_double(ih),
          Float::from_double(ir_tl),
          Float::from_double(ir_tr),
          Float::from_double(ir_br),
          Float::from_double(ir_bl),
        )
        active_rclips.push(Float::from_double(ix / scale_d))
        active_rclips.push(Float::from_double(iy / scale_d))
        active_rclips.push(Float::from_double(iw / scale_d))
        active_rclips.push(Float::from_double(ih / scale_d))
        active_rclips.push(Float::from_double(ir_tl / scale_d))
        active_rclips.push(Float::from_double(ir_tr / scale_d))
        active_rclips.push(Float::from_double(ir_br / scale_d))
        active_rclips.push(Float::from_double(ir_bl / scale_d))
        pushed_rclip = true
      }
    } else {
      let (icx_pt, icy_pt, icw_pt, ich_pt) = m.map_rect_d(
        abs_x + bw_d,
        abs_y + bw_d,
        max_d(0.0, w_d - bw_d * 2.0),
        max_d(0.0, h_d - bw_d * 2.0),
      )
      let raw_cx0 = snap_edge_px_i64_d(icx_pt, scale_d)
      let raw_cy0 = snap_edge_px_i64_d(icy_pt, scale_d)
      let raw_cx1 = snap_edge_px_i64_d(icx_pt + icw_pt, scale_d)
      let raw_cy1 = snap_edge_px_i64_d(icy_pt + ich_pt, scale_d)
      push_clamped_clip_i64(
        enc, raw_cx0, raw_cy0, raw_cx1, raw_cy1, vw_px, vh_px,
      )
      let clamped_x0 = clamp_i64(raw_cx0, 0L, vw_px)
      let clamped_y0 = clamp_i64(raw_cy0, 0L, vh_px)
      let clamped_x1 = clamp_i64(raw_cx1, 0L, vw_px)
      let clamped_y1 = clamp_i64(raw_cy1, 0L, vh_px)
      if clamped_x0 > child_cx0 {
        child_cx0 = clamped_x0
      }
      if clamped_y0 > child_cy0 {
        child_cy0 = clamped_y0
      }
      if clamped_x1 < child_cx1 {
        child_cx1 = clamped_x1
      }
      if clamped_y1 < child_cy1 {
        child_cy1 = clamped_y1
      }
      if child_cx1 <= child_cx0 || child_cy1 <= child_cy0 {
        enc.pop_clip()
        return
      }
    }
  }

  if self.kinds[slot] is Text {
    match self.shaped[slot] {
      Some(sp) =>
        if sp.font_epoch == self.font_epoch {
          let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() +
            bw_d
          let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() +
            bw_d
          let (tx_pt, ty_pt) = m.map_point(
            abs_x + pad_l - sx,
            abs_y + pad_t - sy,
          )
          let tx_px_d = snap_edge_px_i64_d(tx_pt, scale_d).to_double()
          let ty_px_d = snap_edge_px_i64_d(ty_pt, scale_d).to_double()
          let tx_px = Float::from_double(tx_px_d)
          let ty_px = Float::from_double(ty_px_d)
          let color = if rp.has_text_color {
            rp.text_color
          } else {
            self.text_styles[slot].color
          }
          let valid_ov : TextOverlay? = match self.text_overlays.get(slot) {
            Some(ov) if ov.shape_id == sp.shape_id &&
              ov.font_epoch == sp.font_epoch => Some(ov)
            _ => None
          }
          match valid_ov {
            Some(ov) =>
              for sq in ov.selection_rects {
                push_overlay_quad(
                  enc,
                  tx_px_d,
                  ty_px_d,
                  sq.rect,
                  scale_d,
                  sq.color,
                  eff_opacity,
                  1L,
                  1L,
                  child_cx0,
                  child_cy0,
                  child_cx1,
                  child_cy1,
                )
              }
            None => ()
          }
          for li = 0; li < sp.lines.length(); li = li + 1 {
            let ln = sp.lines[li]
            let has_ink = ln.ink_right_pt > ln.ink_left_pt &&
              ln.ink_bottom_pt > ln.ink_top_pt
            let visible = if has_ink {
              let baseline_y_px = (ty_px_d +
              ln.baseline_y_pt.to_double() * scale_d).round()
              let gutter = 2.0
              let l_left = tx_px_d +
                ln.ink_left_pt.to_double() * scale_d -
                gutter
              let l_right = tx_px_d +
                ln.ink_right_pt.to_double() * scale_d +
                gutter
              let l_top = baseline_y_px +
                ln.ink_top_pt.to_double() * scale_d -
                gutter
              let l_bot = baseline_y_px +
                ln.ink_bottom_pt.to_double() * scale_d +
                gutter
              rect_intersects_clip_i64(
                l_left, l_top, l_right, l_bot, child_cx0, child_cy0, child_cx1, child_cy1,
              )
            } else {
              ln.utf16_len > 0 && child_cx1 > child_cx0 && child_cy1 > child_cy0
            }
            if visible {
              enc.push_shape(
                sp.shape_id,
                li.reinterpret_as_uint(),
                1U,
                tx_px,
                ty_px,
                color,
                eff_opacity,
              )
            }
          }
          match valid_ov {
            Some(ov) => {
              for uq in ov.marked_underlines {
                push_overlay_quad(
                  enc,
                  tx_px_d,
                  ty_px_d,
                  uq.rect,
                  scale_d,
                  uq.color,
                  eff_opacity,
                  1L,
                  1L,
                  child_cx0,
                  child_cy0,
                  child_cx1,
                  child_cy1,
                )
              }
              match ov.caret_rect {
                Some(cr) =>
                  push_overlay_quad(
                    enc,
                    tx_px_d,
                    ty_px_d,
                    cr,
                    scale_d,
                    ov.caret_color,
                    eff_opacity,
                    1L,
                    1L,
                    child_cx0,
                    child_cy0,
                    child_cx1,
                    child_cy1,
                  )
                None => ()
              }
            }
            None => ()
          }
        }
      None => ()
    }
  }

  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x, abs_y)
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.encode_node_ext(
      c, child_ox, child_oy, m, eff_opacity, st_opt, ext, effective_caps, scale,
      vw_px, vh_px, child_cx0, child_cy0, child_cx1, child_cy1, active_rclips, enc,
      sidecar,
    )
    c = self.next_sibling[c]
  }

  if pushed_rclip {
    for _i = 0; _i < 8; _i = _i + 1 {
      let _ = active_rclips.pop()
    }
  }
  if clipped {
    enc.pop_clip()
  }
}

///|
/// Atomically cancel any active pointer capture (including captured rounded-clip snapshot)
/// and clear hover / hover-latch state before presenting a synchronous native context menu
/// (`docs/phase3-spec.md` §2.2.1). Returns the previously captured `seq_id` (or `0U`).
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::cancel_active_pointer_and_hover(self : Scene) -> UInt32 {
  let prev_seq = self.captured_seq_id
  self.clear_pointer_capture()
  self.clear_captured_rclip()
  self.has_pointer_pos = false
  let _ = self.set_hovered(StableId::invalid())
  self.clear_hover_latch()
  prev_seq
}

///|
/// Select the single topmost visual `accepted_hits` target at `(x_pt, y_pt)` (respecting
/// rounded-clip SDF `hit_admits_ext` and overlay interactivity) and bubble strictly along its
/// ancestor chain within the same layer — never leaking through covered siblings or across
/// non-modal overlays.
/// Cold Runtime-only helper — unreachable from `examples/web_preview` (0 B / 0 funcs).
pub fn Scene::hit_test_context_menu_candidates_ext(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> Array[(StableId, Int32, Int32)] {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  let out : Array[(StableId, Int32, Int32)] = []
  let has_stack = self.has_layer_stack()
  let mut top_entry : AcceptedHitEntry? = None
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !self.hit_admits_ext(e, x, y) {
      continue
    }
    if has_stack && !self.is_node_interactive_in_stack(e.id) {
      continue
    }
    top_entry = Some(e)
    break
  }
  guard top_entry is Some(hit) else { return out }
  let top_layer = if has_stack { self.layer_index_of(hit.id) } else { 0 }
  // Build lookup of accepted entries by StableId so ancestor bubbling strictly uses the
  // frozen accepted action slots & flags (never reading unaccepted candidate slots).
  let accepted_by_id : Map[UInt64, AcceptedHitEntry] = Map([])
  for e in self.accepted_hits {
    accepted_by_id[pack_stable_id(e.id)] = e
  }
  if !self.is_valid(hit.id) {
    if hit.action_scope >= 0 &&
      hit.action_slot >= 0 &&
      (hit.control_flags & ctrl_disabled) == 0U {
      out.push((hit.id, hit.action_scope, hit.action_slot))
    }
    return out
  }
  let mut cur = hit.id.idx
  let mut guard_steps = 0
  let max_steps = self.alive.length()
  while cur >= 0 &&
        cur < self.alive.length() &&
        self.alive[cur] &&
        guard_steps < max_steps {
    let cur_id : StableId = { idx: cur, gen: self.slot_gen[cur], }
    if has_stack && top_layer > 0 && self.layer_index_of(cur_id) != top_layer {
      // Never bubble out of a non-modal/modal overlay layer into the stack root or main layer.
      break
    }
    match accepted_by_id.get(pack_stable_id(cur_id)) {
      Some(ae) =>
        if ae.action_scope >= 0 &&
          ae.action_slot >= 0 &&
          (ae.control_flags & ctrl_disabled) == 0U &&
          (!has_stack || self.is_node_interactive_in_stack(ae.id)) {
          out.push((ae.id, ae.action_scope, ae.action_slot))
        }
      None => ()
    }
    cur = self.parents[cur]
    guard_steps = guard_steps + 1
  }
  out
}
