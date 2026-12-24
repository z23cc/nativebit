///|
fn p211_m_copy(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let out = FixedArray::make(src.length(), b'\x00')
  for i = 0; i < src.length(); i = i + 1 {
    out[i] = src[i]
  }
  out
}

///|
fn p211_m_write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf.unsafe_write_uint32_le(off, v)
}

///|
test "P2.11 Metal preflight parity: C nb_validate_ext_packet matches MoonBit decode_sidecar_ext" {
  let app = @macos_host.AppContext::new()
  assert_eq(app.caps(), @engine.host_cap_all)
  let target = @macos_host.OffscreenTarget::new(app, 200, 160)
  let icon_port = @macos_host.MacosIconPort::new(app)
  assert_eq(
    icon_port.register_raw_r8(1UL, 4, 4, Bytes::make(16, b'\xFF')),
    true,
  )
  let im = match @engine.IconPort::resolve_icon(icon_port, RawR8(1UL)) {
    Some(m) => m
    None => fail("resolve raw r8 icon")
  }

  let enc = @engine.PacketEncoder::new(
    11U,
    200,
    160,
    1.0,
    @nb.Color::transparent(),
  )
  let sc = @engine.SidecarEncoder::new(11U, im.icon_epoch)
  enc.push_clip(10, 10, 180, 140)
  sc.push_rounded_clip(
    (enc.current_cmd_count() - 1).reinterpret_as_uint(),
    10.0,
    10.0,
    180.0,
    140.0,
    16.0,
    16.0,
    16.0,
    16.0,
  )
  let iq : @engine.NbQuad = {
    x: 20.0,
    y: 20.0,
    w: 16.0,
    h: 16.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::rgb(255, 255, 255),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  let iord = enc.push_icon_quad(iq, 1.0)
  assert_true(iord >= 0)
  sc.push_icon_quad(
    iord.reinterpret_as_uint(),
    im.icon_id,
    @nb.Color::rgb(255, 255, 255),
    65535U,
  )
  enc.pop_clip()
  let base_b = enc.finish()
  let sc_b = sc.finish()

  // Valid packet succeeds on both
  assert_eq(target.submit_packet_ext(base_b, sc_b), Accepted)
  let (dec_base, _) = @engine.decode_sidecar_ext(
    base_b, sc_b, @engine.host_cap_all,
  )

  let check_parity = fn(
    b : FixedArray[Byte],
    s : FixedArray[Byte],
    expected : @engine.SubmitResult,
  ) -> Unit raise {
    let c_res = target.submit_packet_ext(b, s)
    let mut m_res : @engine.SubmitResult = Accepted
    let _ = @engine.decode_sidecar_ext(b, s, @engine.host_cap_all) catch {
      err => {
        m_res = err.to_submit_result()
        (dec_base, None)
      }
    }
    assert_eq(c_res, expected)
    assert_eq(m_res, expected)
  }

  // 1. All 12 NbQuad float offsets with NaN -> Retry on BOTH C and MoonBit
  let q_off = dec_base.header.quad_offset.reinterpret_as_int()
  let float_offs : Array[Int32] = [0, 4, 8, 12, 16, 20, 24, 28, 40, 44, 52, 56]
  for fo in float_offs {
    let bad = p211_m_copy(base_b)
    p211_m_write_u32_le(bad, q_off + fo, 0x7FC00000U)
    check_parity(bad, sc_b, Retry)
  }

  // 2. viewport_w_px = 0x80000000 -> Retry on BOTH (never NeedFull!)
  let bad_vp = p211_m_copy(base_b)
  p211_m_write_u32_le(bad_vp, 16, 0x80000000U)
  check_parity(bad_vp, sc_b, Retry)

  // 3. Duplicate ordinal, icon_epoch == 0, seen_caps != required_caps -> Retry on BOTH
  let bad_ord = p211_m_copy(sc_b)
  p211_m_write_u32_le(bad_ord, 32 + 48, 0U)
  check_parity(base_b, bad_ord, Retry)

  let bad_ep = p211_m_copy(sc_b)
  p211_m_write_u32_le(bad_ep, 16, 0U)
  check_parity(base_b, bad_ep, Retry)

  let bad_caps = p211_m_copy(sc_b)
  p211_m_write_u32_le(bad_caps, 12, @engine.host_cap_rounded_clip)
  check_parity(base_b, bad_caps, Retry)

  // 4. version != 1, unknown kind -> UnsupportedFeature on BOTH
  let bad_ver = p211_m_copy(sc_b)
  bad_ver[4] = b'\x02'
  check_parity(base_b, bad_ver, UnsupportedFeature)

  let bad_kind = p211_m_copy(sc_b)
  p211_m_write_u32_le(bad_kind, 32 + 4, 7U)
  check_parity(base_b, bad_kind, UnsupportedFeature)

  // 5. Rounded clip depth == 9 -> UnsupportedFeature on BOTH
  let deep_enc = @engine.PacketEncoder::new(
    12U,
    200,
    160,
    1.0,
    @nb.Color::transparent(),
  )
  let deep_sc = @engine.SidecarEncoder::new(12U, 0U)
  for _i = 0; _i < 9; _i = _i + 1 {
    deep_enc.push_clip(0, 0, 200, 160)
    deep_sc.push_rounded_clip(
      (deep_enc.current_cmd_count() - 1).reinterpret_as_uint(),
      0.0,
      0.0,
      200.0,
      160.0,
      8.0,
      8.0,
      8.0,
      8.0,
    )
  }
  for _i = 0; _i < 9; _i = _i + 1 {
    deep_enc.pop_clip()
  }
  check_parity(deep_enc.finish(), deep_sc.finish(), UnsupportedFeature)

  target.destroy()
  app.destroy()
}

///|
test "P2.11 Metal rounded SDF clip: nested clips, (2,1) border zero-sliver, collapsed axis, empty-clip sequence" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 200, 200)
  let shaper = @macos_host.MacosTextShaper::new(app)
  let bg = @nb.Color::rgb(10, 15, 25)
  let red = @nb.Color::rgb(240, 40, 40)
  let green = @nb.Color::rgb(40, 220, 80)

  // 1. Bare Quad -> 2-level nested RoundedClip -> empty nested clip -> Pop -> Pop -> bare sibling Quad
  let enc = @engine.PacketEncoder::new(1U, 200, 200, 1.0, bg)
  let sc = @engine.SidecarEncoder::new(1U, 0U)
  // Bare quad at bottom-right (170..195, 170..195)
  enc.push_quad(
    {
      x: 170.0,
      y: 170.0,
      w: 25.0,
      h: 25.0,
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: green,
      border: @nb.Color::transparent(),
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    },
    1.0,
  )
  // Outer rounded clip (20..180, r=32)
  enc.push_clip(20, 20, 160, 160)
  sc.push_rounded_clip(
    (enc.current_cmd_count() - 1).reinterpret_as_uint(),
    20.0,
    20.0,
    160.0,
    160.0,
    32.0,
    32.0,
    32.0,
    32.0,
  )
  // Inner rounded clip (40..160, r=28)
  enc.push_clip(40, 40, 120, 120)
  sc.push_rounded_clip(
    (enc.current_cmd_count() - 1).reinterpret_as_uint(),
    40.0,
    40.0,
    120.0,
    120.0,
    28.0,
    28.0,
    28.0,
    28.0,
  )
  // Red child quad filling entire viewport + shadow
  enc.push_quad(
    {
      x: 0.0,
      y: 0.0,
      w: 200.0,
      h: 200.0,
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: red,
      border: @nb.Color::transparent(),
      border_width: 0.0,
      shadow_blur: 6.0,
      shadow: @nb.Color::rgba(255, 255, 0, 200),
      shadow_offset_y: 4.0,
      shadow_offset_x: 4.0,
    },
    1.0,
  )
  // Nested empty clip inside rounded clip (must keep Push/Pop balanced!)
  enc.push_clip(0, 0, 0, 0)
  enc.pop_clip()
  enc.pop_clip()
  enc.pop_clip()
  // Bare sibling quad AFTER popping both rounded clips at (5..15, 5..15)
  enc.push_quad(
    {
      x: 5.0,
      y: 5.0,
      w: 10.0,
      h: 10.0,
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: green,
      border: @nb.Color::transparent(),
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    },
    1.0,
  )
  assert_eq(target.submit_packet_ext(enc.finish(), sc.finish()), Accepted)
  // Center (100, 100) is bright red
  assert_true(target.read_pixel(100, 100).r() > 220)
  // Inner clipped corner (42, 42) is clipped to bg!
  assert_eq(target.read_pixel(42, 42), bg)
  // Outer clipped corner (22, 22) is bg!
  assert_eq(target.read_pixel(22, 22), bg)
  // Bare sibling before & after rounded clips are bright green (unclipped!)
  assert_true(target.read_pixel(180, 180).g() > 200)
  assert_true(target.read_pixel(10, 10).g() > 200)

  // 2. Non-uniform scale (2, 1) + 4pt border via Scene::encode_ext -> zero sliver at x=6, y=40!
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(200.0)),
    None,
    -1,
    -1,
  )
  let card = arena.push_box(
    root,
    2UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(100.0))
      .with_h(@engine.Dim::Pt(80.0)),
      overflow: @engine.Overflow::Clip,
      border_width: 4.0,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(20, 20, 40),
      border_color: @nb.Color::rgb(0, 0, 200),
      radius: @nb.Corners::all(20.0),
    }),
    -1,
    -1,
    control_flags=@engine.ctrl_clip_rounded,
  )
  arena.set_transform(
    card,
    {
      translate_x_pt: 0.0,
      translate_y_pt: 0.0,
      scale_x: 2.0,
      scale_y: 1.0,
      pivot_x: 0.0,
      pivot_y: 0.0,
      zooms_text: false,
      rotate: 0.0,
      skew: 0.0,
    },
    [],
  )
  let child = arena.push_box(
    card,
    3UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(100.0))
    .with_h(@engine.Dim::Pt(80.0)),
    Some({ ..@engine.PaintStyle::default(), bg: red, }),
    -1,
    -1,
  )
  arena.set_transform(
    child,
    {
      translate_x_pt: -2.0,
      translate_y_pt: 0.0,
      scale_x: 1.0,
      scale_y: 1.0,
      pivot_x: 0.0,
      pivot_y: 0.0,
      zooms_text: false,
      rotate: 0.0,
      skew: 0.0,
    },
    [],
  )
  arena.set_root(root)
  scene.reconcile_with_springs(arena)
  scene.layout(200.0, 200.0, shaper)
  scene.sync_spring_targets(0UL)
  let _ = scene.evaluate_springs_and_xforms(0UL)
  let (b2, sc2, _) = scene.encode_ext(
    200.0, 200.0, 1.0, bg, @engine.host_cap_all,
  )
  assert_eq(target.submit_packet_ext(b2, sc2), Accepted)
  // Border at (2, 40) is blue; child at (6, 40) (between bw=4 and bw*sx=8) is bright red!
  assert_true(target.read_pixel(2, 40).b() > 160)
  assert_true(target.read_pixel(6, 40).r() > 220)

  // 3. Collapsed axis (w=5, bw=2.5 -> iw=0): zero red child pixels leak!
  let s3 = @engine.Scene::new()
  let a3 = @engine.FrameArena::new()
  let r3 = a3.push_box(
    -1,
    10UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(200.0)),
    None,
    -1,
    -1,
  )
  let thin = a3.push_box(
    r3,
    11UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(5.0))
      .with_h(@engine.Dim::Pt(40.0)),
      overflow: @engine.Overflow::Clip,
      border_width: 2.5,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::transparent(),
      radius: @nb.Corners::all(4.0),
    }),
    -1,
    -1,
    control_flags=@engine.ctrl_clip_rounded,
  )
  let _red_c = a3.push_box(
    thin,
    12UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(20.0))
    .with_h(@engine.Dim::Pt(40.0)),
    Some({ ..@engine.PaintStyle::default(), bg: red, }),
    -1,
    -1,
  )
  a3.set_root(r3)
  s3.reconcile_with_springs(a3)
  s3.layout(200.0, 200.0, shaper)
  let (b3, sc3, _) = s3.encode_ext(200.0, 200.0, 1.0, bg, @engine.host_cap_all)
  assert_eq(sc3.length(), 0)
  assert_eq(target.submit_packet_ext(b3, sc3), Accepted)
  for x = 0; x < 10; x = x + 1 {
    assert_eq(target.read_pixel(x, 20), bg)
  }

  target.destroy()
  app.destroy()
}

