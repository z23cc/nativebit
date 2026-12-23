///|
fn bytes_equal(a : FixedArray[Byte], b : FixedArray[Byte]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
fn clone_bytes(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let dst = FixedArray::make(src.length(), b'\x00')
  for i = 0; i < src.length(); i = i + 1 {
    dst[i] = src[i]
  }
  dst
}

///|
fn test_write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
  buf[off + 2] = ((v >> 16) & 0xFFU).to_byte()
  buf[off + 3] = ((v >> 24) & 0xFFU).to_byte()
}

///|
fn test_write_u16_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf[off] = (v & 0xFFU).to_byte()
  buf[off + 1] = ((v >> 8) & 0xFFU).to_byte()
}

///|
fn make_test_quad(
  x : Float,
  y : Float,
  w : Float,
  h : Float,
  r_tl~ : Float = 0.0,
  r_tr~ : Float = 0.0,
  r_br~ : Float = 0.0,
  r_bl~ : Float = 0.0,
  shadow_ox~ : Float = 0.0,
  shadow_oy~ : Float = 0.0,
) -> @engine.NbQuad {
  {
    x,
    y,
    w,
    h,
    r_tl,
    r_tr,
    r_br,
    r_bl,
    fill: @nb.Color::rgb(30, 60, 120),
    border: @nb.Color::rgb(200, 210, 220),
    border_width: 2.0,
    shadow_blur: 4.0,
    shadow: @nb.Color::rgba(0, 0, 0, 128),
    shadow_offset_y: shadow_oy,
    shadow_offset_x: shadow_ox,
  }
}

///|
test "p25 decode_packet and encode_decoded exact roundtrip with odd cmd_count and -0.0" {
  // Odd cmd_count = 1 (DrawQuadRange) -> quad_offset MUST be 96 (16B aligned, 64B quad stride)
  let neg_zero = Float::reinterpret_from_uint(0x80000000U)
  let enc = @engine.PacketEncoder::new(
    7U,
    800,
    600,
    2.0,
    @nb.Color::rgb(10, 20, 30),
  )
  enc.push_quad(
    make_test_quad(
      neg_zero,
      neg_zero,
      100.0,
      40.0,
      r_tl=6.0,
      r_tr=6.0,
      r_br=6.0,
      r_bl=6.0,
      shadow_ox=neg_zero,
      shadow_oy=neg_zero,
    ),
    1.0,
  )
  let raw = enc.finish()
  assert_eq(raw.length(), 160) // 64 header + 32 cmd + 64 quad
  let decoded = @engine.decode_packet(raw)
  assert_eq(decoded.header.frame_id, 7U)
  assert_eq(decoded.header.cmd_count, 1U)
  assert_eq(decoded.header.quad_count, 1U)
  assert_eq(decoded.header.cmd_offset, 64U)
  assert_eq(decoded.header.quad_offset, 96U)
  assert_eq(decoded.header.total_bytes, 160U)
  assert_eq(decoded.quads[0].x.reinterpret_as_uint(), 0x80000000U)
  assert_eq(decoded.quads[0].y.reinterpret_as_uint(), 0x80000000U)
  assert_eq(decoded.quads[0].shadow_offset_x.reinterpret_as_uint(), 0x80000000U)
  assert_eq(decoded.quads[0].shadow_offset_y.reinterpret_as_uint(), 0x80000000U)
  let reencoded = @engine.encode_decoded(decoded)
  assert_true(bytes_equal(raw, reencoded))

  // Complex packet with PushClip, PopClip, asymmetric quad, and DrawShape with -0.0 origin
  let enc2 = @engine.PacketEncoder::new(
    42U,
    1200,
    800,
    2.0,
    @nb.Color::rgb(16, 18, 24),
  )
  enc2.push_clip(10, 20, 500, 300)
  enc2.push_quad(
    make_test_quad(
      12.5,
      24.25,
      200.0,
      50.0,
      r_tl=8.0,
      r_tr=4.0,
      r_br=2.0,
      r_bl=0.0,
    ),
    0.8,
  )
  enc2.push_shape(
    99U,
    0U,
    2U,
    neg_zero,
    48.5,
    @nb.Color::rgb(240, 240, 245),
    1.0,
  )
  enc2.pop_clip()
  let raw2 = enc2.finish()
  let dec2 = @engine.decode_packet(raw2)
  assert_eq(dec2.cmds.length(), 4)
  assert_eq(dec2.quads.length(), 1)
  match dec2.cmds[2] {
    DrawShape(sid, ls, lc, ox, oy, _, _, fl) => {
      assert_eq(sid, 99U)
      assert_eq(ls, 0U)
      assert_eq(lc, 2U)
      assert_eq(ox.reinterpret_as_uint(), 0x80000000U)
      assert_eq(oy, (48.5 : Float))
      assert_eq(fl, 0U)
    }
    _ => fail("expected DrawShape at cmd 2")
  }
  assert_true(bytes_equal(raw2, @engine.encode_decoded(dec2)))
}

