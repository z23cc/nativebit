///|
fn write_hex_digit(n : UInt32, buf : StringBuilder) -> Unit {
  let d = n & 0xFU
  let ch = if d < 10U {
    Int32::unsafe_to_char(48 + d.reinterpret_as_int())
  } else {
    Int32::unsafe_to_char(87 + d.reinterpret_as_int())
  }
  buf.write_char(ch)
}

///|
fn write_u32_hex8(v : UInt32, buf : StringBuilder) -> Unit {
  for shift = 28; shift >= 0; shift = shift - 4 {
    write_hex_digit(v >> shift, buf)
  }
}

///|
fn write_u8_hex2(v : Int32, buf : StringBuilder) -> Unit {
  let u = v.reinterpret_as_uint() & 0xFFU
  write_hex_digit(u >> 4, buf)
  write_hex_digit(u, buf)
}

///|
fn write_color_hex(c : @nb.Color, buf : StringBuilder) -> Unit {
  buf.write_char('#')
  write_u8_hex2(c.r(), buf)
  write_u8_hex2(c.g(), buf)
  write_u8_hex2(c.b(), buf)
  write_u8_hex2(c.a(), buf)
}

///|
/// Deterministic 8-char lowercase IEEE-754 hex bit pattern for `f32` (`-0.0` -> `"80000000"`).
pub fn format_f32_hex(f : Float) -> String {
  let buf = StringBuilder()
  write_u32_hex8(f.reinterpret_as_uint(), buf)
  buf.to_string()
}

///|
/// Pure-integer bit-exact IEEE-754 `f32` -> decimal pixel string (0.01px resolution,
/// round-to-nearest-even, `-0.0` -> `"-0"`). Zero `Float::to_string` or FP division,
/// guaranteeing byte-identical SVG output across `wasm`, `wasm-gc`, `js`, and `native`.
fn write_f32_px_fixed(f : Float, buf : StringBuilder) -> Unit {
  let bits = f.reinterpret_as_uint()
  let sign = bits >> 31 != 0U
  let exp_raw = ((bits >> 23) & 0xFFU).reinterpret_as_int()
  let frac = (bits & 0x7FFFFFU).to_uint64()
  if exp_raw == 0 && frac == 0UL {
    if sign {
      buf.write_string("-0")
    } else {
      buf.write_char('0')
    }
    return
  }
  if exp_raw == 255 {
    buf.write_char('0')
    return
  }
  let exp = if exp_raw == 0 { -126 } else { exp_raw - 127 }
  let sig = if exp_raw == 0 { frac } else { (1UL << 23) | frac }
  if exp < -8 {
    if sign {
      buf.write_string("-0")
    } else {
      buf.write_char('0')
    }
    return
  }
  if exp > 30 {
    if sign {
      buf.write_char('-')
    }
    if exp <= 62 {
      // Exact UInt64 integer up to ~9.2e18 (covers 2^32 and any large virtual pixel coord)
      let exact_int = sig << (exp - 23)
      buf.write_string(exact_int.to_string())
      return
    }
    // Pure-integer deterministic base-10 scientific notation for astronomical |f| >= 2^63:
    // Start with sig * 2^(exp - 23), scale into [10^6, 10^7) using UInt64 math.
    let mut m = sig
    let mut e2 = exp - 23
    let mut e10 = 0
    while e2 > 0 {
      if m <= 9_000_000_000_000_000_000UL {
        m = m << 1
        e2 = e2 - 1
      } else {
        m = (m + 5UL) / 10UL
        e10 = e10 + 1
      }
    }
    while m >= 10_000_000UL {
      m = (m + 5UL) / 10UL
      e10 = e10 + 1
    }
    let lead = m / 1_000_000UL
    let rem6 = m % 1_000_000UL
    buf.write_string(lead.to_string())
    buf.write_char('.')
    let mut div = 100_000UL
    while div >= 1UL {
      buf.write_string((rem6 / div % 10UL).to_string())
      div = div / 10UL
    }
    buf.write_string("e+")
    buf.write_string((e10 + 6).to_string())
    return
  }
  let scaled = sig * 100UL
  let shift = exp - 23
  let centis = if shift >= 0 {
    scaled << shift
  } else {
    let rshift = -shift
    let q = scaled >> rshift
    let rem = scaled & ((1UL << rshift) - 1UL)
    let half = 1UL << (rshift - 1)
    if rem > half || (rem == half && (q & 1UL) == 1UL) {
      q + 1UL
    } else {
      q
    }
  }
  if sign {
    buf.write_char('-')
  }
  let whole = centis / 100UL
  let frac2 = centis % 100UL
  buf.write_string(whole.to_string())
  if frac2 > 0UL {
    buf.write_char('.')
    if frac2 % 10UL == 0UL {
      buf.write_string((frac2 / 10UL).to_string())
    } else if frac2 < 10UL {
      buf.write_char('0')
      buf.write_string(frac2.to_string())
    } else {
      buf.write_string(frac2.to_string())
    }
  }
}

