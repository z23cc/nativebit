///|
test "M1.1 ARC gate: libnb_host_macos.a is compiled with -fobjc-arc (nb_host_arc == 1)" {
  assert_true(@macos_host.host_arc_enabled())
}

///|
test "M1.1 host integration: AppContext lifecycle, Metal device, and element/engine lowering" {
  let app = @macos_host.AppContext::new()
  assert_true(app.is_alive())
  assert_true(app.metal_available())

  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let actions = @element.lower(
    demo_view(DemoState::initial(item_count=5)),
    arena,
  )
  scene.reconcile(arena)
  assert_true(arena.node_count() > 25)
  assert_eq(actions.length(), 6) // 1 theme toggle + 5 clickable cards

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
test "M1.1 CoreText TextLayoutPort + Dual Atlas (R8 mono & BGRA8 Color Emoji) + NeedReshape" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 800, 240)
  let bg = @nb.Color::rgb(20, 24, 34)

  let text_app : @element.App[Unit, Unit] = {
    update: fn(s, _m) { s },
    view: fn(_s) {
      @element.div()
      .w_pt(400.0)
      .h_pt(120.0)
      .padding(20.0)
      .bg(bg)
      .child(
        @element.text(
          "NativeBit 你好 🚀",
          size_pt=28.0,
          color=@nb.Color::rgb(245, 245, 245),
        ),
      )
    },
    on_host: fn(_sig) { None },
  }
  let rt = @element.Runtime::new(
    text_app,
    (),
    400.0,
    120.0,
    2.0,
    clear_color=bg,
  )
  let r1 = rt.frame([], 1000UL, shaper, fn(pkt) { target.submit_packet(pkt) })
  assert_eq(r1, Some(Accepted))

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

  // Host font_epoch bump + paint-only WindowExposed recovers cleanly without losing text
  let _ = app.bump_font_epoch()
  let r2 = rt.frame([Signal(1U, 2000UL, WindowExposed)], 2000UL, shaper, fn(
    pkt,
  ) {
    target.submit_packet(pkt)
  })
  assert_eq(r2, Some(Accepted))
  assert_eq(rt.scene().font_epoch(), 2U)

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
    shaper, "Hello World", 20.0, 0.0,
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

  // 5. CoreText trailing newline parity & trailing whitespace exclusion
  let s_nl = @engine.TextLayoutPort::shape_paragraph(shaper, "\n", 14.0, 0.0)
  assert_eq(s_nl.lines.length(), 1)
  let s_anl = @engine.TextLayoutPort::shape_paragraph(shaper, "A\n", 14.0, 0.0)
  assert_eq(s_anl.lines.length(), 1)
  let s_nlnl = @engine.TextLayoutPort::shape_paragraph(
    shaper, "\n\n", 14.0, 0.0,
  )
  assert_eq(s_nlnl.lines.length(), 2)
  let s_ab = @engine.TextLayoutPort::shape_paragraph(shaper, "A\nB", 14.0, 0.0)
  assert_eq(s_ab.lines.length(), 2)
  let s_wrap = @engine.TextLayoutPort::shape_paragraph(
    shaper, "aaaa bbbb", 14.0, 33.0,
  )
  assert_true(s_wrap.width_pt <= 33.01)

  @engine.TextLayoutPort::release_shape(shaper, shaped.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_nl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_anl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_nlnl.shape_id)
  @engine.TextLayoutPort::release_shape(shaper, s_ab.shape_id)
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
    shaper_warm, "X", 512.0, 0.0,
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
    shaper_cold, "X", 512.0, 0.0,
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
    shaper_cold, "ABCDEFGHIJKLMN", 1000.0, 0.0,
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
    { font_size_pt: 32.0, color: fg, },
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

  // 4. CoreText '\r' / U+2028 break identically for max_w=0 and max_w=200
  let s_cr0 = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ab\rcd", 14.0, 0.0,
  )
  let s_cr200 = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ab\rcd", 14.0, 200.0,
  )
  assert_eq(s_cr0.lines.length(), 2)
  assert_eq(s_cr200.lines.length(), 2)
  let s_ls0 = @engine.TextLayoutPort::shape_paragraph(
    shaper_cold, "ab\u{2028}cd", 14.0, 0.0,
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
  assert_true(evs[2] is Key(7U, _, 48U, 8U, Down, false, "🚀", _))
  assert_true(evs[3] is Signal(7U, _, ViewportChanged(1600, 1200, 2.0)))
  // Queue drained cleanly
  assert_eq(app.poll_events(wait_ms=0).length(), 0)

  // 3. Pure logic determinism: two fresh Runtimes fed identical HostEvent sequences produce
  // byte-identical dump_tree() output (M1.1 Exit Gate 5).
  let run_script = fn() -> String raise {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let rt = @element.Runtime::new(
      demo_app(),
      DemoState::initial(item_count=20),
      820.0,
      640.0,
      2.0,
    )
    let _ = rt.frame([], 1000UL, shaper, fn(_pkt) { Accepted })
    // Standalone Secondary right-click on theme button must NOT toggle theme
    let _ = rt.frame(
      [
        Pointer(1U, 1500UL, 10U, Down, Secondary, 0U, 710.0, 58.0),
        Pointer(1U, 1600UL, 10U, Up, Secondary, 0U, 710.0, 58.0),
      ],
      1700UL,
      shaper,
      fn(_pkt) { Accepted },
    )
    assert_true(rt.state().dark)
    assert_eq(rt.state().clicks, 0)
    // Scroll down card list + chorded Primary click on theme toggle + Primary click on non-zero card
    let _ = rt.frame(
      [
        Scroll(1U, 2000UL, Changed, None, true, 0U, 400.0, 300.0, 0.0, 140.0),
        Pointer(1U, 3000UL, 1U, Down, Primary, 0U, 710.0, 58.0),
        Pointer(1U, 3100UL, 2U, Down, Secondary, 0U, 710.0, 58.0),
        Pointer(1U, 3200UL, 2U, Up, Secondary, 0U, 710.0, 58.0),
        Pointer(1U, 3500UL, 1U, Up, Primary, 0U, 710.0, 58.0),
        Pointer(1U, 4000UL, 3U, Down, Primary, 0U, 300.0, 320.0),
        Pointer(1U, 4500UL, 3U, Up, Primary, 0U, 300.0, 320.0),
      ],
      5000UL,
      shaper,
      fn(_pkt) { Accepted },
    )
    assert_false(rt.state().dark)
    assert_eq(rt.state().clicks, 2)
    assert_true(rt.state().selected > 0)
    let root_children = rt.scene().children_ids(rt.scene().root_id())
    assert_eq(root_children.length(), 2)
    assert_eq(rt.scene().scroll_offset(root_children[1]), Some((0.0, 140.0)))
    rt.scene().dump_tree()
  }
  let dump_a = run_script()
  let dump_b = run_script()
  assert_eq(dump_a, dump_b)
  assert_true(dump_a.length() > 500)

  // 4. Upgraded scrollable card-list Demo renders cleanly to Metal OffscreenTarget in Dark & Light
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 1640, 1280)
  let rt = @element.Runtime::new(
    demo_app(),
    DemoState::initial(item_count=20),
    820.0,
    640.0,
    2.0,
    clear_color=@nb.Color::rgb(15, 23, 42),
  )
  assert_eq(
    rt.frame([], 1000UL, shaper, fn(pkt) { target.submit_packet(pkt) }),
    Some(Accepted),
  )
  // Toggle to Light theme and scroll down
  rt.dispatch_msg(ToggleTheme)
  assert_eq(
    rt.frame(
      [Scroll(1U, 2000UL, Changed, None, true, 0U, 400.0, 300.0, 0.0, 120.0)],
      2000UL,
      shaper,
      fn(pkt) { target.submit_packet(pkt) },
    ),
    Some(Accepted),
  )
  // Corner background pixel matches light theme (#F1F5F9)
  let bg_px = target.read_pixel(4, 4)
  assert_eq(bg_px, @nb.Color::rgb(241, 245, 249))

  target.destroy()
  app.destroy()
}
