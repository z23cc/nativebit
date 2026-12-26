///|
test "M1.1 ARC gate: libnb_host_macos.a is compiled with -fobjc-arc (nb_host_arc == 1)" {
  assert_true(@macos_host.host_arc_enabled())
}

///|
test "M1.1 host integration: AppContext lifecycle, Metal device, and engine lowering" {
  let app = @macos_host.AppContext::new()
  assert_true(app.is_alive())
  assert_true(app.metal_available())

  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pct(100.0))
    .with_h(@engine.Dim::Pct(100.0)),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(15, 23, 42), }),
    -1,
    -1,
  )
  let header = arena.push_box(
    root,
    2UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pct(100.0))
    .with_h(@engine.Dim::Pt(78.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_text(
    header,
    3UL,
    @engine.LayoutStyle::default(),
    None,
    "NativeBit Host Integration",
    {
      ..@engine.TextStyle::default(),
      font_size_pt: 20.0,
      color: @nb.Color::rgb(241, 245, 249),
    },
    -1,
    -1,
  )
  let list = arena.push_box(
    root,
    4UL,
    {
      ..@engine.LayoutStyle::default().with_w(@engine.Dim::Pct(100.0)),
      flex_grow: 1.0,
      overflow: @engine.Overflow::Clip,
    },
    None,
    -1,
    -1,
  )
  for i = 0; i < 5; i = i + 1 {
    let base = (100 + i * 10).to_uint64()
    let card = arena.push_box(
      list,
      base,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pct(100.0))
      .with_h(@engine.Dim::Pt(64.0)),
      Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(30, 41, 59), }),
      -1,
      -1,
    )
    let badge = arena.push_box(
      card,
      base + 1UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(38.0))
      .with_h(@engine.Dim::Pt(38.0)),
      None,
      -1,
      -1,
    )
    let _ = arena.push_text(
      badge,
      base + 2UL,
      @engine.LayoutStyle::default(),
      None,
      "🚀",
      {
        ..@engine.TextStyle::default(),
        font_size_pt: 18.0,
        color: @nb.Color::rgb(255, 255, 255),
      },
      -1,
      -1,
    )
    let col = arena.push_box(
      card,
      base + 3UL,
      { ..@engine.LayoutStyle::default(), flex_grow: 1.0, },
      None,
      -1,
      -1,
    )
    let _ = arena.push_text(
      col,
      base + 4UL,
      @engine.LayoutStyle::default(),
      None,
      "Card #\{i + 1}",
      {
        ..@engine.TextStyle::default(),
        font_size_pt: 14.5,
        color: @nb.Color::rgb(241, 245, 249),
      },
      -1,
      -1,
    )
  }
  arena.set_root(root)
  scene.reconcile(arena)
  assert_true(arena.node_count() > 25)

  app.destroy()
  assert_false(app.is_alive())
  assert_false(app.metal_available())
}

///|
fn render_single_quad(
  target : @macos_host.OffscreenTarget,
  bg : @nb.Color,
  q : @engine.NbQuad,
) -> @engine.SubmitResult raise @engine.PacketError {
  let enc = @engine.PacketEncoder::new(1U, 400, 300, 1.0, bg)
  enc.push_quad(q, 1.0)
  let pkt = enc.finish()
  target.submit_packet(pkt)
}

///|
test "M1.1 Metal 64B Quad cutout shadow: transparent/semi-transparent zero bleed, blur=0 sharp, negative dx/dy" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 400, 300)
  let white_bg = @nb.Color::rgb(245, 245, 245)

  // 1. Completely transparent card with strong blurred shadow -> center MUST equal pure background
  let transparent_card : @engine.NbQuad = {
    x: 100.0,
    y: 80.0,
    w: 200.0,
    h: 120.0,
    r_tl: 16.0,
    r_tr: 16.0,
    r_br: 16.0,
    r_bl: 16.0,
    fill: @nb.Color::transparent(),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 10.0,
    shadow: @nb.Color::rgba(0, 0, 0, 200),
    shadow_offset_y: 12.0,
    shadow_offset_x: 10.0,
  }
  assert_eq(render_single_quad(target, white_bg, transparent_card), Accepted)
  let center = target.read_pixel(200, 140)
  assert_eq(center, white_bg)
  // Outside bottom-right (305, 195) is inside shifted shadow -> visibly darkened
  let outside_br = target.read_pixel(305, 195)
  assert_true(outside_br.r() < 220)

  // 2. Semi-transparent glass card WITH shadow vs WITHOUT shadow -> center pixels MUST be identical
  let glass_fill = @nb.Color::rgba(59, 130, 246, 128)
  let glass_shadowed : @engine.NbQuad = {
    ..transparent_card,
    fill: glass_fill,
  }
  let glass_plain : @engine.NbQuad = {
    ..transparent_card,
    fill: glass_fill,
    shadow: @nb.Color::transparent(),
  }
  assert_eq(render_single_quad(target, white_bg, glass_plain), Accepted)
  let ref_center = target.read_pixel(200, 140)
  assert_eq(render_single_quad(target, white_bg, glass_shadowed), Accepted)
  let sh_center = target.read_pixel(200, 140)
  assert_eq(sh_center, ref_center)

  // 3. Sharp shadow (blur == 0.0) with positive dx=12, dy=10 (no MSL smoothstep(0,0) UB)
  let sharp_pos : @engine.NbQuad = {
    ..transparent_card,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::rgba(0, 0, 0, 255),
    shadow_offset_x: 12.0,
    shadow_offset_y: 10.0,
  }
  assert_eq(render_single_quad(target, white_bg, sharp_pos), Accepted)
  assert_eq(target.read_pixel(200, 140), white_bg)
  assert_true(target.read_pixel(306, 140).r() < 20)
  assert_eq(target.read_pixel(94, 140), white_bg)

  // 4. Sharp shadow with negative dx=-12, dy=-10 -> shadow appears on top-left
  let sharp_neg : @engine.NbQuad = {
    ..sharp_pos,
    shadow_offset_x: -12.0,
    shadow_offset_y: -10.0,
  }
  assert_eq(render_single_quad(target, white_bg, sharp_neg), Accepted)
  assert_eq(target.read_pixel(200, 140), white_bg)
  assert_true(target.read_pixel(94, 140).r() < 20)
  assert_eq(target.read_pixel(306, 140), white_bg)

  target.destroy()
  app.destroy()
}

///|
test "macOS TextLayoutPort shapes a monospace paragraph without runs" {
  let app = @macos_host.AppContext::new()
  defer app.destroy()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let style = { ..@engine.TextStyle::default(), font_size_pt: 20.0, }.with_format(
    family=Mono,
  )
  let shape = (text : String) => {
    @engine.TextLayoutPort::shape_styled(
      shaper,
      @engine.StyledText::new(text, style, -1.0),
    )
  }
  let narrow = shape("iiii")
  let wide = shape("MMMM")
  assert_true(narrow.shape_id != 0U)
  assert_true(wide.shape_id != 0U)
  assert_true(narrow.width_pt > 0.0)
  assert_eq(narrow.width_pt, wide.width_pt)
  @engine.TextLayoutPort::release_shape(shaper, narrow.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, wide.shape_id)
}

///|
test "M1.1 CoreText TextLayoutPort + Dual Atlas (R8 mono & BGRA8 Color Emoji) + NeedReshape" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 800, 240)
  let bg = @nb.Color::rgb(20, 24, 34)

  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(400.0))
      .with_h(@engine.Dim::Pt(120.0)),
      pad_t: 20.0,
      pad_r: 20.0,
      pad_b: 20.0,
      pad_l: 20.0,
    },
    Some({ ..@engine.PaintStyle::default(), bg, }),
    -1,
    -1,
  )
  let _ = arena.push_text(
    root,
    2UL,
    @engine.LayoutStyle::default(),
    None,
    "NativeBit 你好 🚀",
    {
      ..@engine.TextStyle::default(),
      font_size_pt: 28.0,
      color: @nb.Color::rgb(245, 245, 245),
    },
    -1,
    -1,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(400.0, 120.0, shaper)
  let pkt1 = scene.encode(400.0, 120.0, 2.0, bg)
  let r1 = target.submit_packet(pkt1)
  assert_eq(r1, Accepted)

  // Scan rendered text band (y in [40..130], x in [40..600]) for bright mono pixels AND colorful Emoji pixels
  let mut bright_mono = 0
  let mut colorful_emoji = 0
  for y = 40; y < 130; y = y + 2 {
    for x = 40; x < 600; x = x + 2 {
      let px = target.read_pixel(x, y)
      let max_ch = if px.r() >= px.g() && px.r() >= px.b() {
        px.r()
      } else if px.g() >= px.b() {
        px.g()
      } else {
        px.b()
      }
      let min_ch = if px.r() <= px.g() && px.r() <= px.b() {
        px.r()
      } else if px.g() <= px.b() {
        px.g()
      } else {
        px.b()
      }
      if max_ch > 140 && max_ch - min_ch <= 15 {
        bright_mono = bright_mono + 1
      }
      if max_ch - min_ch > 35 && max_ch > 80 {
        colorful_emoji = colorful_emoji + 1
      }
    }
  }
  assert_true(bright_mono > 20)
  assert_true(colorful_emoji > 5)

  // Host font_epoch bump -> stale packet yields NeedReshape -> scene recovers cleanly without losing text
  let _ = app.bump_font_epoch()
  assert_eq(target.submit_packet(pkt1), NeedReshape)
  scene.on_submit_result(NeedReshape, 400.0, 120.0)
  scene.layout(400.0, 120.0, shaper)
  let pkt2 = scene.encode(400.0, 120.0, 2.0, bg)
  let r2 = target.submit_packet(pkt2)
  assert_eq(r2, Accepted)
  assert_eq(scene.font_epoch(), 2U)

  let mut bright_after = 0
  for y = 40; y < 130; y = y + 4 {
    for x = 40; x < 600; x = x + 4 {
      let px = target.read_pixel(x, y)
      if px.r() > 140 && px.g() > 140 && px.b() > 140 {
        bright_after = bright_after + 1
      }
    }
  }
  assert_true(bright_after > 5)

  target.destroy()
  app.destroy()
}