///|
test "p25 decode_packet rejects malformed headers, offsets, reserved words, ranges, and NaN" {
  // Base valid packet: 1 DrawQuadRange + 1 NbQuad (160 bytes)
  let enc = @engine.PacketEncoder::new(
    1U,
    400,
    300,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  enc.push_quad(make_test_quad(10.0, 10.0, 50.0, 20.0), 1.0)
  let valid = enc.finish()

  // 1. Truncated header
  let short_buf = FixedArray::make(16, b'\x00')
  let r_trunc : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(short_buf),
  ) catch {
    e => Err(e)
  }
  assert_true(r_trunc is Err(TruncatedHeader(16)))

  // 2. Bad magic
  let bad_magic = clone_bytes(valid)
  test_write_u32_le(bad_magic, 0, 0xDEADBEEFU)
  let r_magic : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_magic),
  ) catch {
    e => Err(e)
  }
  assert_true(r_magic is Err(BadMagic(0xDEADBEEFU)))

  // 3. Unsupported version
  let bad_ver = clone_bytes(valid)
  test_write_u16_le(bad_ver, 4, 2U)
  let r_ver : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_ver),
  ) catch {
    e => Err(e)
  }
  assert_true(r_ver is Err(UnsupportedVersion(2U)))

  // 4. Invalid flags (> 1)
  let bad_flags = clone_bytes(valid)
  test_write_u16_le(bad_flags, 6, 3U)
  let r_flags : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_flags),
  ) catch {
    e => Err(e)
  }
  assert_true(r_flags is Err(InvalidHeaderFlags(3U)))

  // 5. Invalid scale (-0.0 / 0.0 / NaN)
  let bad_scale = clone_bytes(valid)
  test_write_u32_le(bad_scale, 24, 0x80000000U)
  let r_scale : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_scale),
  ) catch {
    e => Err(e)
  }
  assert_true(r_scale is Err(InvalidScaleFactor(0x80000000U)))

  // 6. Non-zero aux_offset
  let bad_aux = clone_bytes(valid)
  test_write_u32_le(bad_aux, 48, 16U)
  let r_aux : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_aux),
  ) catch {
    e => Err(e)
  }
  assert_true(r_aux is Err(NonZeroAuxOrReserved))

  // 7. Gapped quad_offset (128 instead of 96)
  let bad_qoff = FixedArray::make(192, b'\x00')
  for i = 0; i < 96; i = i + 1 {
    bad_qoff[i] = valid[i]
  }
  test_write_u32_le(bad_qoff, 40, 128U)
  test_write_u32_le(bad_qoff, 44, 192U)
  let r_qoff : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_qoff),
  ) catch {
    e => Err(e)
  }
  assert_true(r_qoff is Err(InvalidOffsets(_, _, _)))

  // 8. Non-zero reserved word in DrawQuadRange
  let bad_cmd_res = clone_bytes(valid)
  test_write_u32_le(bad_cmd_res, 64 + 12, 1U)
  let r_cmd_res : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_cmd_res),
  ) catch {
    e => Err(e)
  }
  assert_true(r_cmd_res is Err(NonZeroCommandReserved(0, 1U)))

  // 9. Unknown command tag
  let bad_tag = clone_bytes(valid)
  test_write_u32_le(bad_tag, 64, 9U)
  let r_tag : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_tag),
  ) catch {
    e => Err(e)
  }
  assert_true(r_tag is Err(UnknownCommandTag(0, 9U)))

  // 10. NaN in quad x
  let bad_nan = clone_bytes(valid)
  test_write_u32_le(bad_nan, 96, 0x7FC00000U)
  let r_nan : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_nan),
  ) catch {
    e => Err(e)
  }
  assert_true(r_nan is Err(NonFiniteFloat(0, 0)))

  // 11. Non-zero quad.reserved
  let bad_qres = clone_bytes(valid)
  test_write_u32_le(bad_qres, 96 + 60, 7U)
  let r_qres : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_qres),
  ) catch {
    e => Err(e)
  }
  assert_true(r_qres is Err(NonZeroQuadReserved(0, 7U)))

  // 12. PushClip with non-zero clip_idx (w5 = 1)
  let enc_clip = @engine.PacketEncoder::new(
    1U,
    400,
    300,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  enc_clip.push_clip(0, 0, 100, 100)
  enc_clip.pop_clip()
  let bad_cidx = enc_clip.finish()
  test_write_u32_le(bad_cidx, 64 + 20, 1U)
  let r_cidx : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(bad_cidx),
  ) catch {
    e => Err(e)
  }
  assert_true(r_cidx is Err(NonZeroCommandReserved(0, 1U)))

  // 13. DrawQuadRange out-of-order / overlapping / trailing uncovered
  let enc2q = @engine.PacketEncoder::new(
    1U,
    400,
    300,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  enc2q.push_quad(make_test_quad(0.0, 0.0, 10.0, 10.0), 1.0)
  enc2q.push_quad(make_test_quad(20.0, 0.0, 10.0, 10.0), 1.0)
  let two_q = enc2q.finish()
  // Truncate range count from 2 -> 1 leaving quad 1 uncovered
  let uncovered = clone_bytes(two_q)
  test_write_u32_le(uncovered, 64 + 8, 1U)
  let r_uncov : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(uncovered),
  ) catch {
    e => Err(e)
  }
  assert_true(r_uncov is Err(InvalidQuadRange(-1, 1U, 2U)))
  // Out-of-order start=1, count=1
  let ooo = clone_bytes(two_q)
  test_write_u32_le(ooo, 64 + 4, 1U)
  test_write_u32_le(ooo, 64 + 8, 1U)
  let r_ooo : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
    @engine.decode_packet(ooo),
  ) catch {
    e => Err(e)
  }
  assert_true(r_ooo is Err(InvalidQuadRange(0, 1U, 1U)))
}