///|
test "P2.11 Metal R8 icons: linear alpha bypasses stem darkening, SF Symbol arrow.up/down 1x & 2x orientation" {
  let app = @macos_host.AppContext::new()
  let icon_port = @macos_host.MacosIconPort::new(app)
  let clear_zero = @nb.Color::rgba(0, 0, 0, 0)

  // 1. RawR8 = 128 (0x80) + dark tint rgb(10,10,10) -> linear alpha ~ 128/255 (NOT stem-darkened ~186!)
  let t1 = @macos_host.OffscreenTarget::new(app, 64, 64)
  assert_eq(
    icon_port.register_raw_r8(50UL, 16, 16, Bytes::make(256, b'\x80')),
    true,
  )
  let raw_m = match @engine.IconPort::resolve_icon(icon_port, RawR8(50UL)) {
    Some(m) => m
    None => fail("resolve RawR8(50)")
  }
  let enc1 = @engine.PacketEncoder::new(1U, 64, 64, 1.0, clear_zero)
  let sc1 = @engine.SidecarEncoder::new(1U, raw_m.icon_epoch)
  let dark_tint = @nb.Color::rgb(10, 10, 10)
  let ord1 = enc1.push_icon_quad(
    {
      x: 16.0,
      y: 16.0,
      w: 16.0,
      h: 16.0,
      r_tl: 0.0,
      r_tr: 0.0,
      r_br: 0.0,
      r_bl: 0.0,
      fill: dark_tint,
      border: @nb.Color::transparent(),
      border_width: 0.0,
      shadow_blur: 0.0,
      shadow: @nb.Color::transparent(),
      shadow_offset_y: 0.0,
      shadow_offset_x: 0.0,
    },
    1.0,
  )
  sc1.push_icon_quad(
    ord1.reinterpret_as_uint(),
    raw_m.icon_id,
    dark_tint,
    65535U,
  )
  assert_eq(t1.submit_packet_ext(enc1.finish(), sc1.finish()), Accepted)
  let center_a = t1.read_pixel(24, 24).a()
  assert_true(center_a >= 124 && center_a <= 132)
  // 1px outside icon rect must stay transparent (1px gutter prevents bleed!)
  assert_eq(t1.read_pixel(15, 24).a(), 0)
  assert_eq(t1.read_pixel(32, 24).a(), 0)
  t1.destroy()

  // 2. Asymmetric SF Symbols arrow.up vs arrow.down at 1x and 2x: non-zero alpha + correct top/bottom orientation
  let up_m = match
    @engine.IconPort::resolve_icon(icon_port, SfSymbol("arrow.up", 24.0, 2)) {
    Some(m) => m
    None => fail("resolve SF Symbol arrow.up")
  }
  let down_m = match
    @engine.IconPort::resolve_icon(icon_port, SfSymbol("arrow.down", 24.0, 2)) {
    Some(m) => m
    None => fail("resolve SF Symbol arrow.down")
  }

  let scales : Array[Float] = [1.0, 2.0]
  for sc_f in scales {
    let dim = ((64.0 : Float) * sc_f).to_int()
    let t_sf = @macos_host.OffscreenTarget::new(app, dim, dim)
    let measure_halves = fn(icon_id : UInt32) -> (Int32, Int32) raise {
      let e = @engine.PacketEncoder::new(2U, dim, dim, sc_f, clear_zero)
      let s = @engine.SidecarEncoder::new(2U, up_m.icon_epoch)
      let ox : Float = 16.0 * sc_f
      let oy : Float = 16.0 * sc_f
      let iw : Float = 32.0 * sc_f
      let ih : Float = 32.0 * sc_f
      let o = e.push_icon_quad(
        {
          x: ox,
          y: oy,
          w: iw,
          h: ih,
          r_tl: 0.0,
          r_tr: 0.0,
          r_br: 0.0,
          r_bl: 0.0,
          fill: @nb.Color::rgb(255, 255, 255),
          border: @nb.Color::transparent(),
          border_width: 0.0,
          shadow_blur: 0.0,
          shadow: @nb.Color::transparent(),
          shadow_offset_y: 0.0,
          shadow_offset_x: 0.0,
        },
        1.0,
      )
      s.push_icon_quad(
        o.reinterpret_as_uint(),
        icon_id,
        @nb.Color::rgb(255, 255, 255),
        65535U,
      )
      assert_eq(t_sf.submit_packet_ext(e.finish(), s.finish()), Accepted)
      let rgba = t_sf.read_all_rgba()
      let y0 = oy.to_int()
      let ymid = (oy + ih * 0.5).to_int()
      let y1 = (oy + ih).to_int()
      let x0 = ox.to_int()
      let x1 = (ox + iw).to_int()
      let mut top_sum = 0
      let mut bot_sum = 0
      for y = y0; y < y1; y = y + 1 {
        for x = x0; x < x1; x = x + 1 {
          let a = rgba[(y * dim + x) * 4 + 3].to_int()
          if y < ymid {
            top_sum = top_sum + a
          } else {
            bot_sum = bot_sum + a
          }
        }
      }
      (top_sum, bot_sum)
    }

    let (up_top, up_bot) = measure_halves(up_m.icon_id)
    let (dn_top, dn_bot) = measure_halves(down_m.icon_id)
    // Both must rasterize non-empty alpha (proving RGBA8 scratch extraction works!)
    assert_true(up_top + up_bot > 1000)
    assert_true(dn_top + dn_bot > 1000)
    // arrow.up arrowhead is in top half -> top_sum > bot_sum; arrow.down arrowhead is in bottom half -> bot_sum > top_sum!
    assert_true(up_top > up_bot)
    assert_true(dn_bot > dn_top)
    t_sf.destroy()
  }

  app.destroy()
}