///|
test "M1.1 Metal clip stack clips overflowing child and skips draws inside empty clip" {
  let app = @macos_host.AppContext::new()
  let target = @macos_host.OffscreenTarget::new(app, 200, 200)
  let bg = @nb.Color::rgb(10, 10, 10)
  let red = @nb.Color::rgb(240, 40, 40)
  let green = @nb.Color::rgb(40, 220, 80)

  let enc = @engine.PacketEncoder::new(1U, 200, 200, 1.0, bg)
  let big_red : @engine.NbQuad = {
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
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  enc.push_clip(20, 20, 60, 60)
  enc.push_quad(big_red, 1.0)
  // Empty clip intersection (disjoint from [20..80]) MUST skip green quad without corrupting stack
  enc.push_clip(120, 120, 40, 40)
  enc.push_quad({ ..big_red, fill: green, }, 1.0)
  enc.pop_clip()
  enc.pop_clip()

  let pkt = enc.finish()
  assert_eq(target.submit_packet(pkt), Accepted)
  assert_eq(target.read_pixel(50, 50), red) // inside clip
  assert_eq(target.read_pixel(140, 140), bg) // outside clip & empty intersection skipped
  assert_eq(target.read_pixel(5, 5), bg) // outside clip

  target.destroy()
  app.destroy()
}

///|
fn patch_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off + 0] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
test "M1.1 regression: aborted frame never poisons glyphCache, strict NBFP v1 validation, zero-area quad cull" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 320, 120)
  let bg = @nb.Color::rgb(15, 20, 30)

  // 1. Aborted frame (valid DrawShape followed by invalid shape_id -> NeedReshape)
  // MUST roll back staged glyphCache entries so subsequent valid frame still renders pixels.
  let shaped = @engine.TextLayoutPort::shape_paragraph(
    shaper, "Hello World", 20.0, -1.0,
  )
  assert_true(shaped.shape_id != 0U)

  let enc_abort = @engine.PacketEncoder::new(1U, 320, 120, 2.0, bg)
  enc_abort.push_shape(
    shaped.shape_id,
    0U,
    shaped.lines.length().reinterpret_as_uint(),
    20.0,
    20.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  enc_abort.push_shape(
    999999U,
    0U,
    1U,
    20.0,
    60.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  assert_eq(target.submit_packet(enc_abort.finish()), NeedReshape)

  let enc_ok = @engine.PacketEncoder::new(2U, 320, 120, 2.0, bg)
  enc_ok.push_shape(
    shaped.shape_id,
    0U,
    shaped.lines.length().reinterpret_as_uint(),
    20.0,
    20.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  assert_eq(target.submit_packet(enc_ok.finish()), Accepted)
  let mut lit = 0
  for y = 10; y < 90; y = y + 2 {
    for x = 10; x < 300; x = x + 2 {
      let px = target.read_pixel(x, y)
      if px.r() > 140 && px.g() > 140 && px.b() > 140 {
        lit = lit + 1
      }
    }
  }
  assert_true(lit > 20)

  // 2. Out-of-bounds line range & uint32 overflow in DrawShape MUST return Retry
  let enc_oob = @engine.PacketEncoder::new(3U, 320, 120, 1.0, bg)
  enc_oob.push_shape(
    shaped.shape_id,
    2U,
    1U,
    10.0,
    10.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  assert_eq(target.submit_packet(enc_oob.finish()), Retry)

  let enc_ovf = @engine.PacketEncoder::new(4U, 320, 120, 1.0, bg)
  enc_ovf.push_shape(
    shaped.shape_id,
    0xFFFFFFFFU,
    2U,
    10.0,
    10.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  assert_eq(target.submit_packet(enc_ovf.finish()), Retry)

  // 3. Raw zero-area quad patched directly into valid packet MUST be culled in vertex shader
  let enc_q = @engine.PacketEncoder::new(5U, 320, 120, 1.0, bg)
  let q_unit : @engine.NbQuad = {
    x: 8.5,
    y: 0.0,
    w: 10.0,
    h: 12.0,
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
  enc_q.push_quad(q_unit, 1.0)
  let pkt_zero = enc_q.finish()
  // Quad payload starts at offset 64 + 32 = 96; field w is at +8
  patch_u32_le(pkt_zero, 96 + 8, (0.0 : Float).reinterpret_as_uint())
  assert_eq(target.submit_packet(pkt_zero), Accepted)
  assert_eq(target.read_pixel(8, 6), bg)
  assert_eq(target.read_pixel(9, 6), bg)

  // 4. Strict NBFP v1 header/reserved validation: non-zero aux_offset and quad.reserved MUST return Retry
  let pkt_bad_aux = enc_q.finish()
  patch_u32_le(pkt_bad_aux, 48, 64U)
  assert_eq(target.submit_packet(pkt_bad_aux), Retry)

  let pkt_bad_res = enc_q.finish()
  patch_u32_le(pkt_bad_res, 96 + 60, 1U)
  assert_eq(target.submit_packet(pkt_bad_res), Retry)

  // 5. CoreText trailing newline parity, unconstrained (-1.0) vs narrowest wrap (0.0), & trailing whitespace exclusion
  let s_nl = @engine.TextLayoutPort::shape_paragraph(shaper, "\n", 14.0, -1.0)
  assert_eq(s_nl.lines.length(), 1)
  let s_anl = @engine.TextLayoutPort::shape_paragraph(shaper, "A\n", 14.0, -1.0)
  assert_eq(s_anl.lines.length(), 1)
  let s_nlnl = @engine.TextLayoutPort::shape_paragraph(
    shaper, "\n\n", 14.0, -1.0,
  )
  assert_eq(s_nlnl.lines.length(), 2)
  let s_ab = @engine.TextLayoutPort::shape_paragraph(shaper, "A\nB", 14.0, -1.0)
  assert_eq(s_ab.lines.length(), 2)
  let s_zero = @engine.TextLayoutPort::shape_paragraph(shaper, "abc", 14.0, 0.0)
  assert_eq(s_zero.lines.length(), 3)
  let s_zero_emoji = @engine.TextLayoutPort::shape_paragraph(
    shaper, "🚀", 14.0, 0.0,
  )
  assert_eq(s_zero_emoji.lines.length(), 1)
  assert_eq(s_zero_emoji.lines[0].utf16_len, 2)
  let s_wrap = @engine.TextLayoutPort::shape_paragraph(
    shaper, "aaaa bbbb", 14.0, 33.0,
  )
  assert_true(s_wrap.width_pt <= 33.01)

  @engine.TextLayoutPort::release_shape(shaper, shaped.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_nl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_anl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_nlnl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_ab.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_zero.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_zero_emoji.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_wrap.shape_id)
  target.destroy()
  app.destroy()
}

///|
test "M1.1 regression: exact-scale glyph cache determinism and >1024px oversized glyph acceptance" {
  let bg = @nb.Color::rgb(12, 16, 24)
  let fg = @nb.Color::rgb(255, 255, 255)

  // 1. Cache history (1.0x then 1.007x) MUST produce identical pixels to clean 1.007x
  let app_warm = @macos_host.AppContext::new()
  let shaper_warm = @macos_host.MacosTextShaper::new(app_warm)
  let t_warm = @macos_host.OffscreenTarget::new(app_warm, 400, 480)
  let s_warm = @engine.TextLayoutPort::shape_paragraph(
    shaper_warm, "X", 512.0, -1.0,
  )
  let enc_1x = @engine.PacketEncoder::new(1U, 400, 480, 1.0, bg)
  enc_1x.push_shape(s_warm.shape_id, 0U, 1U, 10.0, 10.0, fg, 1.0)
  assert_eq(t_warm.submit_packet(enc_1x.finish()), Accepted)

  let enc_1007_warm = @engine.PacketEncoder::new(2U, 400, 480, 1.007, bg)
  enc_1007_warm.push_shape(s_warm.shape_id, 0U, 1U, 10.0, 10.0, fg, 1.0)
  assert_eq(t_warm.submit_packet(enc_1007_warm.finish()), Accepted)

  let app_cold = @macos_host.AppContext::new()
  let shaper_cold = @macos_host.MacosTextShaper::new(app_cold)
  let t_cold = @macos_host.OffscreenTarget::new(app_cold, 400, 480)
  let s_cold = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "X", 512.0, -1.0,
  )
  let enc_1007_cold = @engine.PacketEncoder::new(1U, 400, 480, 1.007, bg)
  enc_1007_cold.push_shape(s_cold.shape_id, 0U, 1U, 10.0, 10.0, fg, 1.0)
  assert_eq(t_cold.submit_packet(enc_1007_cold.finish()), Accepted)

  let mut diff_px = 0
  for y = 0; y < 480; y = y + 4 {
    for x = 0; x < 400; x = x + 4 {
      if t_warm.read_pixel(x, y) != t_cold.read_pixel(x, y) {
        diff_px = diff_px + 1
      }
    }
  }
  assert_eq(diff_px, 0)

  // 2. Oversized glyph working set (1000pt @ 2.0x "ABCDEFGHIJKLMN" > 8 atlas pages) MUST use
  // submission-private transient overflow pages and return Accepted (never Retry livelock),
  // AND any finite positive scale (e.g. 17.0x) matching PacketEncoder MUST be accepted.
  let s_huge = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ABCDEFGHIJKLMN", 1000.0, -1.0,
  )
  let enc_huge = @engine.PacketEncoder::new(2U, 400, 480, 2.0, bg)
  enc_huge.push_shape(s_huge.shape_id, 0U, 1U, 0.0, -400.0, fg, 1.0)
  assert_eq(t_cold.submit_packet(enc_huge.finish()), Accepted)
  let _ = t_cold.read_pixel(0, 0)
  assert_eq(t_cold.submit_packet(enc_huge.finish()), Accepted)

  let enc_s17 = @engine.PacketEncoder::new(3U, 400, 480, 17.0, bg)
  assert_eq(t_cold.submit_packet(enc_s17.finish()), Accepted)

  // 3. Tall stacked combining marks (A + 20x U+0301) extending upward into ancestor clip [0, 100)
  // MUST NOT be culled by Scene::encode and MUST render visible ink inside [0, 100).
  let zalgo = "A\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}\u{0301}"
  let t_z = @macos_host.OffscreenTarget::new(app_cold, 200, 200)
  let arena_z = @engine.FrameArena::new()
  let scene_z = @engine.Scene::new()
  let clip_st : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    overflow: Clip,
  }
  let rz = arena_z.push_box(-1, 1UL, clip_st, None, -1, -1)
  let _ = arena_z.push_text(
    rz,
    2UL,
    { ..@engine.LayoutStyle::default(), margin_t: 120.0, },
    None,
    zalgo,
    { ..@engine.TextStyle::default(), font_size_pt: 32.0, color: fg, },
    -1,
    -1,
  )
  arena_z.set_root(rz)
  scene_z.reconcile(arena_z)
  scene_z.layout(200.0, 200.0, shaper_cold)
  let pkt_z = scene_z.encode(200.0, 200.0, 1.0, bg)
  assert_eq(t_z.submit_packet(pkt_z), Accepted)
  let mut zalgo_ink = 0
  for y = 0; y < 100; y = y + 1 {
    for x = 0; x < 40; x = x + 1 {
      let px = t_z.read_pixel(x, y)
      if px.r() > 80 {
        zalgo_ink = zalgo_ink + 1
      }
    }
  }
  assert_true(zalgo_ink > 10)

  // 4. CoreText '\r' / U+2028 break identically for unconstrained (-1.0) and constrained (200.0)
  let s_cr0 = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ab\rcd", 14.0, -1.0,
  )
  let s_cr200 = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ab\rcd", 14.0, 200.0,
  )
  assert_eq(s_cr0.lines.length(), 2)
  assert_eq(s_cr200.lines.length(), 2)
  let s_ls0 = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ab\u{2028}cd", 14.0, -1.0,
  )
  assert_eq(s_ls0.lines.length(), 2)

  @engine.TextLayoutPort::release_shape(shaper_cold, s_cr0.shape_id)
  @engine.TextLayoutPort::release_shape(shaper_cold, s_cr200.shape_id)
  @engine.TextLayoutPort::release_shape(shaper_cold, s_ls0.shape_id)
  t_z.destroy()

  @engine.TextLayoutPort::release_shape(shaper_warm, s_warm.shape_id)
  @engine.TextLayoutPort::release_shape(shaper_cold, s_cold.shape_id)
  @engine.TextLayoutPort::release_shape(shaper_cold, s_huge.shape_id)
  t_warm.destroy()
  app_warm.destroy()
  t_cold.destroy()
  app_cold.destroy()
}

