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
    (32 + 20, 2U), // a repeat that required_caps does not name -> Retry
    (12, 36U), // the bit of a repeat without one -> Retry
    (32 + 20, 3U), // invalid fit -> Retry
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
test "Metal draws the border and shadow of a box with a surface as those of any box" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let surfaces = @macos_host.MacosSurfacePort::new(app)
  let surface = surfaces.create(1, 1, storage=Shared)
  // The colour of the box, so both pictures are the same.
  let green : FixedArray[Byte] = [b'\x00', b'\xC0', b'\x00', b'\xFF']
  assert_true(surfaces.upload_bgra8(surface, green, 1, 1, 4))
  for radius in ([0, 9] : Array[Float]) {
    let shot = shows => {
      let scene = @engine.Scene::new()
      let root = scene.create_box(1UL, {
        ..@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(60)),
        pad_t: 14,
        pad_l: 16,
      })
      let node = scene.create_box(
        2UL,
        {
          ..@engine.LayoutStyle::default().with_w(Pt(46)).with_h(Pt(30)),
          border_width: 4,
        },
        paint={
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(0, 192, 0),
          radius: @nb.Corners::all(radius),
          border_color: @nb.Color::rgb(255, 0, 0),
          shadow_color: @nb.Color::rgb(0, 0, 0),
          shadow_blur_pt: 3,
        },
      )
      scene.append_child(root, node) |> ignore
      scene.set_root_node(root) |> ignore
      if shows {
        scene.set_node_surface(
          node,
          Some({ surface, fit: Stretch, straight_alpha: true, }),
        )
        |> ignore
      }
      scene.layout(80, 60, @engine.DeterministicMetricsShaper::new())
      scene.evaluate_springs_and_xforms(0UL) |> ignore
      let white = @nb.Color::rgb(255, 255, 255)
      let (base, side, _) = scene.encode_ext(80, 60, 1, white, app.caps())
      let target = @macos_host.OffscreenTarget::new(app, 80, 60)
      defer target.destroy()
      assert_eq(target.submit_packet_ext(base, side), Accepted)
      target.read_all_rgba()
    }
    let (want, got) = (shot(false), shot(true))
    let mut worst = 0
    for i, v in want {
      worst = worst.max((v.to_int() - got[i].to_int()).abs())
    }
    // At a round corner a little of the picture shows in the pixels the border covers in part.
    let most = if radius == 0 { 0 } else { 50 }
    assert_true(worst <= most, msg="radius \{radius}: \{worst} off")
  }
}