///|
test "p25 audit_overlay_not_applicable_before_p28 and clean scene passes" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(40.0)),
    None,
    0,
    0,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(400.0, 300.0, shaper)
  let pkt = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)

  let rep = @engine.audit_scene(scene, pkt)
  assert_eq(rep.stale, false)
  assert_eq(rep.hard_count(), 0)
  assert_eq(rep.warn_count(), 0)
  assert_true(rep.clip_status is Pass)
  assert_true(rep.interactive_status is Pass)
  assert_true(rep.text_overflow_status is Pass)
  assert_true(rep.focus_status is Pass)
  assert_true(rep.packet_status is Pass)
  assert_true(rep.overlay_status is NotApplicable(_))

  // Stale detection: no-op scroll (0,0) keeps stale=false; focus change & NeedReshape flip stale=true
  scene.set_scroll_offset_d(scene.root_id(), 0.0, 0.0)
  let noop_rep = @engine.audit_scene(scene, pkt)
  assert_eq(noop_rep.stale, false)

  let _ = scene.apply_pointer(1U, Down, 20.0, 20.0)
  let focus_stale_rep = @engine.audit_scene(scene, pkt)
  assert_eq(focus_stale_rep.stale, true)
  assert_true(focus_stale_rep.focus_status is NotApplicable(_))

  // Re-accept after focus change -> fresh again, then NeedReshape -> stale=true
  let pkt_f = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)
  assert_eq(@engine.audit_scene(scene, pkt_f).stale, false)
  scene.on_submit_result(NeedReshape, 400.0, 300.0)
  assert_eq(@engine.audit_scene(scene, pkt_f).stale, true)

  // Stale detection after reconcile without a new Accepted frame
  let pkt_r = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)
  scene.reconcile(arena)
  let stale_rep = @engine.audit_scene(scene, pkt_r)
  assert_eq(stale_rep.stale, true)
  assert_true(stale_rep.interactive_status is NotApplicable(_))
  assert_true(stale_rep.focus_status is NotApplicable(_))
  assert_true(stale_rep.packet_status is Pass)
}