///|
test "P2.11 NeedIconRefresh isolates text shapeTable, atomic epoch release, and rollback safety" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 200, 100)

  let sp = @engine.TextLayoutPort::shape_paragraph(
    shaper, "Hello NativeBit", 14.0, 200.0,
  )
  assert_eq(app.shape_count(), 1)

  assert_eq(
    icon_port.register_raw_r8(101UL, 8, 8, Bytes::make(64, b'\xFF')),
    true,
  )
  let im = match @engine.IconPort::resolve_icon(icon_port, RawR8(101UL)) {
    Some(m) => m
    None => fail("resolve icon 101")
  }
  assert_eq(app.icon_count(), 1)

  let build_pair = fn(
    iid : UInt32,
    iep : UInt32,
  ) -> (FixedArray[Byte], FixedArray[Byte]) raise {
    let enc = @engine.PacketEncoder::new(
      1U,
      200,
      100,
      1.0,
      @nb.Color::rgb(0, 0, 0),
    )
    let sc = @engine.SidecarEncoder::new(1U, iep)
    enc.push_shape(
      sp.shape_id,
      0U,
      1U,
      10.0,
      10.0,
      @nb.Color::rgb(255, 255, 255),
      1.0,
    )
    let o = enc.push_icon_quad(
      {
        x: 100.0,
        y: 10.0,
        w: 16.0,
        h: 16.0,
        r_tl: 0.0,
        r_tr: 0.0,
        r_br: 0.0,
        r_bl: 0.0,
        fill: @nb.Color::rgb(255, 255, 255),
        border: @nb.Color::transparent(),
        border_width: 0.0,
        shadow_blur: 0.0,
        shadow: @nb.Color::transparent(),
        shadow_offset_y: 0.0,
        shadow_offset_x: 0.0,
      },
      1.0,
    )
    sc.push_icon_quad(
      o.reinterpret_as_uint(),
      iid,
      @nb.Color::rgb(255, 255, 255),
      65535U,
    )
    (enc.finish(), sc.finish())
  }

  let (b1, s1) = build_pair(im.icon_id, im.icon_epoch)
  assert_eq(target.submit_packet_ext(b1, s1), Accepted)

  // Release the single icon WITHOUT bumping icon_epoch -> MUST return NeedIconRefresh (5)
  // and keep text shapeTable count == 1!
  @engine.IconPort::release_icon(icon_port, im.icon_id, im.icon_epoch)
  assert_eq(app.icon_count(), 0)
  assert_eq(target.submit_packet_ext(b1, s1), NeedIconRefresh)
  assert_eq(app.shape_count(), 1)

  // Bump icon_epoch -> re-resolve in epoch 2 -> stale epoch-1 release_icon MUST be a no-op!
  let ep2 = app.bump_icon_epoch()
  assert_eq(ep2, 2U)
  assert_eq(app.shape_count(), 1) // bumping icon_epoch never drops text shapes!
  let im2 = match @engine.IconPort::resolve_icon(icon_port, RawR8(101UL)) {
    Some(m) => m
    None => fail("resolve icon 101 in epoch 2")
  }
  assert_eq(im2.icon_epoch, 2U)
  @engine.IconPort::release_icon(icon_port, im2.icon_id, 1U)
  assert_eq(app.icon_count(), 1)
  let (b2, s2) = build_pair(im2.icon_id, im2.icon_epoch)
  assert_eq(target.submit_packet_ext(b2, s2), Accepted)

  // Bump font_epoch -> iconTable stays intact (icon_count == 1), text fails NeedReshape
  let _ = app.bump_font_epoch()
  assert_eq(app.shape_count(), 0)
  assert_eq(app.icon_count(), 1)
  assert_eq(target.submit_packet_ext(b2, s2), NeedReshape)

  target.destroy()
  app.destroy()
}