///|
priv struct Gate5State {
  dark : @signal.Signal[Bool]
  clicks : @signal.Signal[Int32]
  selected : @signal.Signal[Int32]
}

///|
fn gate5_app(rt : MetalFixture) -> Gate5State raise {
  let root = rt.root
  let scope = root.scope()
  let scene = rt.driver.scene()
  let state : Gate5State = {
    dark: scope.signal(true),
    clicks: scope.signal(0),
    selected: scope.signal(0),
  }
  let full = @engine.LayoutStyle::default().with_w(Pct(100.0))
  assert_true(
    root.write_layout({ ..padded(full.with_h(Pct(100.0)), 20.0), gap: 16.0, }),
  )
  root.bind_paint(() => {
    Some(
      solid(
        if state.dark.get() {
          @nb.Color::rgb(15, 23, 42)
        } else {
          @nb.Color::rgb(241, 245, 249)
        },
      ),
    )
  })
  let header = @signal.NodeHandle::box(scope, scene, 101UL, layout={
    ..padded(full.with_h(Pt(78.0)), 16.0),
    direction: Row,
    flex_shrink: 0.0,
    gap: 16.0,
    align_items: Center,
    justify_content: SpaceBetween,
  })
  assert_true(root.append(header))
  let title = @signal.NodeHandle::box(scope, scene, 102UL, layout={
    ..@engine.LayoutStyle::default(),
    flex_grow: 1.0,
  })
  assert_true(header.append(title))
  assert_true(
    title.append(
      @signal.NodeHandle::text(scope, scene, 103UL, "Gate5 Title", style={
        ..@engine.TextStyle::default(),
        font_size_pt: 20.0,
      }),
    ),
  )
  let toggle = @signal.NodeHandle::box(scope, scene, 104UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(138.0)).with_h(Pt(38.0)),
    flex_shrink: 0.0,
  })
  assert_true(header.append(toggle))
  assert_true(
    toggle.append(
      @signal.NodeHandle::text(scope, scene, 105UL, "Theme", style={
        ..@engine.TextStyle::default(),
        font_size_pt: 13.5,
      }),
    ),
  )
  assert_true(scene.set_control_flags(toggle.id(), @engine.ctrl_focusable))
  assert_true(
    rt.driver.on_action(toggle, () => {
      state.dark.update(dark => !dark)
      state.clicks.update(n => n + 1)
    }),
  )
  let list = @signal.NodeHandle::box(scope, scene, 106UL, layout={
    ..padded(full, 4.0),
    flex_grow: 1.0,
    gap: 10.0,
    overflow: Clip,
  })
  assert_true(root.append(list))
  for i in 0..<20 {
    let card = @signal.NodeHandle::box(scope, scene, (i + 1).to_uint64(), layout={
      ..padded(full.with_h(Pt(64.0)), 12.0),
      direction: Row,
      flex_shrink: 0.0,
    })
    assert_true(list.append(card))
    card.bind_paint(() => {
      Some(
        solid(
          if state.dark.get() {
            @nb.Color::rgba(30, 41, 59, 215)
          } else {
            @nb.Color::rgba(255, 255, 255, 240)
          },
        ),
      )
    })
    let flags = if i == 2 {
      @engine.ctrl_focusable | @engine.ctrl_disabled
    } else {
      @engine.ctrl_focusable
    }
    assert_true(scene.set_control_flags(card.id(), flags))
    assert_true(
      rt.driver.on_action(card, () => {
        state.selected.set(i)
        state.clicks.update(n => n + 1)
      }),
    )
    assert_true(
      card.append(
        @signal.NodeHandle::text(
          scope,
          scene,
          (i + 201).to_uint64(),
          "Card #\{i + 1}",
          style={ ..@engine.TextStyle::default(), font_size_pt: 14.5, },
        ),
      ),
    )
  }
  state
}