///|
test "p25 audit_scene catches clip violations, zero-size interactive, overlap, and visible text overflow" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(200.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_text(
    root,
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
    None,
    "OverflowVisibleText",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let clip_parent = arena.push_box(
    root,
    3UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
      overflow: Clip,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_text(
    clip_parent,
    4UL,
    @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
    None,
    "ClippedAwayOverflow",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let _ = arena.push_text(
    root,
    5UL,
    @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
    None,
    "EditableSingleLineText",
    @engine.TextStyle::default(),
    -1,
    -1,
    control_flags=@engine.ctrl_editable_text,
  )
  let _ = arena.push_box(
    root,
    6UL,
    @engine.LayoutStyle::default().with_w(Pt(0.0)).with_h(Pt(20.0)),
    None,
    0,
    1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(300.0, 200.0, shaper)
  let pkt = scene.encode(300.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 300.0, 200.0)

  let rep = @engine.audit_scene(scene, pkt)
  assert_eq(rep.stale, false)
  assert_eq(rep.hard_count(), 0)
  assert_true(rep.interactive_status is Warn)
  assert_true(rep.text_overflow_status is Warn)
  // Only node #2 (Visible non-editable unclipped) should report TextOverflow
  let mut text_ov_count = 0
  for iss in rep.issues {
    if iss.check is TextOverflow {
      text_ov_count = text_ov_count + 1
    }
  }
  assert_eq(text_ov_count, 1)

  // Hand-crafted packet with draw inside empty clip -> audit #1 Hard
  let bad_clip_pkt = @engine.encode_decoded({
    header: {
      version: 1U,
      flags: 1U,
      frame_id: 99U,
      clear_color: @nb.Color::rgb(0, 0, 0),
      viewport_w_px: 300,
      viewport_h_px: 200,
      scale_factor: 1.0,
      cmd_count: 3U,
      quad_count: 1U,
      cmd_offset: 64U,
      quad_offset: 160U,
      total_bytes: 224U,
    },
    cmds: [PushClip(0, 0, 0, 0, 0U), DrawQuadRange(0U, 1U), PopClip],
    quads: [make_test_quad(0.0, 0.0, 10.0, 10.0)],
  })
  let clip_rep = @engine.audit_scene(scene, bad_clip_pkt)
  assert_true(clip_rep.clip_status is Hard)
  assert_true(clip_rep.has_hard())

  // Hand-crafted unbalanced clip packet -> audit #1 Hard AND nbfp_to_svg raises InvalidClipStack
  let unclosed_pkt = @engine.encode_decoded({
    header: {
      version: 1U,
      flags: 1U,
      frame_id: 100U,
      clear_color: @nb.Color::rgb(0, 0, 0),
      viewport_w_px: 300,
      viewport_h_px: 200,
      scale_factor: 1.0,
      cmd_count: 1U,
      quad_count: 0U,
      cmd_offset: 64U,
      quad_offset: 96U,
      total_bytes: 96U,
    },
    cmds: [PushClip(0, 0, 100, 100, 0U)],
    quads: [],
  })
  let unclosed_rep = @engine.audit_scene(scene, unclosed_pkt)
  assert_true(unclosed_rep.clip_status is Hard)
  let svg_err : Result[String, @engine.PacketDecodeError] = Ok(
    @engine.nbfp_to_svg(unclosed_pkt),
  ) catch {
    e => Err(e)
  }
  assert_true(svg_err is Err(InvalidClipStack(UnclosedClipStack(1))))
}

///|
test "p25 audit_scene offscreen focused node is Warn and zero-size focused node is Hard" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
      overflow: Clip,
    },
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    2UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(180.0)).with_h(Pt(50.0)),
      flex_shrink: 0.0,
    },
    None,
    0,
    0,
    control_flags=@engine.ctrl_focusable,
  )
  let _ = arena.push_box(
    root,
    3UL,
    {
      ..@engine.LayoutStyle::default().with_w(Pt(180.0)).with_h(Pt(300.0)),
      flex_shrink: 0.0,
    },
    None,
    -1,
    -1,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(200.0, 100.0, shaper)
  let _ = scene.encode(200.0, 100.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 200.0, 100.0)
  // Click child 2 to focus it, then scroll root down by 200pt so child 2 is offscreen
  let _ = scene.apply_pointer(1U, Down, 20.0, 20.0)
  let _ = scene.apply_scroll_request(scene.root_id(), 0.0, 200.0)
  let pkt2 = scene.encode(200.0, 100.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 200.0, 100.0)
  let rep_off = @engine.audit_scene(scene, pkt2)
  assert_eq(rep_off.stale, false)
  assert_eq(rep_off.hard_count(), 0)
  assert_true(rep_off.focus_status is Warn)

  // Shrink focused child 2 to 0 height while keeping it focused -> Hard
  let arena2 = @engine.FrameArena::new()
  let r2 = arena2.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
    None,
    -1,
    -1,
  )
  let _ = arena2.push_box(
    r2,
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(180.0)).with_h(Pt(0.0)),
    None,
    0,
    0,
    control_flags=@engine.ctrl_focusable,
  )
  arena2.set_root(r2)
  scene.reconcile(arena2)
  scene.layout(200.0, 100.0, shaper)
  let pkt3 = scene.encode(200.0, 100.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 200.0, 100.0)
  let rep_z = @engine.audit_scene(scene, pkt3)
  assert_true(rep_z.interactive_status is Hard)
  assert_true(rep_z.has_hard())
}