///|
test "P2.11 non-activating NSPanel probe: isolated NbResourceDomain, unique windowId, zero main shapeId pollution" {
  let app = @macos_host.AppContext::new()
  let main_win = @macos_host.NativeWindow::new(app, b"Main", 320, 240)
  let panel = @macos_host.NativeWindow::new_inspector_panel(
    app, b"Inspector", 280, 200,
  )

  // Shared single AppContext guarantees unique monotonic window_id (1 vs 2) and distinct resource domains
  assert_true(main_win.window_id() != panel.window_id())
  assert_true(
    main_win.resource_domain_handle() != panel.resource_domain_handle(),
  )
  assert_true(panel.resource_domain_handle() != 0L)

  // Showing non-activating panel must NOT make it key window
  panel.show()
  assert_eq(panel.is_key(), false)

  // Shape 5 paragraphs in Inspector panel's isolated domain -> main domain's shape_count stays 0
  // and main domain's first shape STILL receives shape_id == 1U!
  let panel_shaper = @macos_host.MacosTextShaper::for_window(app, panel)
  for i = 0; i < 5; i = i + 1 {
    let psp = @engine.TextLayoutPort::shape_paragraph(
      panel_shaper,
      "Inspector node \{i}",
      12.0,
      240.0,
    )
    assert_eq(psp.shape_id, (i + 1).reinterpret_as_uint())
  }
  assert_eq(app.shape_count(), 0)

  let main_shaper = @macos_host.MacosTextShaper::new(app)
  let msp = @engine.TextLayoutPort::shape_paragraph(
    main_shaper, "Main document text", 14.0, 280.0,
  )
  assert_eq(msp.shape_id, 1U)
  assert_eq(app.shape_count(), 1)

  // Panel offscreen submit uses panel's isolated domain (can draw panel shape_id=1 without colliding with main!)
  let panel_off = @macos_host.OffscreenTarget::new_for_window(panel, 120, 40)
  let penc = @engine.PacketEncoder::new(
    1U,
    120,
    40,
    1.0,
    @nb.Color::rgb(20, 20, 24),
  )
  penc.push_shape(1U, 0U, 1U, 4.0, 4.0, @nb.Color::rgb(240, 240, 240), 1.0)
  assert_eq(
    panel_off.submit_packet_ext(penc.finish(), FixedArray::make(0, b'\x00')),
    Accepted,
  )

  // Verify panel icon port resolves & releases with atomic epoch, AND after panel.destroy()
  // both panel_shaper and panel_icon_port safely return unavailable (zero stale pointer deref!).
  let panel_icons = @macos_host.MacosIconPort::for_window(app, panel)
  let m_panel = @engine.IconPort::resolve_icon(
    panel_icons,
    @engine.IconSource::SfSymbol("arrow.up", 16.0, 1),
  ).unwrap()
  assert_eq(m_panel.icon_epoch, @engine.IconPort::icon_epoch(panel_icons))
  assert_eq(panel_icons.icon_count(), 1)
  @engine.IconPort::release_icon(
    panel_icons,
    m_panel.icon_id,
    m_panel.icon_epoch,
  )
  assert_eq(panel_icons.icon_count(), 0)

  // Mixed validator error parity on native per §2.3: viewport 0x80000000 + NBEX v2 -> UnsupportedFeature
  let bad_enc = @engine.PacketEncoder::new(
    2U,
    120,
    40,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  bad_enc.push_clip(0, 0, 120, 40)
  bad_enc.pop_clip()
  let bad_base = bad_enc.finish()
  bad_base[16] = b'\x00'
  bad_base[17] = b'\x00'
  bad_base[18] = b'\x00'
  bad_base[19] = b'\x80'
  let bad_sc_enc = @engine.SidecarEncoder::new(2U, 0U)
  bad_sc_enc.push_rounded_clip(0U, 0.0, 0.0, 120.0, 40.0, 8.0, 8.0, 8.0, 8.0)
  let bad_sc = bad_sc_enc.finish()
  bad_sc[4] = b'\x02'
  bad_sc[5] = b'\x00'
  assert_eq(panel_off.submit_packet_ext(bad_base, bad_sc), UnsupportedFeature)

  panel_off.destroy()
  panel.destroy()

  // Post-destroy port safety: calls after panel.destroy() MUST return unavailable with zero native deref!
  assert_eq(@engine.TextLayoutPort::font_epoch(panel_shaper), 0U)
  let dead_sp = @engine.TextLayoutPort::shape_paragraph(
    panel_shaper, "after destroy", 12.0, 120.0,
  )
  assert_eq(dead_sp.shape_id, 0U)
  assert_eq(@engine.IconPort::icon_epoch(panel_icons), 0U)
  assert_true(
    @engine.IconPort::resolve_icon(
      panel_icons,
      @engine.IconSource::SfSymbol("arrow.up", 16.0, 1),
    )
    is None,
  )
  @engine.IconPort::release_icon(panel_icons, 1U, 1U)

  main_win.destroy()
  app.destroy()
}