///|
test "M1.1 Exit Gate 5: C->MoonBit binary event ring parity, monotonic clock, and deterministic dump_tree" {
  // 1. Monotonic host clock
  let t0 = @macos_host.host_now_ns()
  let t1 = @macos_host.host_now_ns()
  assert_true(t0 > 0UL && t1 >= t0)

  // 2. Headless C binary event encoder -> MoonBit decode_event_ring round-trip
  let app = @macos_host.AppContext::new()
  assert_eq(app.poll_events(wait_ms=0).length(), 0)
  assert_eq(app.test_enqueue_sample_events(7U), 4)
  let evs = app.poll_events(wait_ms=0)
  assert_eq(evs.length(), 4)
  assert_true(evs[0] is Pointer(7U, _, 1U, Down, Primary, 1U, 120.5, 44.25))
  assert_true(
    evs[1] is Scroll(7U, _, Changed, None, true, 0U, 120.5, 44.25, 0.0, 28.0),
  )
  assert_true(
    evs[2] is Key(7U, _, 48U, 8U, Down, false, false, 0U, 0UL, "🚀", _),
  )
  assert_true(evs[3] is Signal(7U, _, ViewportChanged(1600, 1200, 2.0)))
  // Queue drained cleanly
  assert_eq(app.poll_events(wait_ms=0).length(), 0)

  // 3. Pure logic determinism: two fresh Runtimes fed identical HostEvent sequences produce
  // byte-identical dump_tree() output (M1.1 Exit Gate 5).
  let run_script = fn() -> String raise {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let rt = MetalFixture::new(820.0, 640.0, 2.0)
    let state = gate5_app(rt)
    rt.frame([], 1000UL, shaper)
    // Standalone Secondary right-click on theme button must NOT toggle theme
    rt.window.now = 1700UL
    rt.host.handle_events([
      Pointer(1U, 1500UL, 10U, Down, Secondary, 0U, 710.0, 58.0),
      Pointer(1U, 1600UL, 10U, Up, Secondary, 0U, 710.0, 58.0),
    ])
    assert_eq(rt.host.step_report(shaper).error, 0)
    assert_true(state.dark.peek())
    assert_eq(state.clicks.peek(), 0)
    // Scroll down card list + chorded Primary click on theme toggle + Disabled card #3 blocked + enabled card #4 clicked
    rt.frame(
      [
        Scroll(1U, 2000UL, Changed, None, true, 0U, 400.0, 300.0, 0.0, 140.0),
        Pointer(1U, 3000UL, 1U, Down, Primary, 0U, 710.0, 58.0),
        Pointer(1U, 3100UL, 2U, Down, Secondary, 0U, 710.0, 58.0),
        Pointer(1U, 3200UL, 2U, Up, Secondary, 0U, 710.0, 58.0),
        Pointer(1U, 3500UL, 1U, Up, Primary, 0U, 710.0, 58.0),
        // (300, 300) hits Disabled Card #3 (index 2) -> MUST be blocked
        Pointer(1U, 4000UL, 3U, Down, Primary, 0U, 300.0, 300.0),
        Pointer(1U, 4200UL, 3U, Up, Primary, 0U, 300.0, 300.0),
        // (300, 370) hits enabled Card #4 (index 3) -> selects index 3
        Pointer(1U, 4400UL, 4U, Down, Primary, 0U, 300.0, 370.0),
        Pointer(1U, 4600UL, 4U, Up, Primary, 0U, 300.0, 370.0),
      ],
      5000UL,
      shaper,
    )
    assert_false(state.dark.peek())
    assert_eq(state.clicks.peek(), 2)
    assert_eq(state.selected.peek(), 3)
    let scene = rt.driver.scene()
    let root_children = scene.children_ids(rt.driver.root().unwrap().id())
    assert_eq(root_children.length(), 2)
    assert_eq(scene.scroll_offset(root_children[1]), Some((0.0, 140.0)))
    let dump = scene.dump_tree()
    rt.close(shaper)
    dump
  }
  let dump_a = run_script()
  let dump_b = run_script()
  assert_eq(dump_a, dump_b)
  assert_true(dump_a.length() > 500)

  // 4. Upgraded scrollable card-list renders cleanly to Metal OffscreenTarget in Dark & Light
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 1640, 1280)
  let rt = MetalFixture::new(820.0, 640.0, 2.0, target~)
  let state = gate5_app(rt)
  rt.frame([], 1000UL, shaper)
  assert_eq(target.read_pixel(4, 4), @nb.Color::rgb(15, 23, 42))
  rt.frame(
    [
      Pointer(1U, 1500UL, 1U, Down, Primary, 0U, 710.0, 58.0),
      Pointer(1U, 1600UL, 1U, Up, Primary, 0U, 710.0, 58.0),
      Scroll(1U, 2000UL, Changed, None, true, 0U, 400.0, 300.0, 0.0, 120.0),
    ],
    2000UL,
    shaper,
  )
  assert_false(state.dark.peek())
  // Corner background pixel matches light theme (#F1F5F9)
  let bg_px = target.read_pixel(4, 4)
  assert_eq(bg_px, @nb.Color::rgb(241, 245, 249))
  rt.close(shaper)

  target.destroy()
  app.destroy()
}

///|
fn render_text_card_scene(
  shaper : @macos_host.MacosTextShaper,
  w_pt : Float,
  h_pt : Float,
  scale : Float,
  title : String,
  body : String,
  focus_outline : Bool,
) -> FixedArray[Byte] raise {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pct(100.0))
      .with_h(@engine.Dim::Pct(100.0)),
      pad_t: 12.0,
      pad_r: 12.0,
      pad_b: 12.0,
      pad_l: 12.0,
    },
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(15, 23, 42), }),
    -1,
    -1,
  )
  let card = arena.push_box(
    root,
    2UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(w_pt - 24.0))
      .with_h(@engine.Dim::Pt(h_pt - 24.0)),
      pad_t: 14.0,
      pad_r: 14.0,
      pad_b: 14.0,
      pad_l: 14.0,
      gap: 8.0,
      border_width: 1.0,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(24, 34, 52),
      border_color: @nb.Color::rgb(71, 85, 105),
      radius: @nb.Corners::all(10.0),
    }),
    -1,
    -1,
    control_flags=@engine.ctrl_focusable,
    state_deltas=[
      {
        mask: @engine.StateMask::focus_visible(),
        patch: @engine.patch().outline(
          2.0,
          @nb.Color::rgb(56, 189, 248),
          offset_pt=2.0,
        ),
      },
    ],
  )
  let _ = arena.push_text(
    card,
    3UL,
    @engine.LayoutStyle::default(),
    None,
    title,
    {
      ..@engine.TextStyle::default(),
      font_size_pt: 18.0,
      color: @nb.Color::rgb(241, 245, 249),
    },
    -1,
    -1,
  )
  let _ = arena.push_text(
    card,
    4UL,
    @engine.LayoutStyle::default(),
    None,
    body,
    {
      ..@engine.TextStyle::default(),
      font_size_pt: 14.0,
      color: @nb.Color::rgb(148, 163, 184),
    },
    -1,
    -1,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(w_pt, h_pt, shaper)
  if focus_outline {
    // Tab focuses the card with focus_visible=true -> emits non-layout outline Quad
    assert_true(scene.apply_key(48U, 0U, Down, false, "\t"))
  }
  scene.encode(w_pt, h_pt, scale, @nb.Color::rgb(15, 23, 42))
}

///|
fn assert_targets_pixel_identical(
  a : @macos_host.OffscreenTarget,
  b : @macos_host.OffscreenTarget,
  w : Int32,
  h : Int32,
) -> Unit raise {
  let pa = a.read_all_rgba()
  let pb = b.read_all_rgba()
  let expected = w * h * 4
  assert_eq(pa.length(), expected)
  assert_eq(pb.length(), expected)
  let mut mismatches = 0
  for i = 0; i < expected; i = i + 4 {
    if pa[i] != pb[i] ||
      pa[i + 1] != pb[i + 1] ||
      pa[i + 2] != pb[i + 2] ||
      pa[i + 3] != pb[i + 3] {
      mismatches = mismatches + 1
    }
  }
  assert_eq(mismatches, 0)
}