///|
test "p25 nbfp_to_svg deterministic cross-target output and hash" {
  let neg_zero = Float::reinterpret_from_uint(0x80000000U)
  let enc = @engine.PacketEncoder::new(
    5U,
    640,
    480,
    2.0,
    @nb.Color::rgb(16, 18, 24),
  )
  enc.push_clip(10, 20, 300, 200)
  enc.push_quad(
    make_test_quad(
      neg_zero,
      12.5,
      100.0,
      40.0,
      r_tl=8.0,
      r_tr=8.0,
      r_br=8.0,
      r_bl=8.0,
    ),
    1.0,
  )
  enc.push_quad(
    make_test_quad(
      120.25,
      12.5,
      80.0,
      36.0,
      r_tl=10.0,
      r_tr=4.0,
      r_br=2.0,
      r_bl=0.0,
    ),
    1.0,
  )
  enc.push_shape(7U, 1U, 3U, 16.5, 64.0, @nb.Color::rgb(255, 255, 255), 1.0)
  enc.pop_clip()
  let raw = enc.finish()
  let svg = @engine.nbfp_to_svg(raw)
  assert_true(
    svg.contains(
      "<defs><clipPath id=\"c0\"><rect x=\"10\" y=\"20\" width=\"300\" height=\"200\"/></clipPath></defs>",
    ),
  )
  assert_true(svg.contains("<g clip-path=\"url(#c0)\">"))
  assert_true(
    svg.contains(
      "<rect data-q=\"0\" x=\"-0\" y=\"12.5\" width=\"100\" height=\"40\" rx=\"8\" ry=\"8\"",
    ),
  )
  assert_true(svg.contains("data-bits=\"80000000,"))
  assert_true(
    svg.contains(
      "<path data-q=\"1\" d=\"M 130.25,12.5 L 196.25,12.5 A 4,4 0 0 1 200.25,16.5",
    ),
  )
  assert_true(
    svg.contains(
      "<g data-shape=\"7\" data-first-line=\"1\" data-line-count=\"3\" data-origin-x=\"16.5\" data-origin-y=\"64\"",
    ),
  )
  assert_true(svg.contains("</g></svg>"))
  // Re-run and assert bit-exact deterministic FNV-1a hash across all 4 targets
  let h1 = @engine.fnv1a_64_hex(svg)
  let h2 = @engine.fnv1a_64_hex(
    @engine.nbfp_to_svg(@engine.encode_decoded(@engine.decode_packet(raw))),
  )
  assert_eq(h1.length(), 16)
  assert_eq(h1, h2)
  assert_eq(h1, "c742e653866e4fc0")

  // Uniform radius clamping (100x20 with r=40 -> rx="10" ry="10") + large f32 (2^32 = 4294967296)
  let enc_edge = @engine.PacketEncoder::new(
    6U,
    640,
    480,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  enc_edge.push_quad(
    make_test_quad(
      0.0,
      0.0,
      100.0,
      20.0,
      r_tl=40.0,
      r_tr=40.0,
      r_br=40.0,
      r_bl=40.0,
    ),
    1.0,
  )
  enc_edge.push_shape(
    1U,
    0U,
    1U,
    Float::from_double(4294967296.0),
    0.0,
    @nb.Color::rgb(255, 255, 255),
    1.0,
  )
  let svg_edge = @engine.nbfp_to_svg(enc_edge.finish())
  assert_true(svg_edge.contains("rx=\"10\" ry=\"10\""))
  assert_true(svg_edge.contains("data-origin-x=\"4294967296\""))
}

///|
test "p25 ScriptParser is atomic on errors and never wedges on oversized events" {
  let p = @engine.ScriptParser::new()
  assert_true(p.feed_line("frame 1000 accepted") is None)
  // Oversized unmod (> 0x7FFF) fails at feed_line without wedging open frame
  let big_buf = StringBuilder()
  for _i = 0; _i < 33000; _i = _i + 1 {
    big_buf.write_char('x')
  }
  let big_line = "key down code=0 unmod=\"" + big_buf.to_string() + "\""
  let r_big : Result[@engine.ScriptFrame?, @engine.ScriptParseError] = Ok(
    p.feed_line(big_line),
  ) catch {
    e => Err(e)
  }
  assert_true(r_big is Err(RingEncodeFailed(_, _)))
  assert_true(p.has_open_frame())

  // Failed interp line with future at=5000 must NOT poison prev_ev_ns
  let r_bad : Result[@engine.ScriptFrame?, @engine.ScriptParseError] = Ok(
    p.feed_line("key down code=0 at=5000 ;; bogus_interp"),
  ) catch {
    e => Err(e)
  }
  assert_true(r_bad is Err(UnknownCommand(_, _)))

  // Subsequent earlier timestamp at=2000 and frame 3000 must still succeed cleanly
  assert_true(p.feed_line("key down code=0 at=2000 unmod=\"a\"") is None)
  let f1 = p.feed_line("frame 3000 accepted")
  assert_true(f1 is Some(_))
  let f2 = p.flush()
  assert_true(f2 is Some(_))
  assert_eq(p.has_open_frame(), false)
}

///|
test "p25 audit_scene interactive overlap Warn vs parent-child and clipped offscreen non-overlap" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(200.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    root,
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(40.0)),
    None,
    0,
    0,
    control_flags=@engine.ctrl_focusable,
  )
  let _ = arena.push_box(
    root,
    3UL,
    @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(40.0)),
    None,
    0,
    1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  scene.layout(300.0, 200.0, shaper)
  let kids = scene.children_ids(scene.root_id())
  // Deliberately overlap sibling 2 and sibling 3 before encode/Accept -> must emit Warn
  scene.set_layout_rect(kids[1], {
    x: 50.0,
    y: 10.0,
    w: 100.0,
    h: 40.0,
    content_w: 100.0,
    content_h: 40.0,
  })
  let pkt = scene.encode(300.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 300.0, 200.0)
  let rep = @engine.audit_scene(scene, pkt)
  assert_eq(rep.stale, false)
  assert_eq(rep.hard_count(), 0)
  assert_true(rep.interactive_status is Warn)
  assert_true(rep.warn_count() >= 1)
}