///|
fn write_shape_svg(cmd : DecodedCmd, buf : StringBuilder) -> Unit {
  guard cmd
    is DrawShape(shape_id, line_start, line_count, ox, oy, color, op_u16, zoom) else {
    return
  }
  buf.write_string(
    "<g data-shape=\"\{shape_id}\" data-first-line=\"\{line_start}\" data-line-count=\"\{line_count}\" data-origin-x=\"",
  )
  write_f32_px_fixed(ox, buf)
  buf.write_string("\" data-origin-y=\"")
  write_f32_px_fixed(oy, buf)
  buf.write_string("\" data-color=\"")
  write_color_hex(color, buf)
  buf.write_string("\" data-opacity=\"\{op_u16}\" data-bits=\"")
  write_u32_hex8(ox.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(oy.reinterpret_as_uint(), buf)
  if zoom != 0U {
    buf.write_string("\" data-zoom-bits=\"\{zoom}")
  }
  buf.write_string("\"/>")
}

///|
fn write_quad_bits_attr(q : NbQuad, buf : StringBuilder) -> Unit {
  buf.write_string(" data-bits=\"")
  write_u32_hex8(q.x.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.y.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.w.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.h.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.r_tl.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.r_tr.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.r_br.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.r_bl.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.border_width.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.shadow_blur.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.shadow_offset_y.reinterpret_as_uint(), buf)
  buf.write_char(',')
  write_u32_hex8(q.shadow_offset_x.reinterpret_as_uint(), buf)
  buf.write_char('"')
}

///|
fn write_quad_svg_style(q : NbQuad, buf : StringBuilder) -> Unit {
  buf.write_string(" fill=\"")
  write_color_hex(q.fill, buf)
  buf.write_char('"')
  if q.border.a() > 0 && q.border_width > 0.0 {
    buf.write_string(" stroke=\"")
    write_color_hex(q.border, buf)
    buf.write_string("\" stroke-width=\"")
    write_f32_px_fixed(q.border_width, buf)
    buf.write_char('"')
  }
  if q.shadow.a() > 0 {
    buf.write_string(" data-shadow=\"")
    write_color_hex(q.shadow, buf)
    buf.write_char('"')
  }
  write_quad_bits_attr(q, buf)
}

///|
fn clamp_radius(r : Float, half_min : Float) -> Float {
  let clean = if r < 0.0 { (0.0 : Float) } else { r }
  if clean > half_min {
    half_min
  } else {
    clean
  }
}

///|
fn write_quad_svg(q : NbQuad, qi : Int32, buf : StringBuilder) -> Unit {
  let rtl_bits = q.r_tl.reinterpret_as_uint()
  let rtr_bits = q.r_tr.reinterpret_as_uint()
  let rbr_bits = q.r_br.reinterpret_as_uint()
  let rbl_bits = q.r_bl.reinterpret_as_uint()
  let uniform_radius = rtl_bits == rtr_bits &&
    rtl_bits == rbr_bits &&
    rtl_bits == rbl_bits
  if uniform_radius {
    buf.write_string("<rect data-q=\"\{qi}\" x=\"")
    write_f32_px_fixed(q.x, buf)
    buf.write_string("\" y=\"")
    write_f32_px_fixed(q.y, buf)
    buf.write_string("\" width=\"")
    write_f32_px_fixed(q.w, buf)
    buf.write_string("\" height=\"")
    write_f32_px_fixed(q.h, buf)
    buf.write_char('"')
    let w_pos = if q.w > 0.0 { q.w } else { (0.0 : Float) }
    let h_pos = if q.h > 0.0 { q.h } else { (0.0 : Float) }
    let half_min = (if w_pos < h_pos { w_pos } else { h_pos }) * (0.5 : Float)
    let r_clamped = clamp_radius(q.r_tl, half_min)
    if r_clamped > 0.0 {
      buf.write_string(" rx=\"")
      write_f32_px_fixed(r_clamped, buf)
      buf.write_string("\" ry=\"")
      write_f32_px_fixed(r_clamped, buf)
      buf.write_char('"')
    }
    write_quad_svg_style(q, buf)
    buf.write_string("/>")
  } else {
    // Frozen clockwise absolute command template (`docs/phase2-batch2-spec.md` §1.3)
    let w_pos = if q.w > 0.0 { q.w } else { (0.0 : Float) }
    let h_pos = if q.h > 0.0 { q.h } else { (0.0 : Float) }
    let half_min = (if w_pos < h_pos { w_pos } else { h_pos }) * (0.5 : Float)
    let r0 = clamp_radius(q.r_tl, half_min)
    let r1 = clamp_radius(q.r_tr, half_min)
    let r2 = clamp_radius(q.r_br, half_min)
    let r3 = clamp_radius(q.r_bl, half_min)
    let x0 = q.x
    let y0 = q.y
    let x1 = x0 + w_pos
    let y1 = y0 + h_pos
    buf.write_string("<path data-q=\"\{qi}\" d=\"M ")
    write_f32_px_fixed(x0 + r0, buf)
    buf.write_char(',')
    write_f32_px_fixed(y0, buf)
    buf.write_string(" L ")
    write_f32_px_fixed(x1 - r1, buf)
    buf.write_char(',')
    write_f32_px_fixed(y0, buf)
    buf.write_string(" A ")
    write_f32_px_fixed(r1, buf)
    buf.write_char(',')
    write_f32_px_fixed(r1, buf)
    buf.write_string(" 0 0 1 ")
    write_f32_px_fixed(x1, buf)
    buf.write_char(',')
    write_f32_px_fixed(y0 + r1, buf)
    buf.write_string(" L ")
    write_f32_px_fixed(x1, buf)
    buf.write_char(',')
    write_f32_px_fixed(y1 - r2, buf)
    buf.write_string(" A ")
    write_f32_px_fixed(r2, buf)
    buf.write_char(',')
    write_f32_px_fixed(r2, buf)
    buf.write_string(" 0 0 1 ")
    write_f32_px_fixed(x1 - r2, buf)
    buf.write_char(',')
    write_f32_px_fixed(y1, buf)
    buf.write_string(" L ")
    write_f32_px_fixed(x0 + r3, buf)
    buf.write_char(',')
    write_f32_px_fixed(y1, buf)
    buf.write_string(" A ")
    write_f32_px_fixed(r3, buf)
    buf.write_char(',')
    write_f32_px_fixed(r3, buf)
    buf.write_string(" 0 0 1 ")
    write_f32_px_fixed(x0, buf)
    buf.write_char(',')
    write_f32_px_fixed(y1 - r3, buf)
    buf.write_string(" L ")
    write_f32_px_fixed(x0, buf)
    buf.write_char(',')
    write_f32_px_fixed(y0 + r0, buf)
    buf.write_string(" A ")
    write_f32_px_fixed(r0, buf)
    buf.write_char(',')
    write_f32_px_fixed(r0, buf)
    buf.write_string(" 0 0 1 ")
    write_f32_px_fixed(x0 + r0, buf)
    buf.write_char(',')
    write_f32_px_fixed(y0, buf)
    buf.write_string(" Z\"")
    write_quad_svg_style(q, buf)
    buf.write_string("/>")
  }
}

///|
/// Zero-GPU deterministic physical-pixel NBFP v1 -> SVG logical export
/// (`docs/phase2-batch2-spec.md` §1.3).
/// Validates clip stack balance before emitting nested `<clipPath>` / `<g>` elements.
pub fn nbfp_to_svg(packet : FixedArray[Byte]) -> String raise PacketDecodeError {
  let decoded = decode_packet(packet)
  // Pre-validate clip stack balance and collect <defs> clip rects
  let defs : Array[(Int32, Int32, Int32, Int32)] = []
  let mut depth = 0
  for cmd in decoded.cmds {
    match cmd {
      PushClip(x, y, w, h, _) => {
        if depth >= max_clip_depth {
          raise InvalidClipStack(ClipStackOverflow(max_clip_depth))
        }
        depth = depth + 1
        defs.push((x, y, w, h))
      }
      PopClip => {
        if depth <= 0 {
          raise InvalidClipStack(ClipStackUnderflow)
        }
        depth = depth - 1
      }
      _ => ()
    }
  }
  if depth != 0 {
    raise InvalidClipStack(UnclosedClipStack(depth))
  }

  let h = decoded.header
  let buf = StringBuilder()
  buf.write_string(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\{h.viewport_w_px}\" height=\"\{h.viewport_h_px}\" viewBox=\"0 0 \{h.viewport_w_px} \{h.viewport_h_px}\" data-frame=\"\{h.frame_id}\" data-scale-bits=\"",
  )
  write_u32_hex8(h.scale_factor.reinterpret_as_uint(), buf)
  buf.write_string("\" data-clear=\"")
  write_color_hex(h.clear_color, buf)
  buf.write_string("\">")

  if !defs.is_empty() {
    buf.write_string("<defs>")
    for di = 0; di < defs.length(); di = di + 1 {
      let (cx, cy, cw, ch) = defs[di]
      let rw = if cw > 0 { cw } else { 0 }
      let rh = if ch > 0 { ch } else { 0 }
      buf.write_string(
        "<clipPath id=\"c\{di}\"><rect x=\"\{cx}\" y=\"\{cy}\" width=\"\{rw}\" height=\"\{rh}\"/></clipPath>",
      )
    }
    buf.write_string("</defs>")
  }

  let mut next_clip_id = 0
  for cmd in decoded.cmds {
    match cmd {
      PushClip(_, _, _, _, _) => {
        buf.write_string("<g clip-path=\"url(#c\{next_clip_id})\">")
        next_clip_id = next_clip_id + 1
      }
      PopClip => buf.write_string("</g>")
      DrawQuadRange(first, count) => {
        let start_i = first.reinterpret_as_int()
        let count_i = count.reinterpret_as_int()
        for qi = start_i; qi < start_i + count_i; qi = qi + 1 {
          write_quad_svg(decoded.quads[qi], qi, buf)
        }
      }
      DrawShape(_, _, _, _, _, _, _, _) as cmd => write_shape_svg(cmd, buf)
    }
  }
  buf.write_string("</svg>")
  buf.to_string()
}

///|
/// Deterministic 64-bit FNV-1a hex digest over UTF-16 code units (identical across all 4 targets).
pub fn fnv1a_64_hex(s : String) -> String {
  let mut h : UInt64 = 14695981039346656037UL
  let prime : UInt64 = 1099511628211UL
  for i = 0; i < s.length(); i = i + 1 {
    let cu = s.code_unit_at(i).to_uint64()
    h = (h ^ (cu & 0xFFUL)) * prime
    h = (h ^ ((cu >> 8) & 0xFFUL)) * prime
  }
  let buf = StringBuilder()
  for shift = 60; shift >= 0; shift = shift - 4 {
    write_hex_digit(((h >> shift) & 0xFUL).to_uint(), buf)
  }
  buf.to_string()
}

///|
fn write_rounded_clip_path_d(
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  r_tl : Float,
  r_tr : Float,
  r_br : Float,
  r_bl : Float,
  buf : StringBuilder,
) -> Unit {
  let w_pos = if w > 0.0 { w } else { (0.0 : Float) }
  let h_pos = if h > 0.0 { h } else { (0.0 : Float) }
  let half_min = (if w_pos < h_pos { w_pos } else { h_pos }) * (0.5 : Float)
  let r0 = clamp_radius(r_tl, half_min)
  let r1 = clamp_radius(r_tr, half_min)
  let r2 = clamp_radius(r_br, half_min)
  let r3 = clamp_radius(r_bl, half_min)
  let x0 = x
  let y0 = y
  let x1 = x0 + w_pos
  let y1 = y0 + h_pos
  buf.write_string("M ")
  write_f32_px_fixed(x0 + r0, buf)
  buf.write_char(',')
  write_f32_px_fixed(y0, buf)
  buf.write_string(" L ")
  write_f32_px_fixed(x1 - r1, buf)
  buf.write_char(',')
  write_f32_px_fixed(y0, buf)
  buf.write_string(" A ")
  write_f32_px_fixed(r1, buf)
  buf.write_char(',')
  write_f32_px_fixed(r1, buf)
  buf.write_string(" 0 0 1 ")
  write_f32_px_fixed(x1, buf)
  buf.write_char(',')
  write_f32_px_fixed(y0 + r1, buf)
  buf.write_string(" L ")
  write_f32_px_fixed(x1, buf)
  buf.write_char(',')
  write_f32_px_fixed(y1 - r2, buf)
  buf.write_string(" A ")
  write_f32_px_fixed(r2, buf)
  buf.write_char(',')
  write_f32_px_fixed(r2, buf)
  buf.write_string(" 0 0 1 ")
  write_f32_px_fixed(x1 - r2, buf)
  buf.write_char(',')
  write_f32_px_fixed(y1, buf)
  buf.write_string(" L ")
  write_f32_px_fixed(x0 + r3, buf)
  buf.write_char(',')
  write_f32_px_fixed(y1, buf)
  buf.write_string(" A ")
  write_f32_px_fixed(r3, buf)
  buf.write_char(',')
  write_f32_px_fixed(r3, buf)
  buf.write_string(" 0 0 1 ")
  write_f32_px_fixed(x0, buf)
  buf.write_char(',')
  write_f32_px_fixed(y1 - r3, buf)
  buf.write_string(" L ")
  write_f32_px_fixed(x0, buf)
  buf.write_char(',')
  write_f32_px_fixed(y0 + r0, buf)
  buf.write_string(" A ")
  write_f32_px_fixed(r0, buf)
  buf.write_char(',')
  write_f32_px_fixed(r0, buf)
  buf.write_string(" 0 0 1 ")
  write_f32_px_fixed(x0 + r0, buf)
  buf.write_char(',')
  write_f32_px_fixed(y0, buf)
  buf.write_string(" Z")
}

///|
/// Capability-aware deterministic physical-pixel NBFP v1 + `NBEX` v1 -> SVG export
/// (`docs/phase2-p211-inspector-spec.md` §3.3).
/// Leaves `nbfp_to_svg(base_v1)` untouched; emits deterministic 4-corner arc `<clipPath><path .../></clipPath>`
/// for `RoundedClip` and `<rect data-icon-id="..." data-tint="..." .../>` for `IconQuad`.
pub fn nbfp_to_svg_ext(
  base_packet : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
  host_caps : UInt32,
) -> String raise SidecarDecodeError {
  let (decoded, sidecar_opt) = decode_sidecar_ext(
    base_packet, sidecar_bytes, host_caps,
  )
  let sidecar = match sidecar_opt {
    Some(sc) => sc
    None =>
      return nbfp_to_svg(base_packet) catch {
        err => raise BasePacketFailed(err)
      }
  }

  let entry_by_ord : Map[Int32, SidecarEntry] = Map([])
  for e in sidecar.entries {
    match e {
      RoundedClip(ord, _, _, _, _, _, _, _, _) =>
        entry_by_ord[ord.reinterpret_as_int()] = e
      IconQuad(ord, _, _, _) => entry_by_ord[ord.reinterpret_as_int()] = e
      PictureQuad(ord, _, _, _, _, _) | SurfaceQuad(ord, _, _, _, _) =>
        entry_by_ord[ord.reinterpret_as_int()] = e
      Strokes(ord, _, _) | Turn(ord, _) =>
        entry_by_ord[ord.reinterpret_as_int()] = e
      FillQuad(ord, _, _)
      | FillBorder(ord, _, _)
      | FillText(ord, _, _)
      | Group(ord, _)
      | ShadowLayer(ord, _, _)
      | BackdropBlur(ord, _) => entry_by_ord[ord.reinterpret_as_int()] = e
    }
  }

  let defs : Array[(Int32, Int32, Int32, Int32, Int32)] = []
  for ci = 0; ci < decoded.cmds.length(); ci = ci + 1 {
    match decoded.cmds[ci] {
      PushClip(x, y, w, h, _) => defs.push((ci, x, y, w, h))
      _ => ()
    }
  }

  let h = decoded.header
  let buf = StringBuilder()
  buf.write_string(
    "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"\{h.viewport_w_px}\" height=\"\{h.viewport_h_px}\" viewBox=\"0 0 \{h.viewport_w_px} \{h.viewport_h_px}\" data-frame=\"\{h.frame_id}\" data-scale-bits=\"",
  )
  write_u32_hex8(h.scale_factor.reinterpret_as_uint(), buf)
  buf.write_string("\" data-clear=\"")
  write_color_hex(h.clear_color, buf)
  buf.write_string("\" data-caps=\"\{sidecar.header.required_caps}\">")

  if !defs.is_empty() {
    buf.write_string("<defs>")
    for di = 0; di < defs.length(); di = di + 1 {
      let (ci, cx, cy, cw, ch) = defs[di]
      match entry_by_ord.get(ci) {
        Some(RoundedClip(_, rx, ry, rw, rh, rtl, rtr, rbr, rbl)) => {
          buf.write_string("<clipPath id=\"c\{di}\"><path d=\"")
          write_rounded_clip_path_d(rx, ry, rw, rh, rtl, rtr, rbr, rbl, buf)
          buf.write_string("\"/></clipPath>")
        }
        _ => {
          let rw = if cw > 0 { cw } else { 0 }
          let rh = if ch > 0 { ch } else { 0 }
          buf.write_string(
            "<clipPath id=\"c\{di}\"><rect x=\"\{cx}\" y=\"\{cy}\" width=\"\{rw}\" height=\"\{rh}\"/></clipPath>",
          )
        }
      }
    }
    buf.write_string("</defs>")
  }

  let mut next_clip_id = 0
  // For each open clip the turn that is on in it.
  let turns : Array[PacketTurn?] = []
  for ci = 0; ci < decoded.cmds.length(); ci = ci + 1 {
    match decoded.cmds[ci] {
      PushClip(_, _, _, _, _) => {
        let around = turns.last().unwrap_or(None)
        if entry_by_ord.get(ci) is Some(Turn(_, turn)) {
          // What cuts the group is open around it already.
          write_turn_svg(around, turn, buf)
          turns.push(Some(turn))
        } else {
          buf.write_string("<g clip-path=\"url(#c\{next_clip_id})\">")
          turns.push(around)
        }
        next_clip_id = next_clip_id + 1
      }
      PopClip => {
        ignore(turns.pop())
        buf.write_string("</g>")
      }
      DrawQuadRange(first, count) =>
        match entry_by_ord.get(ci) {
          Some(IconQuad(_, icon_id, tint, op_u16)) => {
            let qi = first.reinterpret_as_int()
            let q = decoded.quads[qi]
            buf.write_string(
              "<rect data-q=\"\{qi}\" data-icon-id=\"\{icon_id}\" data-tint=\"",
            )
            write_color_hex(tint, buf)
            buf.write_string("\" data-opacity=\"\{op_u16}\" x=\"")
            write_f32_px_fixed(q.x, buf)
            buf.write_string("\" y=\"")
            write_f32_px_fixed(q.y, buf)
            buf.write_string("\" width=\"")
            write_f32_px_fixed(q.w, buf)
            buf.write_string("\" height=\"")
            write_f32_px_fixed(q.h, buf)
            buf.write_char('"')
            write_quad_bits_attr(q, buf)
            buf.write_string("/>")
          }
          Some(PictureQuad(_, surface_id, surface_gen, op_u16, flags_u32, _))
          | Some(SurfaceQuad(_, surface_id, surface_gen, op_u16, flags_u32)) => {
            let qi = first.reinterpret_as_int()
            let q = decoded.quads[qi]
            let fit_str = if (flags_u32 & 0xFFU) == 1U {
              "top_left_1to1"
            } else {
              "stretch"
            }
            buf.write_string(
              "<rect data-q=\"\{qi}\" data-surface-id=\"\{surface_id}\" data-surface-gen=\"\{surface_gen}\" data-fit=\"\{fit_str}\" data-opacity=\"\{op_u16}\"",
            )
            if (flags_u32 & 0x100U) != 0U {
              buf.write_string(" data-straight-alpha=\"1\"")
            }
            buf.write_string(" x=\"")
            write_f32_px_fixed(q.x, buf)
            buf.write_string("\" y=\"")
            write_f32_px_fixed(q.y, buf)
            buf.write_string("\" width=\"")
            write_f32_px_fixed(q.w, buf)
            buf.write_string("\" height=\"")
            write_f32_px_fixed(q.h, buf)
            buf.write_char('"')
            write_quad_bits_attr(q, buf)
            buf.write_string("/>")
          }
          Some(FillQuad(_, shape, stops)) => {
            let qi = first.reinterpret_as_int()
            write_fill_svg_group(shape, stops, buf)
            write_quad_svg(decoded.quads[qi], qi, buf)
            buf.write_string("</g>")
          }
          Some(FillBorder(_, shape, stops)) => {
            let qi = first.reinterpret_as_int()
            write_fill_svg_group(shape, stops, buf, place="border")
            write_quad_svg(decoded.quads[qi], qi, buf)
            buf.write_string("</g>")
          }
          Some(Strokes(_, place, run)) => write_strokes_svg(place, run, buf)
          Some(ShadowLayer(_, spread, inset)) => {
            let qi = first.reinterpret_as_int()
            buf.write_string("<g data-inset=\"\{inset}\" data-spread=\"")
            write_f32_px_fixed(spread, buf)
            buf.write_string("\">")
            write_quad_svg(decoded.quads[qi], qi, buf)
            buf.write_string("</g>")
          }
          Some(BackdropBlur(_, blur)) => {
            let qi = first.reinterpret_as_int()
            write_blur_svg_group(blur, buf)
            write_quad_svg(decoded.quads[qi], qi, buf)
            buf.write_string("</g>")
          }
          _ => {
            let start_i = first.reinterpret_as_int()
            let count_i = count.reinterpret_as_int()
            for qi = start_i; qi < start_i + count_i; qi = qi + 1 {
              write_quad_svg(decoded.quads[qi], qi, buf)
            }
          }
        }
      DrawShape(_, _, _, _, _, _, _, _) as cmd =>
        if entry_by_ord.get(ci) is Some(FillText(_, shape, stops)) {
          write_fill_svg_group(shape, stops, buf, place="text")
          write_shape_svg(cmd, buf)
          buf.write_string("</g>")
        } else {
          write_shape_svg(cmd, buf)
        }
    }
  }
  buf.write_string("</svg>")
  buf.to_string()
}
