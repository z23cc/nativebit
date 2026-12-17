///|
fn p34_write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off + 0] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
fn p34_clone(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let out = FixedArray::make(src.length(), b'\x00')
  for i = 0; i < src.length(); i = i + 1 {
    out[i] = src[i]
  }
  out
}

///|
fn p34_make_solid_bgra(
  w : Int32,
  h : Int32,
  b : Byte,
  g : Byte,
  r : Byte,
  a : Byte,
) -> FixedArray[Byte] {
  let n = w * h
  let out = FixedArray::make(n * 4, b'\x00')
  for i = 0; i < n; i = i + 1 {
    let off = i * 4
    out[off + 0] = b
    out[off + 1] = g
    out[off + 2] = r
    out[off + 3] = a
  }
  out
}

///|
fn p34_u8_diff(a : Int32, b : Int32) -> Int32 {
  if a > b {
    a - b
  } else {
    b - a
  }
}

///|
fn p34_unpack_rgba(px : @nb.Color) -> (Int32, Int32, Int32, Int32) {
  (px.r(), px.g(), px.b(), px.a())
}

///|
test "p34_metal_kind3_bijective_validation_parity" {
  let app = @macos_host.AppContext::new()
  assert_eq(app.caps(), @engine.host_cap_all)
  let target = @macos_host.OffscreenTarget::new(app, 64, 64)

  // Build one valid surface-only NBEX packet (64x64)
  let enc = @engine.PacketEncoder::new(1U, 64, 64, 1.0, @nb.Color::rgb(0, 0, 0))
  let sc = @engine.SidecarEncoder::new(1U, 0U)
  let q : @engine.NbQuad = {
    x: 4.0,
    y: 4.0,
    w: 32.0,
    h: 32.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  let ord = enc.push_surface_quad(q, 1.0)
  assert_true(ord >= 0)
  sc.push_surface_quad(ord.reinterpret_as_uint(), 1U, 1U, 65535U, TopLeft1to1)
  let base_b = enc.finish()
  let sc_b = sc.finish()

  // Exhaustive bad kind-3 mutations: C validator MUST match MoonBit decode_sidecar_ext 100%!
  let muts : Array[(Int32, UInt32)] = [
    (16, 1U), // non-zero icon_epoch on surface-only frame -> Retry
    (32 + 8, 0U), // surface_id = 0 -> Retry
    (32 + 12, 0U), // surface_gen = 0 -> Retry
    (32 + 16, 0x10000U), // p2 high bits -> Retry
    (32 + 20, 2U), // invalid fit -> Retry
    (32 + 20, 0x200U), // invalid reserved flag bit -> Retry
    (32 + 24, 1U), // p4 != 0 -> Retry
    (32 + 44, 1U), // p9 != 0 -> Retry
  ]
  for m in muts {
    let (off, val) = m
    let bad = p34_clone(sc_b)
    p34_write_u32_le(bad, off, val)
    let mbt_res = try {
      let _ = @engine.decode_sidecar_ext(base_b, bad, app.caps())
      @engine.SubmitResult::Accepted
    } catch {
      e => e.to_submit_result()
    }
    let c_res = target.submit_packet_ext(base_b, bad)
    assert_eq(c_res, @engine.SubmitResult::Retry)
    assert_eq(c_res, mbt_res)
  }

  target.destroy()
  app.destroy()
}

///|
test "p34_metal_surface_1to1_transparent_srgb_rounded_mixed_private_and_pin_cleanup" {
  let app = @macos_host.AppContext::new()
  let surfaces = @macos_host.MacosSurfacePort::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 160, 120)

  // 1. Transparent placeholder + TopLeft1to1 physical-pixel intersection (40x30 green surface in 80x60 quad)
  let s_shared = surfaces.create(40, 30, storage=Shared)
  assert_true(s_shared.is_valid())
  assert_true(surfaces.is_alive(s_shared))
  assert_eq(surfaces.size_px(s_shared), Some((40, 30)))
  assert_eq(surfaces.revision(s_shared), 1UL)
  let green_bgra = p34_make_solid_bgra(
    40, 30, b'\x00', b'\xFF', b'\x00', b'\xFF',
  )
  assert_true(surfaces.upload_bgra8(s_shared, green_bgra, 40, 30, 40 * 4))
  assert_eq(surfaces.revision(s_shared), 2UL)

  let enc1 = @engine.PacketEncoder::new(
    1U,
    160,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 200),
  )
  let sc1 = @engine.SidecarEncoder::new(1U, 0U)
  let q1 : @engine.NbQuad = {
    x: 10.0,
    y: 10.0,
    w: 80.0,
    h: 60.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  let ord1 = enc1.push_surface_quad(q1, 1.0)
  sc1.push_surface_quad(
    ord1.reinterpret_as_uint(),
    s_shared.id,
    s_shared.gen,
    65535U,
    TopLeft1to1,
  )
  assert_eq(
    target.submit_packet_ext(enc1.finish(), sc1.finish()),
    @engine.SubmitResult::Accepted,
  )
  // Inside 40x30 intersection at (20, 20) -> pure green (0, 255, 0, 255)
  let (r_in, g_in, b_in, a_in) = p34_unpack_rgba(target.read_pixel(20, 20))
  assert_eq(r_in, 0)
  assert_eq(g_in, 255)
  assert_eq(b_in, 0)
  assert_eq(a_in, 255)
  // Outside 40x30 intersection inside 80x60 quad at (70, 55) -> transparent placeholder -> blue clear (0, 0, 200, 255)
  let (r_out, g_out, b_out, a_out) = p34_unpack_rgba(target.read_pixel(70, 55))
  assert_eq(r_out, 0)
  assert_eq(g_out, 0)
  assert_eq(b_out, 200)
  assert_eq(a_out, 255)
  // After read_pixel waits for GPU CB completion, all inFlight pins MUST be 0!
  let (pub1, leased1, inf0, inf1, inf2, _) = surfaces
    .debug_state(s_shared)
    .unwrap()
  assert_true(pub1 >= 0 && leased1 == -1)
  assert_eq(inf0, 0)
  assert_eq(inf1, 0)
  assert_eq(inf2, 0)

  // 2. sRGB translucent saturated red + p2 opacity applied ONCE independent of placeholder alpha + rounded SDF
  //    Straight-alpha red (R=255, G=0, B=0, A=128) at node opacity 0.5 over black clear color:
  //    linear red = 1.0 * (128/255) * 0.5 = 0.25098 -> sRGB ~= 137!
  let red_straight = p34_make_solid_bgra(
    40, 30, b'\x00', b'\x00', b'\xFF', b'\x80',
  )
  assert_true(surfaces.upload_bgra8(s_shared, red_straight, 40, 30, 40 * 4))
  let enc2 = @engine.PacketEncoder::new(
    2U,
    160,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let sc2 = @engine.SidecarEncoder::new(2U, 0U)
  let q2 : @engine.NbQuad = {
    ..q1,
    x: 20.0,
    y: 20.0,
    w: 40.0,
    h: 30.0,
    r_tl: 14.0,
    r_tr: 14.0,
    r_br: 14.0,
    r_bl: 14.0,
    fill: @nb.Color::transparent(),
  }
  let ord2 = enc2.push_surface_quad(q2, 0.5)
  sc2.push_surface_quad(
    ord2.reinterpret_as_uint(),
    s_shared.id,
    s_shared.gen,
    32768U,
    Stretch,
    straight_alpha=true,
  )
  assert_eq(
    target.submit_packet_ext(enc2.finish(), sc2.finish()),
    @engine.SubmitResult::Accepted,
  )
  // Rounded corner pixel (21, 21) outside radius 14 -> pure black clear color!
  let (rc, gc, bc, _) = p34_unpack_rgba(target.read_pixel(21, 21))
  assert_eq(rc, 0)
  assert_eq(gc, 0)
  assert_eq(bc, 0)
  // Center pixel (40, 35) -> linear 0.251 -> sRGB ~137 (within +-3 LSB), G=0, B=0!
  let (rm, gm, bm, _) = p34_unpack_rgba(target.read_pixel(40, 35))
  assert_true(p34_u8_diff(rm, 137) <= 3)
  assert_eq(gm, 0)
  assert_eq(bm, 0)

  // 2b. Premultiplied linear-sRGB (straight_alpha=false) + opaque placeholder bg at opacity=0.5
  //     over black: opaque green surface over opaque red bg at node opacity 0.5 MUST produce
  //     pure half-green (R=0, G~188, B=0) — NOT red bleed and NOT 0.75 alpha!
  let green_premul = p34_make_solid_bgra(
    40, 30, b'\x00', b'\xFF', b'\x00', b'\xFF',
  )
  assert_true(surfaces.upload_bgra8(s_shared, green_premul, 40, 30, 40 * 4))
  let enc2b = @engine.PacketEncoder::new(
    22U,
    160,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let sc2b = @engine.SidecarEncoder::new(22U, 0U)
  // Ancestor rounded clip (x=20, y=20, w=40, h=30, r=14) clipping an unrounded SurfaceQuad!
  enc2b.push_clip(20, 20, 40, 30)
  let rclip_ord = (enc2b.current_cmd_count() - 1).reinterpret_as_uint()
  sc2b.push_rounded_clip(
    rclip_ord, 20.0, 20.0, 40.0, 30.0, 14.0, 14.0, 14.0, 14.0,
  )
  let q2b : @engine.NbQuad = {
    ..q1,
    x: 20.0,
    y: 20.0,
    w: 40.0,
    h: 30.0,
    fill: @nb.Color::rgb(255, 0, 0),
  }
  let ord2b = enc2b.push_surface_quad(q2b, 0.5)
  sc2b.push_surface_quad(
    ord2b.reinterpret_as_uint(),
    s_shared.id,
    s_shared.gen,
    32768U,
    Stretch,
    straight_alpha=false,
  )
  enc2b.pop_clip()
  assert_eq(
    target.submit_packet_ext(enc2b.finish(), sc2b.finish()),
    @engine.SubmitResult::Accepted,
  )
  // Corner (21, 21) clipped by ancestor rounded clip SDF -> pure black!
  let (r2c, g2c, b2c, _) = p34_unpack_rgba(target.read_pixel(21, 21))
  assert_eq(r2c, 0)
  assert_eq(g2c, 0)
  assert_eq(b2c, 0)
  // Center (40, 35) -> linear 0.5 green -> sRGB ~188, R=0 (no red bg bleed!), B=0!
  let (r2m, g2m, b2m, _) = p34_unpack_rgba(target.read_pixel(40, 35))
  assert_eq(r2m, 0)
  assert_true(p34_u8_diff(g2m, 188) <= 3)
  assert_eq(b2m, 0)

  // 3. Mixed icon -> disjoint empty-scissor surface -> live surface -> icon cursor alignment!
  let icon_m = @engine.IconPort::resolve_icon(
    icons,
    SfSymbol("circle.fill", 16.0, 0),
  ).unwrap()
  let enc3 = @engine.PacketEncoder::new(
    3U,
    160,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let sc3 = @engine.SidecarEncoder::new(3U, icon_m.icon_epoch)
  let iq_a : @engine.NbQuad = {
    ..q1,
    x: 4.0,
    y: 4.0,
    w: 16.0,
    h: 16.0,
    fill: @nb.Color::rgb(255, 255, 0),
  }
  let ord_ia = enc3.push_icon_quad(iq_a, 1.0)
  sc3.push_icon_quad(
    ord_ia.reinterpret_as_uint(),
    icon_m.icon_id,
    @nb.Color::rgb(255, 255, 0),
    65535U,
  )
  // PacketEncoder intersects disjoint nested clips and culls empty-clipped surface (-1)
  enc3.push_clip(0, 0, 10, 10)
  enc3.push_clip(120, 90, 20, 20)
  let ord_empty_s = enc3.push_surface_quad(
    { ..q1, x: 120.0, y: 90.0, w: 20.0, h: 20.0, },
    1.0,
  )
  assert_eq(ord_empty_s, -1)
  enc3.pop_clip()
  enc3.pop_clip()
  // Live Private GPU surface filled with pure cyan (0, 255, 255, 255) on same commandQueue!
  let s_priv = surfaces.create(32, 32, storage=Private)
  assert_true(surfaces.gpu_fill_rgba(s_priv, @nb.Color::rgb(0, 255, 255)))
  let sq_b : @engine.NbQuad = { ..q1, x: 40.0, y: 10.0, w: 32.0, h: 32.0, }
  let ord_sb = enc3.push_surface_quad(sq_b, 1.0)
  sc3.push_surface_quad(
    ord_sb.reinterpret_as_uint(),
    s_priv.id,
    s_priv.gen,
    65535U,
    TopLeft1to1,
  )
  // Second icon AFTER surface!
  let iq_c : @engine.NbQuad = {
    ..q1,
    x: 100.0,
    y: 10.0,
    w: 16.0,
    h: 16.0,
    fill: @nb.Color::rgb(255, 0, 255),
  }
  let ord_ic = enc3.push_icon_quad(iq_c, 1.0)
  sc3.push_icon_quad(
    ord_ic.reinterpret_as_uint(),
    icon_m.icon_id,
    @nb.Color::rgb(255, 0, 255),
    65535U,
  )
  assert_eq(
    target.submit_packet_ext(enc3.finish(), sc3.finish()),
    @engine.SubmitResult::Accepted,
  )
  // Verify Icon A (yellow at 12,12), Private Surface B (cyan at 56,26), Icon C (magenta at 108,18)!
  let (ra, ga, ba, _) = p34_unpack_rgba(target.read_pixel(12, 12))
  assert_true(ra > 180 && ga > 180 && ba < 20)
  let (rb, gb, bb, _) = p34_unpack_rgba(target.read_pixel(56, 26))
  assert_eq(rb, 0)
  assert_eq(gb, 255)
  assert_eq(bb, 255)
  let (rc2, gc2, bc2, _) = p34_unpack_rgba(target.read_pixel(108, 18))
  assert_true(rc2 > 180 && gc2 < 20 && bc2 > 180)

  // 3b. Direct GPU emptyClipDepth > 0 cursor advancement: wire packet with a real NB_EXT_SURFACE_QUAD
  //     inside PushClip(0,0,0,0)..PopClip between Icon A and Icon C MUST still draw Icon C!
  let dec3b : @engine.DecodedPacket = {
    header: {
      version: 1U,
      flags: @engine.flag_full_clear,
      frame_id: 33U,
      clear_color: @nb.Color::rgb(0, 0, 0),
      viewport_w_px: 160,
      viewport_h_px: 120,
      scale_factor: 1.0,
      cmd_count: 5U,
      quad_count: 3U,
      cmd_offset: 64U,
      quad_offset: 224U,
      total_bytes: 416U,
    },
    cmds: [
      DrawQuadRange(0U, 1U), // ord 0: Icon A
      PushClip(0, 0, 0, 0, 0U), // ord 1: empty clip
      DrawQuadRange(1U, 1U), // ord 2: empty-clipped SurfaceQuad
      PopClip, // ord 3
      DrawQuadRange(2U, 1U), // ord 4: Icon C
    ],
    quads: [iq_a, sq_b, iq_c],
  }
  let base3b = @engine.encode_decoded(dec3b)
  let sc3b = @engine.SidecarEncoder::new(33U, icon_m.icon_epoch)
  sc3b.push_icon_quad(0U, icon_m.icon_id, @nb.Color::rgb(255, 255, 0), 65535U)
  sc3b.push_surface_quad(2U, s_priv.id, s_priv.gen, 65535U, TopLeft1to1)
  sc3b.push_icon_quad(4U, icon_m.icon_id, @nb.Color::rgb(255, 0, 255), 65535U)
  assert_eq(
    target.submit_packet_ext(base3b, sc3b.finish()),
    @engine.SubmitResult::Accepted,
  )
  // Empty-clipped surface at (56, 26) MUST remain black; Icon C at (108, 18) MUST be magenta!
  let (re3, ge3, be3, _) = p34_unpack_rgba(target.read_pixel(56, 26))
  assert_eq(re3, 0)
  assert_eq(ge3, 0)
  assert_eq(be3, 0)
  let (rc3, gc3, bc3, _) = p34_unpack_rgba(target.read_pixel(108, 18))
  assert_true(rc3 > 180 && gc3 < 20 && bc3 > 180)

  // 4. Resize Private surface -> gpu_fill magenta -> renders magenta; then destroy -> fallback placeholder bg + Accepted!
  assert_true(surfaces.resize(s_priv, 48, 48))
  assert_true(surfaces.gpu_fill_rgba(s_priv, @nb.Color::rgb(255, 0, 128)))
  let enc4 = @engine.PacketEncoder::new(
    4U,
    160,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let sc4 = @engine.SidecarEncoder::new(4U, 0U)
  let q4 : @engine.NbQuad = {
    ..q1,
    x: 10.0,
    y: 10.0,
    w: 48.0,
    h: 48.0,
    fill: @nb.Color::rgb(40, 80, 120),
  }
  let ord4 = enc4.push_surface_quad(q4, 1.0)
  sc4.push_surface_quad(
    ord4.reinterpret_as_uint(),
    s_priv.id,
    s_priv.gen,
    65535U,
    TopLeft1to1,
  )
  let b4 = enc4.finish()
  let s4 = sc4.finish()
  assert_eq(target.submit_packet_ext(b4, s4), @engine.SubmitResult::Accepted)
  let (rm4, gm4, bm4, _) = p34_unpack_rgba(target.read_pixel(30, 30))
  assert_eq(rm4, 255)
  assert_eq(gm4, 0)
  assert_eq(bm4, 128)

  // Destroy s_priv -> submitting the exact same packet MUST still return Accepted and draw placeholder (40, 80, 120)!
  surfaces.release(s_priv)
  assert_true(!surfaces.is_alive(s_priv))
  assert_eq(surfaces.revision(s_priv), 0UL)
  assert_eq(target.submit_packet_ext(b4, s4), @engine.SubmitResult::Accepted)
  let (rf, gf, bf, _) = p34_unpack_rgba(target.read_pixel(30, 30))
  assert_eq(rf, 40)
  assert_eq(gf, 80)
  assert_eq(bf, 120)

  // 5. P4/Phase-A NeedIconRefresh rejection leaves 0 surface pins (post-pin abort & GPU-fenced
  //    in-flight pinning are additionally verified in platform/macos/native/tests/test_f3_key_norm.m).
  let enc5 = @engine.PacketEncoder::new(
    5U,
    160,
    120,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let sc5 = @engine.SidecarEncoder::new(5U, 9999U) // stale icon_epoch -> rejected in P4/Phase A!
  let ord5_s = enc5.push_surface_quad(q1, 1.0)
  sc5.push_surface_quad(
    ord5_s.reinterpret_as_uint(),
    s_shared.id,
    s_shared.gen,
    65535U,
    TopLeft1to1,
  )
  let ord5_i = enc5.push_icon_quad(iq_a, 1.0)
  sc5.push_icon_quad(
    ord5_i.reinterpret_as_uint(),
    icon_m.icon_id,
    @nb.Color::rgb(255, 255, 255),
    65535U,
  )
  assert_eq(
    target.submit_packet_ext(enc5.finish(), sc5.finish()),
    @engine.SubmitResult::NeedIconRefresh,
  )
  let (_, _, p0, p1, p2, _) = surfaces.debug_state(s_shared).unwrap()
  assert_eq(p0, 0)
  assert_eq(p1, 0)
  assert_eq(p2, 0)

  surfaces.release(s_shared)
  @engine.IconPort::release_icon(icons, icon_m.icon_id, icon_m.icon_epoch)
  target.destroy()
  app.destroy()
}

///|
test "p34_metal_straight_alpha_premultiplied_linear_filter_no_rgb_bleed" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 16, 16)
  let surfaces = @macos_host.MacosSurfacePort::new(app)
  // 2x1 straight-alpha texture:
  //   texel 0 = transparent red (R=255, G=0, B=0, A=0)  -> BGRA = (0, 0, 255, 0)
  //   texel 1 = opaque green    (R=0, G=255, B=0, A=255)-> BGRA = (0, 255, 0, 255)
  let s = surfaces.create(2, 1, storage=Shared)
  let px = FixedArray::make(8, b'\x00')
  px[0] = b'\x00'
  px[1] = b'\x00'
  px[2] = b'\xFF'
  px[3] = b'\x00'
  px[4] = b'\x00'
  px[5] = b'\xFF'
  px[6] = b'\x00'
  px[7] = b'\xFF'
  assert_true(surfaces.upload_bgra8(s, px, 2, 1, 8))

  // Stretch 2x1 -> 3x1 over opaque black: center pixel (1,0) MUST be linear-premul 50% green
  // sRGB (0, 188, 0) with ZERO leaked red from transparent texel 0!
  let enc = @engine.PacketEncoder::new(1U, 16, 16, 1.0, @nb.Color::rgb(0, 0, 0))
  let sc = @engine.SidecarEncoder::new(1U, 0U)
  let q_stretch : @engine.NbQuad = {
    x: 0.0,
    y: 0.0,
    w: 3.0,
    h: 1.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  let ord_s = enc.push_surface_quad(q_stretch, 1.0)
  sc.push_surface_quad(
    ord_s.reinterpret_as_uint(),
    s.id,
    s.gen,
    65535U,
    Stretch,
    straight_alpha=true,
  )
  // Also verify TopLeft1to1 with subpixel shift (x = 0.5) on row y = 4: pixel (1, 4) samples
  // exact midpoint between texel 0 & texel 1 -> same sRGB (0, 188, 0), zero red bleed!
  let q_1to1 : @engine.NbQuad = { ..q_stretch, x: 0.5, y: 4.0, w: 3.0, h: 1.0, }
  let ord_1 = enc.push_surface_quad(q_1to1, 1.0)
  sc.push_surface_quad(
    ord_1.reinterpret_as_uint(),
    s.id,
    s.gen,
    65535U,
    TopLeft1to1,
    straight_alpha=true,
  )
  assert_eq(
    target.submit_packet_ext(enc.finish(), sc.finish()),
    @engine.SubmitResult::Accepted,
  )
  let (rs, gs, bs, _) = p34_unpack_rgba(target.read_pixel(1, 0))
  assert_eq(rs, 0)
  assert_true(gs >= 186 && gs <= 190)
  assert_eq(bs, 0)
  let (r1, g1, b1, _) = p34_unpack_rgba(target.read_pixel(1, 4))
  assert_eq(r1, 0)
  assert_true(g1 >= 186 && g1 <= 190)
  assert_eq(b1, 0)

  surfaces.release(s)
  target.destroy()
  app.destroy()
}

///|
// 4c 时改为 Signal 等价测试
test "p34_metal_end_to_end_runtime_poll_surfaces_with_macos_port" {
  let app = @macos_host.AppContext::new()
  let target_a = @macos_host.OffscreenTarget::new(app, 64, 64)
  let target_b = @macos_host.OffscreenTarget::new(app, 64, 64)
  let surfaces = @macos_host.MacosSurfacePort::new(app)
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let host_out = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let sref = surfaces.create(32, 32, storage=Shared)
  let app_def : @element.App[@engine.SurfaceRef, Unit] = {
    update: fn(st, _) { st },
    view: fn(st) {
      @element.div()
      .key_str("e2e-root")
      .w_pt(64.0)
      .h_pt(64.0)
      .bg(@nb.Color::rgb(0, 0, 0))
      .child(
        @element.surface(
          st,
          32.0,
          32.0,
          fit=TopLeft1to1,
          bg=@nb.Color::rgb(30, 60, 90),
        ).key_str("e2e-surf"),
      )
    },
    on_host: fn(_) { None },
  }
  let rt_a = @element.Runtime::new(app_def, sref, 64.0, 64.0, 1.0)
  let rt_b = @element.Runtime::new(app_def, sref, 64.0, 64.0, 1.0)
  rt_a.set_host_caps(app.caps())
  rt_b.set_host_caps(app.caps())

  // Initial mount renders placeholder (30, 60, 90)
  assert_eq(
    rt_a.frame_with_host_ext([], 1_000UL, shaper, icons, host_out, clip, fn(
      b,
      sc,
    ) {
      target_a.submit_packet_ext(b, sc)
    }),
    Some(Accepted),
  )
  assert_eq(
    rt_b.frame_with_host_ext([], 1_000UL, shaper, icons, host_out, clip, fn(
      b,
      sc,
    ) {
      target_b.submit_packet_ext(b, sc)
    }),
    Some(Accepted),
  )
  let (r0, g0, b0, _) = p34_unpack_rgba(target_a.read_pixel(10, 10))
  assert_eq(r0, 30)
  assert_eq(g0, 60)
  assert_eq(b0, 90)

  // Seed poll_surfaces and settle to idle (sync both offscreen targets before submitting more frames
  // on the shared 3-slot upload ring so GPU completion never races under MTL_DEBUG_LAYER=1).
  let _ = target_b.read_pixel(10, 10)
  assert_true(rt_a.poll_surfaces(surfaces))
  assert_true(rt_b.poll_surfaces(surfaces))
  let _ = rt_a.frame_with_host_ext([], 2_000UL, shaper, icons, host_out, clip, fn(
    b,
    sc,
  ) {
    target_a.submit_packet_ext(b, sc)
  })
  let _ = target_a.read_pixel(10, 10)
  let _ = rt_b.frame_with_host_ext([], 2_000UL, shaper, icons, host_out, clip, fn(
    b,
    sc,
  ) {
    target_b.submit_packet_ext(b, sc)
  })
  let _ = target_b.read_pixel(10, 10)
  assert_true(!rt_a.needs_tick())
  assert_true(!rt_b.needs_tick())

  // Upload solid magenta (255, 0, 255) via MacosSurfacePort -> BOTH Runtimes wake via poll_surfaces!
  let (_, lay_a0, _) = rt_a.stats()
  let (_, lay_b0, _) = rt_b.stats()
  assert_true(
    surfaces.upload_bgra8(
      sref,
      p34_make_solid_bgra(32, 32, b'\xFF', b'\x00', b'\xFF', b'\xFF'),
      32,
      32,
      32 * 4,
    ),
  )
  assert_true(rt_a.poll_surfaces(surfaces))
  assert_true(rt_b.poll_surfaces(surfaces))
  assert_true(rt_a.needs_tick())
  assert_true(rt_b.needs_tick())
  assert_eq(
    rt_a.frame_with_host_ext([], 3_000UL, shaper, icons, host_out, clip, fn(
      b,
      sc,
    ) {
      target_a.submit_packet_ext(b, sc)
    }),
    Some(Accepted),
  )
  assert_eq(
    rt_b.frame_with_host_ext([], 3_000UL, shaper, icons, host_out, clip, fn(
      b,
      sc,
    ) {
      target_b.submit_packet_ext(b, sc)
    }),
    Some(Accepted),
  )
  let (_, lay_a1, _) = rt_a.stats()
  let (_, lay_b1, _) = rt_b.stats()
  assert_eq(lay_a1, lay_a0)
  assert_eq(lay_b1, lay_b0)
  let (ra, ga, ba, _) = p34_unpack_rgba(target_a.read_pixel(10, 10))
  let (rb, gb, bb, _) = p34_unpack_rgba(target_b.read_pixel(10, 10))
  assert_eq(ra, 255)
  assert_eq(ga, 0)
  assert_eq(ba, 255)
  assert_eq(rb, 255)
  assert_eq(gb, 0)
  assert_eq(bb, 255)

  // Release surface -> revision drops to 0 -> both Runtimes repaint placeholder (30, 60, 90)
  surfaces.release(sref)
  assert_true(rt_a.poll_surfaces(surfaces))
  assert_true(rt_b.poll_surfaces(surfaces))
  assert_eq(
    rt_a.frame_with_host_ext([], 4_000UL, shaper, icons, host_out, clip, fn(
      b,
      sc,
    ) {
      target_a.submit_packet_ext(b, sc)
    }),
    Some(Accepted),
  )
  let (rf, gf, bf, _) = p34_unpack_rgba(target_a.read_pixel(10, 10))
  assert_eq(rf, 30)
  assert_eq(gf, 60)
  assert_eq(bf, 90)

  rt_a.dispose(shaper, icons)
  rt_b.dispose(shaper, icons)
  target_a.destroy()
  target_b.destroy()
  app.destroy()
}