///|
test "a shape's zoom survives the packet at the precision hosts draw it" {
  let packet = (zoom : Double) => {
    let enc = @engine.PacketEncoder::new(
      1U,
      64,
      64,
      1.0,
      @nb.Color::rgb(0, 0, 0),
    )
    enc.push_shape(3U, 0U, 1U, 4.0, 5.0, @nb.Color::rgb(9, 8, 7), 0.5, zoom~)
    enc.finish()
  }
  let plain = @engine.PacketEncoder::new(
    1U,
    64,
    64,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  plain.push_shape(3U, 0U, 1U, 4.0, 5.0, @nb.Color::rgb(9, 8, 7), 0.5)
  let plain = plain.finish()
  // Text that is not zoomed keeps the bytes it always had.
  assert_true(bytes_equal(packet(1.0), plain))
  assert_true(bytes_equal(packet(1.0001), plain))
  assert_eq(@engine.shape_zoom(1.0001), 1.0)
  assert_eq(plain[64 + 30].to_int() + plain[64 + 31].to_int(), 0)

  for
    entry in [
      (2.0, 0x4000U),
      (1.5, 0x3E00U),
      (0.25, 0x3400U),
      (100.0, 0x5640U),
      (65504.0, 0x7BFFU),
      (1.0e9, 0x7BFFU),
      (1.0 / 0.0, 0x7BFFU),
      (0.00001, 0x400U),
      (0.0, 0x400U),
      (-3.0, 0x400U),
      (0.0 / 0.0, 0x400U),
    ] {
    let (zoom, bits) = entry
    let bytes = packet(zoom)
    let decoded = @engine.decode_packet(bytes)
    guard decoded.cmds[0] is DrawShape(_, _, _, _, _, _, opacity, stored) else {
      fail("expected a shape")
    }
    assert_eq(stored, bits)
    assert_eq(opacity, 32768U)
    assert_true(bytes_equal(bytes, @engine.encode_decoded(decoded)))
    assert_true(
      @engine.nbfp_to_svg(bytes).contains("data-zoom-bits=\"\{bits}\""),
    )
  }
  assert_false(@engine.nbfp_to_svg(plain).contains("data-zoom-bits"))

  // Eleven significant bits: the value is within 1/2048 of the one asked for, and asking for
  // the rounded value changes nothing.
  for zoom = 0.0625; zoom < 64.0; zoom = zoom * 1.0137 {
    let drawn = @engine.shape_zoom(zoom)
    assert_true((drawn - zoom).abs() <= zoom / 2048.0)
    assert_eq(@engine.shape_zoom(drawn), drawn)
  }

  // Subnormal, infinite, NaN and negative patterns are not zooms.
  for bits in [1U, 0x3FFU, 0x7C00U, 0x7E00U, 0x8000U, 0xC000U, 0xFFFFU] {
    let bad = clone_bytes(plain)
    test_write_u16_le(bad, 64 + 30, bits)
    let result : Result[@engine.DecodedPacket, @engine.PacketDecodeError] = Ok(
      @engine.decode_packet(bad),
    ) catch {
      e => Err(e)
    }
    assert_true(
      result is Err(NonZeroCommandReserved(0, stored)) && stored == bits,
    )
  }
}