///|
test "Metal repeats a tile from the top left, pixel for pixel and over the background" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let surfaces = @macos_host.MacosSurfacePort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 64, 48)
  defer target.destroy()
  // 5 x 3, no two alike, and the last one clear.
  let tile = FixedArray::makei(5 * 3 * 4, i => {
    let n = i / 4
    if n == 14 {
      b'\x00'
    } else {
      [(17 * n).to_byte(), (250 - 9 * n).to_byte(), (40 + n).to_byte(), b'\xFF'][i %
      4]
    }
  })
  let s = surfaces.create(5, 3, storage=Shared)
  assert_true(surfaces.upload_bgra8(s, tile, 5, 3, 20))
  let enc = @engine.PacketEncoder::new(1U, 64, 48, 1, @nb.Color::rgb(0, 0, 0))
  let side = @engine.SidecarEncoder::new(1U, 0U)
  let ord = enc.push_surface_quad(
    {
      x: 7,
      y: 4,
      w: 42,
      h: 38,
      r_tl: 0,
      r_tr: 0,
      r_br: 0,
      r_bl: 0,
      fill: @nb.Color::rgb(9, 80, 200),
      border: @nb.Color::transparent(),
      border_width: 0,
      shadow_blur: 0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0,
      shadow_offset_x: 0,
    },
    1,
  )
  side.push_surface_quad(
    ord.reinterpret_as_uint(),
    s.id,
    s.gen,
    65535U,
    Tile,
    straight_alpha=true,
  )
  assert_eq(target.submit_packet_ext(enc.finish(), side.finish()), Accepted)
  for y in 0..<48 {
    for x in 0..<64 {
      let want = if x < 7 || y < 4 || x >= 49 || y >= 42 {
        (0, 0, 0, 255)
      } else {
        let n = (y - 4) % 3 * 5 + (x - 7) % 5
        if n == 14 {
          (9, 80, 200, 255)
        } else {
          (40 + n, 250 - 9 * n, 17 * n, 255)
        }
      }
      assert_eq(p34_unpack_rgba(target.read_pixel(x, y)), want)
    }
  }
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
test "p34_metal_end_to_end_runtime_poll_surfaces_with_macos_port" {
  let app = @macos_host.AppContext::new()
  let target_a = @macos_host.OffscreenTarget::new(app, 64, 64)
  let target_b = @macos_host.OffscreenTarget::new(app, 64, 64)
  let surfaces = @macos_host.MacosSurfacePort::new(app)
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let sref = surfaces.create(32, 32, storage=Shared)
  let mount = fn(
    target : @macos_host.OffscreenTarget,
  ) -> (MetalFixture, @signal.WorkbenchExt) raise {
    let rt = MetalFixture::new(64.0, 64.0, 1.0, target~)
    let ext = @signal.WorkbenchExt::new(
      rt.driver,
      host_caps=app.caps(),
      icon_port=icons,
    )
    assert_true(ext.install())
    assert_true(rt.host.enable_extended_packets())
    rt.root.bind_paint(() => Some(solid(@nb.Color::rgb(0, 0, 0))))
    let node = @signal.NodeHandle::box(
      rt.root.scope(),
      rt.driver.scene(),
      2UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(32.0)).with_h(Pt(32.0)),
      paint=solid(@nb.Color::rgb(30, 60, 90)),
    )
    assert_true(rt.root.append(node))
    ext.bind_surface(node, () => {
      Some({ surface: sref, fit: TopLeft1to1, straight_alpha: false, })
    })
    (rt, ext)
  }
  let (rt_a, ext_a) = mount(target_a)
  let (rt_b, ext_b) = mount(target_b)
  let placeholder = @nb.Color::rgb(30, 60, 90)
  rt_a.frame([], 1_000UL, shaper)
  rt_b.frame([], 1_000UL, shaper)
  assert_eq(target_a.read_pixel(10, 10), placeholder)
  assert_eq(target_b.read_pixel(10, 10), placeholder)

  // Drain both targets between pairs of submissions on the shared 3-slot ring.
  assert_true(ext_a.poll_surfaces(surfaces))
  assert_true(ext_b.poll_surfaces(surfaces))
  rt_a.frame([], 2_000UL, shaper)
  rt_b.frame([], 2_000UL, shaper)
  assert_eq(target_a.read_pixel(10, 10), placeholder)
  assert_eq(target_b.read_pixel(10, 10), placeholder)
  assert_false(rt_a.host.needs_frame())
  assert_false(rt_b.host.needs_frame())

  let lay_a0 = rt_a.driver.layout_runs()
  let lay_b0 = rt_b.driver.layout_runs()
  assert_true(
    surfaces.upload_bgra8(
      sref,
      p34_make_solid_bgra(32, 32, b'\xFF', b'\x00', b'\xFF', b'\xFF'),
      32,
      32,
      32 * 4,
    ),
  )
  assert_true(ext_a.poll_surfaces(surfaces))
  assert_true(ext_b.poll_surfaces(surfaces))
  assert_true(rt_a.host.needs_frame())
  assert_true(rt_b.host.needs_frame())
  rt_a.frame([], 3_000UL, shaper)
  rt_b.frame([], 3_000UL, shaper)
  assert_eq(rt_a.driver.layout_runs(), lay_a0)
  assert_eq(rt_b.driver.layout_runs(), lay_b0)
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
  assert_true(ext_a.poll_surfaces(surfaces))
  assert_true(ext_b.poll_surfaces(surfaces))
  rt_a.frame([], 4_000UL, shaper)
  rt_b.frame([], 4_000UL, shaper)
  assert_eq(target_a.read_pixel(10, 10), placeholder)
  assert_eq(target_b.read_pixel(10, 10), placeholder)

  ext_a.release_icons()
  ext_b.release_icons()
  rt_a.close(shaper)
  rt_b.close(shaper)
  target_a.destroy()
  target_b.destroy()
  app.destroy()
}