///|
test "M1.2 Exit Gate 2: v1 freeze dual-scale 1x/2x + small-atlas forced eviction + interleaved --snap + mid-flight target destroy + single-window NeedFull" {
  // Build clean isolated single-window baselines (1x, 2x with focus outline, and --snap)
  let text_1x_t = "Window A 1x 中文测试 🚀"
  let text_1x_b = "ABCDEFGHIJKLMN 0123456789 零依赖原生图形引擎验证"
  let text_2x_t = "Window B 2x Retina 焦点环 ⚡️"
  let text_2x_b = "OPQRSTUVWXYZ abcdefghijklmn 跨屏驱逐零污染门禁"
  let text_snap_t = "Interleaved Snap 离屏快照 🎨"
  let text_snap_b = "一二三四五六七八九十 壹贰叁肆伍陆柒捌玖拾"

  let base_app_1x = @macos_host.AppContext::new()
  let base_sh_1x = @macos_host.MacosTextShaper::new(base_app_1x)
  let base_t_1x = @macos_host.OffscreenTarget::new(base_app_1x, 280, 140)
  let pkt_b1 = render_text_card_scene(
    base_sh_1x, 280.0, 140.0, 1.0, text_1x_t, text_1x_b, false,
  )
  assert_eq(base_t_1x.submit_packet(pkt_b1), Accepted)

  let base_app_2x = @macos_host.AppContext::new()
  let base_sh_2x = @macos_host.MacosTextShaper::new(base_app_2x)
  let base_t_2x = @macos_host.OffscreenTarget::new(base_app_2x, 560, 280)
  let pkt_b2 = render_text_card_scene(
    base_sh_2x, 280.0, 140.0, 2.0, text_2x_t, text_2x_b, true,
  )
  assert_eq(base_t_2x.submit_packet(pkt_b2), Accepted)
  // Verify focus outline cyan pixel (#38BDF8) rendered outside the card border on 2x baseline
  // Card sits at (12..268, 12..128) pt; outline expands to (8..272, 8..132) pt = (16..544, 16..264) px
  let outline_px = base_t_2x.read_pixel(280, 18)
  assert_true(outline_px.b() > 200 && outline_px.g() > 150)

  let base_app_snap = @macos_host.AppContext::new()
  let base_sh_snap = @macos_host.MacosTextShaper::new(base_app_snap)
  let base_t_snap = @macos_host.OffscreenTarget::new(base_app_snap, 480, 220)
  let pkt_bs = render_text_card_scene(
    base_sh_snap, 240.0, 110.0, 2.0, text_snap_t, text_snap_b, false,
  )
  assert_eq(base_t_snap.submit_packet(pkt_bs), Accepted)

  // Now run ALL targets on ONE shared AppContext with tiny atlas (128x128, max 2 pages)
  // to deterministically force real LRU page evictions under 1x/2x + interleaved snap + destroy!
  let shared = @macos_host.AppContext::new()
  assert_true(shared.configure_atlas(128, 2))
  let sh = @macos_host.MacosTextShaper::new(shared)
  let epoch_before = shared.font_epoch()

  let t_1x = @macos_host.OffscreenTarget::new(shared, 280, 140)
  let t_2x = @macos_host.OffscreenTarget::new(shared, 560, 280)
  let t_snap = @macos_host.OffscreenTarget::new(shared, 480, 220)

  // Helper that retries transient Retry (when both tiny pages are pinned by in-flight CBs)
  let submit_with_retry = fn(
    tgt : @macos_host.OffscreenTarget,
    pkt : FixedArray[Byte],
  ) -> Unit {
    let mut tries = 0
    while tries < 200 {
      match tgt.submit_packet(pkt) {
        Accepted => return
        Retry => {
          // Reading a pixel from t_1x drains completed GPU work without blocking permanently
          let _ = t_1x.read_pixel(0, 0)
          tries = tries + 1
        }
        other => abort("unexpected submit result: \{@debug.to_string(other)}")
      }
    }
    abort("submit_with_retry exceeded budget")
  }

  // Fill tiny atlas with multiple distinct CJK / Latin / Emoji frames across 1x & 2x + mid-flight destroy
  let churn_texts = [
    "甲乙丙丁戊己庚辛壬癸子丑寅卯辰巳午未申酉戌亥", "天地玄黄宇宙洪荒日月盈昃辰宿列张寒来暑往秋收冬藏",
    "闰余成岁律吕调阳云腾致雨露结为霜金生丽水玉出昆冈", "剑号巨阙珠称夜光果珍李柰菜重芥姜海咸河淡鳞潜羽翔",
  ]
  for i = 0; i < churn_texts.length(); i = i + 1 {
    let temp = @macos_host.OffscreenTarget::new(shared, 480, 200)
    let p = render_text_card_scene(
      sh,
      240.0,
      100.0,
      2.0,
      churn_texts[i],
      "Stress #\{i} 🚀⚡️🎨✨",
      false,
    )
    submit_with_retry(temp, p)
    // Destroy target immediately while CB may still be in flight (simulating mid-flight window close)
    temp.destroy()
    // Wait once via t_1x readback between rounds so unpinned pages get LRU-evicted deterministically
    let _ = t_1x.read_pixel(0, 0)
  }

  // Trigger single-window NeedFull on t_2x (mismatched 280x140 packet sent to 560x280 target):
  // MUST return NeedFull WITHOUT bumping shared font_epoch or clearing shared glyph pages!
  let pkt_1x = render_text_card_scene(
    sh, 280.0, 140.0, 1.0, text_1x_t, text_1x_b, false,
  )
  assert_eq(t_2x.submit_packet(pkt_1x), NeedFull)
  assert_eq(shared.font_epoch(), epoch_before)

  // Now render final 1x, 2x (with focus outline), and interleaved --snap frames on shared AppContext
  let pkt_2x = render_text_card_scene(
    sh, 280.0, 140.0, 2.0, text_2x_t, text_2x_b, true,
  )
  let pkt_snap = render_text_card_scene(
    sh, 240.0, 110.0, 2.0, text_snap_t, text_snap_b, false,
  )
  submit_with_retry(t_1x, pkt_1x)
  submit_with_retry(t_2x, pkt_2x)
  submit_with_retry(t_snap, pkt_snap)

  // Confirm forced small-atlas evictions actually happened and font_epoch stayed untouched!
  assert_true(shared.atlas_evictions() > 0U)
  assert_eq(shared.font_epoch(), epoch_before)

  // Pixel-exact comparison (EVERY pixel, all 4 RGBA channels!) against clean isolated baselines (0 mismatches!)
  assert_targets_pixel_identical(t_1x, base_t_1x, 280, 140)
  assert_targets_pixel_identical(t_2x, base_t_2x, 560, 280)
  assert_targets_pixel_identical(t_snap, base_t_snap, 480, 220)

  // Codex P2 regression: rejected NeedReshape frame (valid shape followed by stale shape_id)
  // MUST pre-validate before rasterizing and NEVER advance atlas evictions.
  let ev_before_reject = shared.atlas_evictions()
  let bad_enc = @engine.PacketEncoder::new(
    99U,
    280,
    140,
    1.0,
    @nb.Color::rgb(15, 23, 42),
  )
  let valid_sp = @engine.TextLayoutPort::shape_paragraph(
    sh, "有效前缀字形", 16.0, 200.0,
  )
  bad_enc.push_shape(
    valid_sp.shape_id,
    0U,
    1U,
    10.0,
    10.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  bad_enc.push_shape(
    999999U, // invalid/stale shape_id
    0U,
    1U,
    10.0,
    40.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  let bad_pkt = bad_enc.finish()
  for _k = 0; _k < 6; _k = _k + 1 {
    assert_eq(t_1x.submit_packet(bad_pkt), NeedReshape)
  }
  assert_eq(shared.atlas_evictions(), ev_before_reject)
  @engine.TextLayoutPort::release_shape(sh, valid_sp.shape_id)

  t_1x.destroy()
  t_2x.destroy()
  t_snap.destroy()
  shared.destroy()
  base_t_1x.destroy()
  base_app_1x.destroy()
  base_t_2x.destroy()
  base_app_2x.destroy()
  base_t_snap.destroy()
  base_app_snap.destroy()
}

///|
test "M1.1 Exit Gates 3 & 4: 5,001-node full pipeline regression and Light/Dark CJK linear stem-darkening quality" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)

  // 1. M1.1 Exit Gate 3: 5,001-node (1 root + 1,000 rows x 5 nodes) reconcile -> layout -> encode
  let build_bench_arena = fn(sel : Int32) -> @engine.FrameArena {
    let arena = @engine.FrameArena::new()
    let root = arena.push_box(
      -1,
      900001UL,
      {
        ..@engine.LayoutStyle::default()
        .with_w(@engine.Dim::Pct(100.0))
        .with_h(@engine.Dim::Pct(100.0)),
        overflow: @engine.Overflow::Clip,
      },
      None,
      -1,
      -1,
    )
    for i = 0; i < 1000; i = i + 1 {
      let is_sel = i == sel
      let base = ((i + 1) * 10).to_uint64()
      let row = arena.push_box(
        root,
        base,
        {
          ..@engine.LayoutStyle::default()
          .with_w(@engine.Dim::Pct(100.0))
          .with_h(@engine.Dim::Pt(32.0)),
          direction: @engine.FlexDirection::Row,
          flex_shrink: 0.0,
          pad_t: 4.0,
          pad_r: 4.0,
          pad_b: 4.0,
          pad_l: 4.0,
          gap: 8.0,
        },
        Some({
          ..@engine.PaintStyle::default(),
          bg: if is_sel {
            @nb.Color::rgb(37, 99, 235)
          } else {
            @nb.Color::rgb(30, 41, 59)
          },
        }),
        -1,
        -1,
      )
      let _ = arena.push_box(
        row,
        base + 1UL,
        @engine.LayoutStyle::default()
        .with_w(@engine.Dim::Pt(16.0))
        .with_h(@engine.Dim::Pt(16.0)),
        Some({
          ..@engine.PaintStyle::default(),
          bg: @nb.Color::rgb(59, 130, 246),
        }),
        -1,
        -1,
      )
      let _ = arena.push_text(
        row,
        base + 2UL,
        @engine.LayoutStyle::default(),
        None,
        "Row #\{i}",
        { ..@engine.TextStyle::default(), font_size_pt: 13.0, },
        -1,
        -1,
      )
      let _ = arena.push_box(
        row,
        base + 3UL,
        { ..@engine.LayoutStyle::default(), flex_grow: 1.0, },
        None,
        -1,
        -1,
      )
      let _ = arena.push_text(
        row,
        base + 4UL,
        @engine.LayoutStyle::default(),
        None,
        "OK",
        { ..@engine.TextStyle::default(), font_size_pt: 12.0, },
        -1,
        -1,
      )
    }
    arena.set_root(root)
    arena
  }
  let scene = @engine.Scene::new()
  scene.reconcile(build_bench_arena(0))
  scene.layout(800.0, 600.0, shaper)
  let _ = scene.encode(800.0, 600.0, 2.0, @nb.Color::rgb(0, 0, 0))
  let count_retained_nodes = fn(scene : @engine.Scene) -> Int32 {
    let stack : Array[@engine.StableId] = [scene.root_id()]
    let mut n = 0
    while stack.length() > 0 {
      let cur = stack.pop().unwrap()
      if scene.is_valid(cur) {
        n = n + 1
        let kids = scene.children_ids(cur)
        for i = 0; i < kids.length(); i = i + 1 {
          stack.push(kids[i])
        }
      }
    }
    n
  }
  // Warm state update (5,001 retained nodes) must complete rapidly with frustum-culled packet
  assert_eq(count_retained_nodes(scene), 5001)
  let t0 = @macos_host.host_now_ns()
  scene.reconcile(build_bench_arena(1))
  scene.layout(800.0, 600.0, shaper)
  let pkt = scene.encode(800.0, 600.0, 2.0, @nb.Color::rgb(0, 0, 0))
  let pkt_bytes = pkt.length()
  assert_eq(count_retained_nodes(scene), 5001)
  let elapsed_ms = (@macos_host.host_now_ns() - t0) / 1_000_000UL
  // Frustum culling keeps encoded packet well under 64 KB even with 5,001 retained nodes
  assert_true(pkt_bytes > 64 && pkt_bytes < 65536)
  // Debug/CI single-sample regression upper bound (< 2000 ms)
  assert_true(elapsed_ms < 2000UL)

  // 2. M1.1 Exit Gate 4: Light (#F1F5F9 + dark ink) and Dark (#0F172A + light ink) CJK rendering
  let measure_ink = fn(bg : @nb.Color, fg : @nb.Color) -> Int32 raise {
    let tgt = @macos_host.OffscreenTarget::new(app, 320, 80)
    let scene = @engine.Scene::new()
    let arena = @engine.FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      {
        ..@engine.LayoutStyle::default()
        .with_w(@engine.Dim::Pt(160.0))
        .with_h(@engine.Dim::Pt(40.0)),
        pad_t: 8.0,
        pad_r: 8.0,
        pad_b: 8.0,
        pad_l: 8.0,
      },
      Some({ ..@engine.PaintStyle::default(), bg, }),
      -1,
      -1,
    )
    let _ = arena.push_text(
      root,
      2UL,
      @engine.LayoutStyle::default(),
      None,
      "原生自绘渲染",
      { ..@engine.TextStyle::default(), font_size_pt: 16.0, color: fg, },
      -1,
      -1,
    )
    arena.set_root(root)
    scene.reconcile(arena)
    scene.layout(160.0, 40.0, shaper)
    let pkt = scene.encode(160.0, 40.0, 2.0, bg)
    assert_eq(tgt.submit_packet(pkt), Accepted)
    let pixels = tgt.read_all_rgba()
    assert_eq(pixels.length(), 320 * 80 * 4)
    let mut ink_px = 0
    for i = 0; i < pixels.length(); i = i + 4 {
      let dr = (pixels[i].to_int() - bg.r()).abs()
      let dg = (pixels[i + 1].to_int() - bg.g()).abs()
      let db = (pixels[i + 2].to_int() - bg.b()).abs()
      if dr + dg + db > 60 {
        ink_px = ink_px + 1
      }
    }
    tgt.destroy()
    ink_px
  }
  let light_ink = measure_ink(
    @nb.Color::rgb(241, 245, 249),
    @nb.Color::rgb(15, 23, 42),
  )
  let dark_ink = measure_ink(
    @nb.Color::rgb(15, 23, 42),
    @nb.Color::rgb(241, 245, 249),
  )
  // Both Light (stem-darkened gamma 0.46) and Dark (gamma 1.0) CJK glyphs must render substantial,
  // visually balanced ink coverage (within 35% of each other, no washed-out light text).
  assert_true(light_ink > 800 && dark_ink > 800)
  let ratio = Float::from_int(light_ink) / Float::from_int(dark_ink)
  assert_true(ratio > (0.65 : Float) && ratio < (1.45 : Float))

  app.destroy()
}

///|
test "Phase 2 P2.1 exit gates: NSTextInputClient mirror & KeyInterp wire round-trip, CoreText caret_x/utf16_for_x, cursor/titlebar/clipboard" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)

  // 1. Real NbMetalView <NSTextInputClient> simulation + edit_seq fencing + KeyInterp decode
  let win = @macos_host.NativeWindow::new(app, b"P2.1 Gate", 480, 320)
  // Drain any initial bootstrap signals before simulating IME session
  let _ = app.poll_events(wait_ms=0)
  assert_eq(win.test_simulate_ime_session(), 4)
  // All 4 IME records are still undrained in eventBuffer -> drainedEditSeq MUST remain at 10!
  assert_eq(win.ime_edit_seq(), 10UL)

  let keys : Array[@engine.HostEvent] = []
  let mut drain_iters = 0
  while drain_iters < 8 {
    let batch = app.poll_events(wait_ms=0)
    if batch.length() == 0 {
      break
    }
    for ev in batch {
      if ev is Key(_, _, _, _, _, _, _, _, _, _, _) {
        keys.push(ev)
      }
    }
    drain_iters = drain_iters + 1
  }
  // Once all 4 IME records are drained, drainedEditSeq MUST advance to 14!
  assert_eq(win.ime_edit_seq(), 14UL)
  assert_eq(keys.length(), 4)

  // Event 0: keyDown capture (session=7, seq=11) with 2 attributed MarkedClauses + all 23 selectors (noop: dropped)
  match keys[0] {
    Key(_, _, 45U, 0U, Down, false, false, 7U, 11UL, "n", interps) => {
      assert_eq(interps.length(), 24)
      assert_true(
        interps[0]
        is SetMarkedText(
          -1,
          0,
          2,
          3,
          "nihao",
          [
            { start: 0U, len: 2U, style: 0U, },
            { start: 2U, len: 3U, style: 1U, },
          ],
        ),
      )
      for s = 1; s <= 23; s = s + 1 {
        assert_eq(interps[s], Selector(s.reinterpret_as_uint()))
      }
    }
    _ => fail("unexpected keys[0]")
  }
  // Event 1: external candidate-window mouse commit (session=7, seq=12, keycode=0xFFFFFFFF, synthetic_ime_only=true)
  assert_true(
    keys[1]
    is Key(
      _,
      _,
      0xFFFFFFFFU,
      0U,
      Down,
      true,
      true,
      7U,
      12UL,
      "",
      [InsertText(-1, 0, "你好")],
    ),
  )
  // Event 2: oversized 28,002 UTF-16 setMarkedText (28000 'a' + '🚀') + 300 distinct alternating clauses
  //          delivered 100% LOSSLESSLY via SpillRef (zero truncation, zero clause merging!)
  match keys[2] {
    Key(
      _,
      _,
      0xFFFFFFFFU,
      0U,
      Down,
      false,
      true,
      7U,
      13UL,
      "",
      [SetMarkedText(-1, 0, 28002, 0, s, clauses)],
    ) => {
      assert_eq(s.length(), 28002)
      assert_true(s.has_suffix("🚀"))
      assert_eq(clauses.length(), 300)
      assert_eq(clauses[0].start, 0U)
      assert_eq(clauses[0].len, 1U)
      assert_eq(clauses[0].style, 0U)
      assert_eq(clauses[298].start, 298U)
      assert_eq(clauses[298].style, 0U)
      assert_eq(clauses[299].start, 299U)
      assert_eq(clauses[299].len, 28002U - 299U)
      assert_eq(clauses[299].style, 1U)
    }
    _ => fail("unexpected keys[2]")
  }
  // Event 3: external UnmarkText (session=7, seq=14)
  assert_true(
    keys[3]
    is Key(_, _, 0xFFFFFFFFU, 0U, Down, true, true, 7U, 14UL, "", [UnmarkText]),
  )

  // Session-advance queue purge check (prevents stale session-7 edits/spills leaking into session 8):
  let win_purge = @macos_host.NativeWindow::new(app, b"P2.1 Purge", 320, 200)
  let _ = app.poll_events(wait_ms=0)
  assert_eq(win_purge.test_simulate_ime_session(), 4)
  // Without polling session-7 events, advance directly to session 8 -> stale IME events & spills purged!
  win_purge.sync_ime_model(false, 8U, 0UL, "", 0, 0, -1, 0)
  assert_eq(win_purge.ime_edit_seq(), 0UL)
  let post_purge = app.poll_events(wait_ms=0)
  for ev in post_purge {
    match ev {
      Key(wid, _, _, _, _, _, _, _, _, _, _) =>
        assert_true(wid != win_purge.window_id())
      _ => ()
    }
  }
  // Stale session 7 sync MUST NOT resurrect session 7 or alter seq!
  win_purge.sync_ime_model(true, 7U, 999UL, "Hi", 2, 0, -1, 0)
  assert_eq(win_purge.ime_edit_seq(), 0UL)
  win_purge.destroy()

  // Geometry channel (with atomic caret_utf16) & explicit discard_ime are headless-safe
  win.sync_ime_geometry(
    7U,
    2,
    @nb.Rect::new(40.0, 60.0, 1.5, 18.0),
    invalidate_coords=true,
  )
  win.discard_ime(7U)

  // 2. Unified titlebar insets, versioned drag_rects, and cursor control
  win.set_unified_titlebar(true)
  let (tb_h, safe_left) = win.titlebar_insets()
  assert_true(tb_h > 0.0 && safe_left > 50.0)
  let mgen = win.metrics_gen()
  assert_true(mgen >= 1U)
  win.set_drag_rects(mgen, [@nb.Rect::new(safe_left, 0.0, 200.0, tb_h)])
  win.set_drag_rects(mgen + 99U, []) // stale/mismatched gen ignored safely
  let kinds : Array[@host.CursorKind] = [
    IBeam,
    PointingHand,
    Crosshair,
    OpenHand,
    ClosedHand,
    ResizeLeftRight,
    ResizeUpDown,
    ResizeTopLeftBottomRight,
    ResizeTopRightBottomLeft,
    ResizeColumn,
    ResizeRow,
    NotAllowed,
    DragCopy,
    DragLink,
    ContextMenu,
    Arrow,
  ]
  for kind in kinds {
    win.set_cursor(kind)
  }

  // 3. CoreText caret_x_for_utf16 & utf16_for_x (multi-line, empty line, surrogate pair, stale shape)
  let para = @engine.TextLayoutPort::shape_paragraph(
    shaper, "Hello 🚀\n\nWorld", 16.0, -1.0,
  )
  assert_eq(para.lines.length(), 3)
  let ln0 = para.lines[0]
  let ln1 = para.lines[1]
  let ln2 = para.lines[2]
  assert_eq(ln0.utf16_start, 0)
  assert_eq(ln0.utf16_len, 8) // "Hello " (6) + "🚀" (2)
  assert_eq(ln1.utf16_len, 0) // blank middle line

  let x0 = shaper.caret_x_for_utf16(para.shape_id, 0, 0)
  let x6 = shaper.caret_x_for_utf16(para.shape_id, 0, 6)
  let x8 = shaper.caret_x_for_utf16(para.shape_id, 0, 8)
  assert_eq(x0, Some((0.0 : Float)))
  assert_true(x6 is Some(_))
  assert_true(x8 is Some(_))
  assert_true(x8.unwrap() > x6.unwrap() && x6.unwrap() > 10.0)
  // Round-trip utf16_for_x at start, before emoji, past end, +Inf, and -Inf
  assert_eq(shaper.utf16_for_x(para.shape_id, 0, 0.0), Some(0))
  assert_eq(shaper.utf16_for_x(para.shape_id, 0, x6.unwrap()), Some(6))
  assert_eq(shaper.utf16_for_x(para.shape_id, 0, 1000.0), Some(8))
  let pos_inf : Float = (1.0 : Float) / (0.0 : Float)
  let neg_inf : Float = (-1.0 : Float) / (0.0 : Float)
  assert_eq(shaper.utf16_for_x(para.shape_id, 0, pos_inf), Some(8))
  assert_eq(shaper.utf16_for_x(para.shape_id, 0, neg_inf), Some(0))
  // Soft-wrapped paragraph: line 1 has non-zero paragraph-absolute utf16_start and monotonic caret_x
  let wrapped = @engine.TextLayoutPort::shape_paragraph(
    shaper, "Hello world soft wrap check", 16.0, 60.0,
  )
  assert_true(wrapped.lines.length() >= 2)
  let wln1 = wrapped.lines[1]
  assert_true(wln1.utf16_start > 0 && wln1.utf16_len > 0)
  let wx0 = shaper.caret_x_for_utf16(wrapped.shape_id, 1, wln1.utf16_start)
  let wx_end = shaper.caret_x_for_utf16(
    wrapped.shape_id,
    1,
    wln1.utf16_start + wln1.utf16_len,
  )
  assert_eq(wx0, Some((0.0 : Float)))
  assert_true(wx_end is Some(_) && wx_end.unwrap() > 10.0)
  assert_eq(
    shaper.utf16_for_x(wrapped.shape_id, 1, pos_inf),
    Some(wln1.utf16_start + wln1.utf16_len),
  )
  // Blank line (ct_line == NULL) returns Some(0.0) and Some(ln1.utf16_start)
  assert_eq(
    shaper.caret_x_for_utf16(para.shape_id, 1, ln1.utf16_start),
    Some((0.0 : Float)),
  )
  assert_eq(shaper.utf16_for_x(para.shape_id, 1, 50.0), Some(ln1.utf16_start))
  // Line 2 uses paragraph-absolute UTF-16 offsets
  assert_eq(
    shaper.caret_x_for_utf16(para.shape_id, 2, ln2.utf16_start),
    Some((0.0 : Float)),
  )
  let x_world_end = shaper.caret_x_for_utf16(
    para.shape_id,
    2,
    ln2.utf16_start + ln2.utf16_len,
  )
  assert_true(x_world_end is Some(_) && x_world_end.unwrap() > 15.0)
  // OOB / invalid / stale epoch MUST return None (never 0.0!)
  assert_eq(shaper.caret_x_for_utf16(para.shape_id, 0, 99), None)
  assert_eq(shaper.caret_x_for_utf16(para.shape_id, 5, 0), None)
  assert_eq(shaper.caret_x_for_utf16(999999U, 0, 0), None)
  assert_eq(shaper.utf16_for_x(999999U, 0, 0.0), None)
  let _ = app.bump_font_epoch()
  assert_eq(shaper.caret_x_for_utf16(para.shape_id, 0, 0), None)
  assert_eq(shaper.utf16_for_x(para.shape_id, 0, 0.0), None)

  // 4. Clipboard UTF-16 round-trip on private named pasteboard (never clobbers user's system clipboard!)
  let sample_clip = "NativeBit 🚀 中文剪贴板"
  assert_true(@macos_host.test_clipboard_set_text(sample_clip))
  assert_eq(@macos_host.test_clipboard_get_text(), sample_clip)
  // Text and HTML are one write, and a write of text alone leaves no HTML of the one before.
  assert_true(
    @macos_host.test_clipboard_set_rich(sample_clip, "<b>中文 🚀</b>"),
  )
  assert_eq(@macos_host.test_clipboard_get_text(), sample_clip)
  assert_eq(
    @macos_host.test_clipboard_get_rich(),
    (sample_clip, "<meta charset=\"utf-8\"><b>中文 🚀</b>"),
  )
  assert_true(@macos_host.test_clipboard_set_text(""))
  assert_eq(@macos_host.test_clipboard_get_text(), "")
  assert_eq(@macos_host.test_clipboard_get_rich(), ("", ""))

  win.destroy()
  app.destroy()
}

///|
// Decoded quads are already in device pixels, including at 2x scale.
fn overlay_pixel_count(
  pixels : FixedArray[Byte],
  quad : @engine.NbQuad,
  color : @nb.Color,
  exclude? : @engine.NbQuad,
) -> Int32 raise {
  let right = (quad.x + quad.w).to_int()
  let bottom = (quad.y + quad.h).to_int()
  assert_true(quad.x >= 0.0 && quad.y >= 0.0 && right <= 640 && bottom <= 160)
  let mut count = 0
  for y in quad.y.to_int()..<bottom {
    for x in quad.x.to_int()..<right {
      if exclude is Some(other) &&
        x >= other.x.to_int() &&
        x < (other.x + other.w).to_int() &&
        y >= other.y.to_int() &&
        y < (other.y + other.h).to_int() {
        continue
      }
      let offset = (y * 640 + x) * 4
      if (pixels[offset].to_int() - color.r()).abs() <= 3 &&
        (pixels[offset + 1].to_int() - color.g()).abs() <= 3 &&
        (pixels[offset + 2].to_int() - color.b()).abs() <= 3 {
        count = count + 1
      }
    }
  }
  count
}

///|
test "Phase 2 P2.2 Metal offscreen gate: TextOverlay selection, marked underlines, and caret pixel readback" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 640, 160)

  // Distinct high-contrast colors so pixel readback proves all 3 overlay layers painted cleanly
  let sel_c = @nb.Color::rgb(220, 40, 40) // Red selection highlight (Layer 2, below glyphs)
  let und_c = @nb.Color::rgb(40, 220, 60) // Green marked underline (Layer 4, above glyphs)
  let caret_c = @nb.Color::rgb(56, 189, 248) // Cyan caret bar (Layer 4, above glyphs)
  let ov_style : @engine.TextOverlayStyle = {
    selection_bg: sel_c,
    caret_color: caret_c,
    underline_unselected: und_c,
    underline_selected: und_c,
    caret_w_pt: 2.0,
  }
  let host = @host.RecordingHostOutbound::new()
  let rt = MetalFixture::new(320.0, 80.0, 2.0, target~, outbound=host)
  let layout = @engine.LayoutStyle::default()
  assert_true(
    rt.root.write_layout(
      padded(layout.with_w(Pt(320.0)).with_h(Pt(80.0)), 12.0),
    ),
  )
  rt.root.bind_paint(() => Some(solid(@nb.Color::rgb(10, 12, 18))))
  let buffer = @signal.TextBuffer::new(rt.root.scope(), initial="Hello ")
  assert_true(
    buffer.set_marked("中文世界", sel_start=0, sel_len=2, clauses=[
      { start: 0U, len: 2U, style: @engine.clause_style_unselected, },
      { start: 2U, len: 2U, style: @engine.clause_style_selected, },
    ]),
  )
  let field = rt.driver
    .mount_text_field(
      rt.root.scope(),
      rt.root,
      2UL,
      buffer,
      style={
        ..@engine.TextStyle::default(),
        font_size_pt: 20.0,
        color: @nb.Color::rgb(245, 248, 255),
      },
      layout=padded(layout.with_w(Pt(296.0)).with_h(Pt(48.0)), 8.0),
      paint=solid(@nb.Color::rgb(18, 22, 32)),
    )
    .unwrap()
  rt.frame([], 1000UL, shaper)
  assert_eq(rt.driver.ime_session(), 1U)
  rt.frame(
    [Key(1U, 2000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    2100UL,
    shaper,
  )
  assert_eq(rt.driver.ime_session(), 2U)
  assert_true(host.geometry_sync_count >= 1)
  let edit_state = buffer.state()
  assert_eq(edit_state.text, "Hello 中文世界")
  assert_eq(buffer.display(), edit_state.text)
  assert_eq((edit_state.anchor, edit_state.focus), (6, 8))
  assert_eq((edit_state.marked_start, edit_state.marked_len), (6, 4))
  let pixels = target.read_all_rgba()
  assert_eq(pixels.length(), 640 * 160 * 4)
  let defaults = @engine.TextOverlayStyle::default()
  let quads = @engine.decode_packet(rt.driver.staged_packet().unwrap()).quads
  guard quads.filter(q => q.fill == defaults.selection_bg) is [selection] else {
    fail("expected a selection quad")
  }
  guard quads.filter(q => q.fill == defaults.underline_unselected && q.w > q.h)
    is [unselected] else {
    fail("expected an unselected clause underline")
  }
  guard quads.filter(q => q.fill == defaults.underline_selected && q.w > q.h)
    is [selected] else {
    fail("expected a selected clause underline")
  }
  guard quads.filter(q => q.fill == defaults.caret_color && q.h > q.w)
    is [caret] else {
    fail("expected a caret quad")
  }

  // Linear-light blends in sRGB: selection over the field, then the
  // translucent first underline over the selection.
  assert_true(
    overlay_pixel_count(pixels, selection, @nb.Color::rgb(37, 80, 153)) > 200,
  )
  assert_true(
    overlay_pixel_count(pixels, unselected, @nb.Color::rgb(139, 155, 180)) > 80,
  )
  // The second underline and caret share cyan. Ignore their intersection in both counts.
  assert_true(
    overlay_pixel_count(
      pixels,
      selected,
      defaults.underline_selected,
      exclude=caret,
    ) >
    80,
  )
  assert_true(
    overlay_pixel_count(pixels, caret, defaults.caret_color, exclude=selected) >
    60,
  )

  // Signal uses the default overlay palette. Re-encode the same focused field
  // with distinct colors so Metal readback can isolate every layer.
  let scene = rt.driver.scene()
  assert_eq(scene.focused_id(), field.id())
  scene.clear_all_text_overlays()
  assert_true(
    scene.apply_text_edit_overlay(
      field.id(),
      edit_state,
      ov_style,
      true,
      false,
      320.0,
      80.0,
      shaper,
    )
    is Some(_),
  )
  assert_eq(
    target.submit_packet(
      scene.encode(320.0, 80.0, 2.0, @nb.Color::rgb(10, 12, 18)),
    ),
    Accepted,
  )
  let rgba = target.read_all_rgba()
  let mut red_sel_px = 0
  let mut green_und_px = 0
  let mut cyan_caret_px = 0
  let mut white_glyph_px = 0
  for i = 0; i < rgba.length(); i = i + 4 {
    let r = rgba[i].to_int()
    let g = rgba[i + 1].to_int()
    let b = rgba[i + 2].to_int()
    if r > 180 && g < 80 && b < 80 {
      red_sel_px = red_sel_px + 1
    } else if g > 180 && r < 80 && b < 100 {
      green_und_px = green_und_px + 1
    } else if b > 200 && g > 150 && r < 100 {
      cyan_caret_px = cyan_caret_px + 1
    } else if r > 200 && g > 200 && b > 200 {
      white_glyph_px = white_glyph_px + 1
    }
  }
  // Every layer (selection bg, text glyphs, marked underlines, caret bar) MUST render visibly!
  assert_true(red_sel_px > 200)
  assert_true(white_glyph_px > 200)
  assert_true(green_und_px > 80)
  assert_true(cyan_caret_px > 60)
  rt.close(shaper)

  target.destroy()
  app.destroy()
}

///|
struct MacosWindowHostAdapter {
  win : @macos_host.NativeWindow
  mut model_syncs : Int32
  mut geom_syncs : Int32
  mut discards : Int32
}

///|
impl @host.HostOutboundPort for MacosWindowHostAdapter with fn sync_ime_model(
  self,
  active,
  session_id,
  confirmed_seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.model_syncs = self.model_syncs + 1
  self.win.sync_ime_model(
    active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
impl @host.HostOutboundPort for MacosWindowHostAdapter with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.geom_syncs = self.geom_syncs + 1
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @host.HostOutboundPort for MacosWindowHostAdapter with fn discard_ime(
  self,
  session_id,
) {
  self.discards = self.discards + 1
  self.win.discard_ime(session_id)
}

///|
impl @host.HostOutboundPort for MacosWindowHostAdapter with fn set_cursor(
  self,
  cursor,
) {
  self.win.set_cursor(cursor)
}

///|
impl @host.HostOutboundPort for MacosWindowHostAdapter with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
struct MacosTestClipboardAdapter {}

///|
impl @host.ClipboardPort for MacosTestClipboardAdapter with fn get_text(_self) {
  @macos_host.test_clipboard_get_text()
}

///|
impl @host.ClipboardPort for MacosTestClipboardAdapter with fn set_text(
  _self,
  text,
) {
  @macos_host.test_clipboard_set_text(text)
}

///|
fn mount_ime_panel(
  rt : MetalFixture,
  initial : String,
) -> @signal.TextBuffer raise {
  let layout = @engine.LayoutStyle::default()
  assert_true(
    rt.root.write_layout(
      padded(layout.with_w(Pt(360.0)).with_h(Pt(120.0)), 10.0),
    ),
  )
  let buffer = @signal.TextBuffer::new(rt.root.scope(), initial~)
  assert_true(
    rt.driver.mount_text_field(
      rt.root.scope(),
      rt.root,
      2UL,
      buffer,
      style={ ..@engine.TextStyle::default(), font_size_pt: 16.0, },
      layout=padded(layout.with_w(Pt(300.0)).with_h(Pt(40.0)), 6.0),
    )
    is Some(_),
  )
  buffer
}

///|
test "Phase 2 P2.2 end-to-end SignalHost -> real NativeWindow IME & private clipboard adapter" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let win = @macos_host.NativeWindow::new(app, b"P2.2 Real Adapter", 360, 120)
  let target = @macos_host.OffscreenTarget::new(app, 720, 240)
  let host_adapter : MacosWindowHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip_adapter = MacosTestClipboardAdapter::{ }
  assert_true(@macos_host.test_clipboard_set_text("MacClip🚀"))
  let rt = MetalFixture::new(
    360.0,
    120.0,
    2.0,
    target~,
    outbound=host_adapter,
    clipboard=clip_adapter,
  )
  let buffer = mount_ime_panel(rt, "Hi ")
  rt.frame([], 1000UL, shaper)
  assert_eq(rt.driver.ime_session(), 1U)
  rt.frame(
    [Key(1U, 2000UL, 48U, 0U, Down, false, false, 0U, 0UL, "\t", [])],
    2100UL,
    shaper,
  )
  assert_eq(rt.driver.ime_session(), 2U)
  assert_true(host_adapter.model_syncs >= 2)
  assert_true(host_adapter.geom_syncs >= 1)
  assert_true(win.test_ime_matches(2U, "Hi ", 3))
  // Cmd+V pastes via the private NSPasteboard and syncs to NativeWindow.
  let before = host_adapter.model_syncs
  rt.frame(
    [
      Key(
        1U,
        3000UL,
        9U,
        @engine.mod_meta,
        Down,
        false,
        false,
        rt.driver.ime_session(),
        0UL,
        "v",
        [],
      ),
    ],
    3100UL,
    shaper,
  )
  assert_eq(buffer.text(), "Hi MacClip🚀")
  assert_true(host_adapter.model_syncs > before)
  assert_true(win.test_ime_matches(2U, "Hi MacClip🚀", 12))
  assert_false(win.test_ime_matches(2U, "Hi ", 3))
  assert_true(@macos_host.test_clipboard_set_text(""))
  // Drain the 3 in-flight GPU slots before submitting a 4th offscreen frame.
  let _ = target.read_pixel(0, 0)
  rt.close(shaper)

  let panel_target = @macos_host.OffscreenTarget::new(app, 1720, 1440)
  let panel = MetalFixture::new(
    860.0,
    720.0,
    2.0,
    target=panel_target,
    outbound=host_adapter,
    clipboard=clip_adapter,
  )
  ignore(mount_ime_panel(panel, "NativeBit IME Panel"))
  panel.frame([], 4000UL, shaper)
  panel.close(shaper)
  panel_target.destroy()
  target.destroy()
  win.destroy()
  app.destroy()
}

///|
test "zoomed text is the text of a larger scale factor, without another shape" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let bg = @nb.Color::rgb(12, 16, 24)
  let fg = @nb.Color::rgb(250, 240, 230)
  let shape = @engine.TextLayoutPort::shape_paragraph(
    shaper, "Zoom \u{1F600} gjy", 18.0, 60.0,
  )
  assert_true(shape.lines.length() > 1)
  let draw = (
    target : @macos_host.OffscreenTarget,
    id : UInt32,
    scale : Float,
    zoom : Double,
  ) => {
    let enc = @engine.PacketEncoder::new(id, 320, 200, scale, bg)
    enc.push_shape(
      shape.shape_id,
      0U,
      shape.lines.length().reinterpret_as_uint(),
      7.0,
      9.0,
      fg,
      0.75,
      zoom~,
    )
    assert_eq(target.submit_packet(enc.finish()), Accepted)
    target.read_all_rgba()
  }
  let target = @macos_host.OffscreenTarget::new(app, 320, 200)
  let fresh = @macos_host.OffscreenTarget::new(app, 320, 200)
  let small = draw(target, 1U, 1.0, 1.0)
  let zoomed = draw(target, 2U, 1.0, 2.0)
  assert_true(small != zoomed)
  assert_true(zoomed == draw(fresh, 1U, 2.0, 1.0))
  assert_true(draw(target, 3U, 2.0, 1.25) == draw(fresh, 2U, 1.0, 2.5))
  assert_true(draw(target, 4U, 1.0, 1.0) == small)

  // The largest and the smallest zoom are drawn, not refused.
  let _ = draw(target, 5U, 17.0, 1.0e9)
  let empty = @engine.PacketEncoder::new(6U, 320, 200, 1.0, bg)
  assert_eq(fresh.submit_packet(empty.finish()), Accepted)
  assert_true(draw(target, 6U, 1.0, 0.0) == fresh.read_all_rgba())

  let enc = @engine.PacketEncoder::new(7U, 320, 200, 1.0, bg)
  enc.push_shape(shape.shape_id, 0U, 1U, 7.0, 9.0, fg, 1.0)
  let bytes = enc.finish()
  for bits in [b'\x03', b'\x7C', b'\x80', b'\xFF'] {
    bytes[64 + 31] = bits
    assert_eq(target.submit_packet(bytes), Retry)
  }
  @engine.TextLayoutPort::release_shape(shaper, shape.shape_id)
  fresh.destroy()
  target.destroy()
  app.destroy()
}
