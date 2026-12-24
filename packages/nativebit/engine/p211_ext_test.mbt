///|
fn p211_write_u32_le(buf : FixedArray[Byte], off : Int32, v : UInt32) -> Unit {
  buf.unsafe_write_uint32_le(off, v)
}

///|
fn p211_copy_bytes(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let out = FixedArray::make(src.length(), b'\x00')
  for i = 0; i < src.length(); i = i + 1 {
    out[i] = src[i]
  }
  out
}

///|
fn p211_origin_anchor() -> @engine.AnchorSpec {
  {
    anchor_key: 0UL,
    placement: ViewportOffset(0.0, 0.0),
    gap_pt: 0.0,
    margin_pt: 0.0,
    drag_dx: 0.0,
    drag_dy: 0.0,
  }
}

///|
fn p211_make_valid_ext_pair() -> (FixedArray[Byte], FixedArray[Byte]) raise {
  let enc = @engine.PacketEncoder::new(
    7U,
    400,
    300,
    2.0,
    @nb.Color::rgb(10, 12, 16),
  )
  let sidecar = @engine.SidecarEncoder::new(7U, 3U)
  enc.push_clip(20, 20, 200, 160)
  let clip_ord = (enc.current_cmd_count() - 1).reinterpret_as_uint()
  sidecar.push_rounded_clip(
    clip_ord, 20.0, 20.0, 200.0, 160.0, 16.0, 16.0, 16.0, 16.0,
  )
  let iq : @engine.NbQuad = {
    x: 40.0,
    y: 40.0,
    w: 32.0,
    h: 32.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::rgb(255, 200, 80),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  let icon_ord = enc.push_icon_quad(iq, 1.0)
  assert_true(icon_ord >= 0)
  sidecar.push_icon_quad(
    icon_ord.reinterpret_as_uint(),
    42U,
    @nb.Color::rgb(255, 200, 80),
    65535U,
  )
  enc.pop_clip()
  (enc.finish(), sidecar.finish())
}

///|
test "p211_nbex_roundtrip_and_strict_parity_validation" {
  let (base_bytes, sidecar_bytes) = p211_make_valid_ext_pair()
  assert_eq(sidecar_bytes.length(), 32 + 2 * 48)

  // Valid decode with all caps
  let (dec_base, dec_sc_opt) = @engine.decode_sidecar_ext(
    base_bytes, sidecar_bytes, @engine.host_cap_all,
  )
  assert_eq(dec_base.header.frame_id, 7U)
  let sc = match dec_sc_opt {
    Some(s) => s
    None => fail("expected Some(DecodedSidecar)")
  }
  assert_eq(
    sc.header.required_caps,
    @engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
  )
  assert_eq(sc.header.icon_epoch, 3U)
  assert_eq(sc.entries.length(), 2)

  // Empty sidecar -> None
  let (_, empty_opt) = @engine.decode_sidecar_ext(
    base_bytes,
    FixedArray::make(0, b'\x00'),
    @engine.host_cap_none,
  )
  assert_true(empty_opt is None)

  // UnsupportedFeature classification checks
  // 1. version != 1
  let bad_ver = p211_copy_bytes(sidecar_bytes)
  bad_ver[4] = b'\x02'
  let mut got_ver : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(base_bytes, bad_ver, @engine.host_cap_all) catch {
    err => {
      got_ver = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_ver, @engine.SubmitResult::UnsupportedFeature)

  // 2. required_caps exceeds host_caps
  let mut got_caps : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(
    base_bytes, sidecar_bytes, @engine.host_cap_rounded_clip,
  ) catch {
    err => {
      got_caps = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_caps, @engine.SubmitResult::UnsupportedFeature)

  // 3. unknown entry kind
  let bad_kind = p211_copy_bytes(sidecar_bytes)
  p211_write_u32_le(bad_kind, 32 + 4, 99U)
  let mut got_kind : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(base_bytes, bad_kind, @engine.host_cap_all) catch {
    err => {
      got_kind = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_kind, @engine.SubmitResult::UnsupportedFeature)

  // 4. rounded clip depth > 8 -> UnsupportedFeature
  let deep_enc = @engine.PacketEncoder::new(
    8U,
    200,
    200,
    1.0,
    @nb.Color::transparent(),
  )
  let deep_sc = @engine.SidecarEncoder::new(8U, 0U)
  for _i = 0; _i < 9; _i = _i + 1 {
    deep_enc.push_clip(0, 0, 200, 200)
    let ord = (deep_enc.current_cmd_count() - 1).reinterpret_as_uint()
    deep_sc.push_rounded_clip(ord, 0.0, 0.0, 200.0, 200.0, 8.0, 8.0, 8.0, 8.0)
  }
  for _i = 0; _i < 9; _i = _i + 1 {
    deep_enc.pop_clip()
  }
  let deep_base = deep_enc.finish()
  let deep_sidecar = deep_sc.finish()
  let mut got_depth : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(
    deep_base, deep_sidecar, @engine.host_cap_all,
  ) catch {
    err => {
      got_depth = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_depth, @engine.SubmitResult::UnsupportedFeature)

  // Strict base-packet parity checks (Retry):
  // 5. viewport_w_px = 0x80000000
  let bad_vp = p211_copy_bytes(base_bytes)
  p211_write_u32_le(bad_vp, 16, 0x80000000U)
  let mut got_vp : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(
    bad_vp, sidecar_bytes, @engine.host_cap_all,
  ) catch {
    err => {
      got_vp = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_vp, @engine.SubmitResult::Retry)

  // 6. All 12 NbQuad float offsets with NaN (0x7FC00000) must reject with Retry
  let q_off = dec_base.header.quad_offset.reinterpret_as_int()
  let float_offsets : Array[Int32] = [
    0, 4, 8, 12, 16, 20, 24, 28, 40, 44, 52, 56,
  ]
  for fo in float_offsets {
    let bad_q = p211_copy_bytes(base_bytes)
    p211_write_u32_le(bad_q, q_off + fo, 0x7FC00000U)
    let mut got_nan : @engine.SubmitResult = Accepted
    let _ = @engine.decode_sidecar_ext(
      bad_q, sidecar_bytes, @engine.host_cap_all,
    ) catch {
      err => {
        got_nan = err.to_submit_result()
        (dec_base, None)
      }
    }
    assert_eq(got_nan, @engine.SubmitResult::Retry)
  }

  // 7. Duplicate/out-of-order ordinal, icon_epoch == 0 when icon used, seen_caps != required_caps -> Retry
  let bad_ord = p211_copy_bytes(sidecar_bytes)
  p211_write_u32_le(bad_ord, 32 + 48, 0U)
  let mut got_ord : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(base_bytes, bad_ord, @engine.host_cap_all) catch {
    err => {
      got_ord = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_ord, @engine.SubmitResult::Retry)

  let bad_ep = p211_copy_bytes(sidecar_bytes)
  p211_write_u32_le(bad_ep, 16, 0U)
  let mut got_ep : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(base_bytes, bad_ep, @engine.host_cap_all) catch {
    err => {
      got_ep = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_ep, @engine.SubmitResult::Retry)

  let bad_req = p211_copy_bytes(sidecar_bytes)
  p211_write_u32_le(bad_req, 12, @engine.host_cap_rounded_clip)
  let mut got_req : @engine.SubmitResult = Accepted
  let _ = @engine.decode_sidecar_ext(base_bytes, bad_req, @engine.host_cap_all) catch {
    err => {
      got_req = err.to_submit_result()
      (dec_base, None)
    }
  }
  assert_eq(got_req, @engine.SubmitResult::Retry)
}

///|
test "p211_push_icon_quad_flush_and_transparent_culling" {
  let enc = @engine.PacketEncoder::new(
    1U,
    200,
    200,
    1.0,
    @nb.Color::transparent(),
  )
  let bg : @engine.NbQuad = {
    x: 0.0,
    y: 0.0,
    w: 100.0,
    h: 100.0,
    r_tl: 0.0,
    r_tr: 0.0,
    r_br: 0.0,
    r_bl: 0.0,
    fill: @nb.Color::rgb(40, 40, 50),
    border: @nb.Color::transparent(),
    border_width: 0.0,
    shadow_blur: 0.0,
    shadow: @nb.Color::transparent(),
    shadow_offset_y: 0.0,
    shadow_offset_x: 0.0,
  }
  enc.push_quad(bg, 1.0)
  // Quantized-transparent opacity must return -1 BEFORE flushing bg, never aliasing bg's ordinal!
  let culled_ord = enc.push_icon_quad(bg, 0.001)
  assert_eq(culled_ord, -1)
  // Visible icon flushes bg (cmd 0: DrawQuadRange(0,1)), emits isolated cmd 1: DrawQuadRange(1,1)
  let vis_ord = enc.push_icon_quad(bg, 1.0)
  assert_eq(vis_ord, 1)
  // Subsequent quad starts cmd 2: DrawQuadRange(2,1)
  enc.push_quad(bg, 1.0)
  // Inside empty clip returns -1
  enc.push_clip(0, 0, 0, 0)
  let empty_ord = enc.push_icon_quad(bg, 1.0)
  assert_eq(empty_ord, -1)
  enc.pop_clip()

  let decoded = @engine.decode_packet(enc.finish())
  assert_eq(decoded.quads.length(), 3)
  assert_eq(decoded.cmds[0], @engine.DecodedCmd::DrawQuadRange(0U, 1U))
  assert_eq(decoded.cmds[1], @engine.DecodedCmd::DrawQuadRange(1U, 1U))
  assert_eq(decoded.cmds[2], @engine.DecodedCmd::DrawQuadRange(2U, 1U))
}

///|
test "p211_deterministic_icon_port_atomic_epoch_release_and_recreation" {
  let port = @engine.DeterministicIconPort::new()
  // Canonical key treats -0.0 and +0.0 identically and clamps weight to 0..3
  assert_eq(
    @engine.icon_source_key(SfSymbol("star", -0.0, -5)),
    @engine.icon_source_key(SfSymbol("star", 0.0, 0)),
  )
  assert_eq(
    @engine.icon_source_key(SfSymbol("star", 16.0, 99)),
    @engine.icon_source_key(SfSymbol("star", 16.0, 3)),
  )

  // RawR8 validation
  assert_eq(port.register_raw_r8(10UL, 2, 2, Bytes::make(3, b'\x80')), false)
  assert_eq(port.register_raw_r8(10UL, 2, 2, Bytes::make(4, b'\x80')), true)

  let m1 = match @engine.IconPort::resolve_icon(port, RawR8(10UL)) {
    Some(m) => m
    None => fail("expected RawR8 icon")
  }
  assert_eq(m1.icon_epoch, 1U)
  assert_eq(port.live_icon_count(), 1)

  // Bump epoch -> old handle invalidated, RawR8 lazily recreated in epoch 2
  let ep2 = port.bump_icon_epoch()
  assert_eq(ep2, 2U)
  assert_eq(port.live_icon_count(), 0)
  let m2 = match @engine.IconPort::resolve_icon(port, RawR8(10UL)) {
    Some(m) => m
    None => fail("expected lazy RawR8 recreation in epoch 2")
  }
  assert_eq(m2.icon_epoch, 2U)
  assert_true(m2.icon_id != m1.icon_id)

  // Stale epoch release (expected_epoch = 1U) must NOT delete epoch-2 live handle
  @engine.IconPort::release_icon(port, m2.icon_id, 1U)
  assert_eq(port.is_live_icon(m2.icon_id, 2U), true)
  // Matching epoch release removes it cleanly
  @engine.IconPort::release_icon(port, m2.icon_id, 2U)
  assert_eq(port.is_live_icon(m2.icon_id, 2U), false)
  assert_eq(port.live_icon_count(), 0)
}

///|
test "p211_rounded_clip_hit_self_vs_child_nonuniform_scale_and_collapsed_axis" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()

  // Scenario 1: Non-uniform scale (2, 1) on a 100x80 rounded container with 4pt border and radius 20.
  // With scale_x=2, scale_y=1, min(sx,sy)=1 -> bw_px = 4 (at scale=1), NOT 8!
  // Self border at x=2, y=40 MUST stay clickable (e.clip = inherited_clip).
  // Child at local x=3..20 (after scale_x=2 -> x=6..40) lies inside uniform inner x=4..196 -> clickable!
  // Child corner at (6, 6) lies outside inner rounded corner (r=16) -> rejected!
  let root_l = @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(100.0))
  let root = arena.push_box(-1, 1UL, root_l, None, -1, -1)

  let card_l : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(100.0))
    .with_h(@engine.Dim::Pt(80.0)),
    overflow: @engine.Overflow::Clip,
    border_width: 4.0,
  }
  let card_p : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(30, 40, 60),
    border_color: @nb.Color::rgb(120, 140, 180),
    radius: @nb.Corners::all(20.0),
  }
  let card = arena.push_box(
    root,
    2UL,
    card_l,
    Some(card_p),
    0,
    1,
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
  // Child covers full card inner area (at scale_x=2, x=0..200, y=0..80)
  let child_l = @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(100.0))
    .with_h(@engine.Dim::Pt(80.0))
  let child_p : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(200, 80, 80),
  }
  let child = arena.push_box(card, 3UL, child_l, Some(child_p), 0, 2)
  // Translate child -2pt in X so under scale_x=2 it starts at presented x=4 (inside uniform bw=4, left of legacy bw*sx=8)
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
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  assert_eq(scene.needs_ext_encode(), true)
  scene.layout(200.0, 100.0, shaper)
  scene.sync_spring_targets(0UL)
  let _ = scene.evaluate_springs_and_xforms(0UL)

  let (base_b, sc_b, req_caps) = scene.encode_ext(
    200.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  assert_eq(req_caps, @engine.host_cap_rounded_clip)
  let (_, sc_dec_opt) = @engine.decode_sidecar_ext(
    base_b, sc_b, @engine.host_cap_all,
  )
  assert_true(sc_dec_opt is Some(_))
  scene.on_submit_result_presented(Accepted, 200.0, 100.0)
  assert_eq(scene.negotiated_caps(), @engine.host_cap_all)

  let card_id = scene.find_unique_by_key(2UL)
  let child_id = scene.find_unique_by_key(3UL)

  // 1. Self visible border at (2, 40) -> hits card (NOT clipped out by its own inner scissor!)
  assert_eq(
    scene.hit_test_accepted_ext(2.0, 40.0, require_action=true),
    card_id,
  )
  // 2. Child at (6, 40) (between uniform bw=4 and legacy per-axis bw*sx=8) -> hits child!
  assert_eq(
    scene.hit_test_accepted_ext(6.0, 40.0, require_action=true),
    child_id,
  )
  // 3. Outer corner (1, 1) of card -> rejected by card's own outer rounded rect
  assert_eq(
    scene.hit_test_accepted_ext(1.0, 1.0, require_action=true),
    @engine.StableId::invalid(),
  )
  // 4. Child corner (6, 6) -> outside inner r=16 at (4..196, 4..76), rejected for child!
  assert_true(
    scene.hit_test_accepted_ext(6.0, 6.0, require_action=true) != child_id,
  )

  // Base-only (caps = 0U): corners become clickable, zero sidecar bytes
  let (base0, sc0, caps0) = scene.encode_ext(
    200.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_none,
  )
  assert_eq(caps0, 0U)
  assert_eq(sc0.length(), 0)
  let _ = @engine.decode_packet(base0)
  scene.on_submit_result_presented(Accepted, 200.0, 100.0)
  assert_eq(scene.negotiated_caps(), 0U)
  assert_eq(scene.hit_test_accepted_ext(1.0, 1.0, require_action=true), card_id)

  // Scenario 2: Collapsed-axis guard (w = 5, bw = 2.5 -> iw = 0):
  // Must emit PushClip(0,0,0,0), ZERO RoundedClip sidecar entries, and zero child hits.
  let a2 = @engine.FrameArena::new()
  let r2 = a2.push_box(
    -1,
    10UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(50.0))
    .with_h(@engine.Dim::Pt(50.0)),
    None,
    -1,
    -1,
  )
  let thin_l : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(5.0))
    .with_h(@engine.Dim::Pt(40.0)),
    overflow: @engine.Overflow::Clip,
    border_width: 2.5,
  }
  let thin_p : @engine.PaintStyle = {
    ..@engine.PaintStyle::default(),
    bg: @nb.Color::rgb(50, 50, 50),
    radius: @nb.Corners::all(4.0),
  }
  let thin = a2.push_box(
    r2,
    11UL,
    thin_l,
    Some(thin_p),
    -1,
    -1,
    control_flags=@engine.ctrl_clip_rounded,
  )
  let _inner_c = a2.push_box(
    thin,
    12UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(20.0))
    .with_h(@engine.Dim::Pt(20.0)),
    Some(child_p),
    0,
    9,
  )
  a2.set_root(r2)

  let s2 = @engine.Scene::new()
  s2.reconcile_with_springs(a2)
  s2.layout(50.0, 50.0, shaper)
  let (_, sc_thin, caps_thin) = s2.encode_ext(
    50.0,
    50.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  assert_eq(caps_thin, 0U)
  assert_eq(sc_thin.length(), 0)
  s2.on_submit_result_presented(Accepted, 50.0, 50.0)
  assert_eq(
    s2.hit_test_accepted_ext(2.5, 10.0, require_action=true),
    @engine.StableId::invalid(),
  )
}

///|
test "p211_nested_rounded_depth_cap_8_and_captured_value_copy_survives_rebuild" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()

  // Nest 10 opt-in rounded clip containers: sidecar must cap at 8 RoundedClip entries.
  let mut cur = arena.push_box(
    -1,
    100UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(200.0))
      .with_h(@engine.Dim::Pt(200.0)),
      overflow: @engine.Overflow::Clip,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(20, 20, 20),
      radius: @nb.Corners::all(24.0),
    }),
    0,
    10,
    control_flags=@engine.ctrl_clip_rounded,
  )
  let root_idx = cur
  for i = 1; i < 10; i = i + 1 {
    let next = arena.push_box(
      cur,
      (100 + i).to_uint64(),
      {
        ..@engine.LayoutStyle::default()
        .with_w(@engine.Dim::Pt(200.0))
        .with_h(@engine.Dim::Pt(200.0)),
        overflow: @engine.Overflow::Clip,
      },
      Some({ ..@engine.PaintStyle::default(), radius: @nb.Corners::all(24.0), }),
      -1,
      -1,
      control_flags=@engine.ctrl_clip_rounded,
    )
    cur = next
  }
  arena.set_root(root_idx)
  scene.reconcile_with_springs(arena)
  scene.layout(200.0, 200.0, shaper)

  let (b1, sc1, _) = scene.encode_ext(
    200.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  let (_, dec1) = @engine.decode_sidecar_ext(b1, sc1, @engine.host_cap_all)
  match dec1 {
    Some(s) => assert_eq(s.entries.length(), 8)
    None => fail("expected 8 rounded clip sidecar entries")
  }
  scene.on_submit_result_presented(Accepted, 200.0, 200.0)

  // Capture pointer inside the rounded root (center 100,100)
  let down_out = scene.apply_pointer_ext(1U, Down, 100.0, 100.0)
  assert_true(down_out is Captured(_, 0, 10))

  // Now rebuild scene into a plain square box with NO rounded clips and Accept BEFORE Up!
  // Captured pointer MUST still use its value-copied rounded shape (radius 24) and reject corner (2, 2)!
  let a2 = @engine.FrameArena::new()
  let sq = a2.push_box(
    -1,
    100UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(200.0)),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(1, 2, 3), }),
    0,
    10,
  )
  a2.set_root(sq)
  scene.reconcile_with_springs(a2)
  scene.layout(200.0, 200.0, shaper)
  let _ = scene.encode_ext(
    200.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  scene.on_submit_result_presented(Accepted, 200.0, 200.0)

  // Release at (2, 2) -> rejected by value-copied captured rounded shape!
  let up_corner = scene.apply_pointer_ext(1U, Up, 2.0, 2.0)
  assert_eq(up_corner, @engine.PointerOutcome::NoOp)
}

///|
test "p211_rounded_overlay_outside_click_skips_wrapper_and_survives_compaction_retry" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let build = fn(a_exiting : Bool) -> @engine.FrameArena {
    let a = @engine.FrameArena::new()
    let stack = a.push_box(
      -1,
      1UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(300.0))
      .with_h(@engine.Dim::Pt(200.0)),
      None,
      -1,
      -1,
    )
    a.set_layer_stack_root(stack)
    let _main_b = a.push_box(
      stack,
      2UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(300.0))
      .with_h(@engine.Dim::Pt(200.0)),
      Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(10, 10, 10), }),
      -1,
      -1,
    )

    // Layer A
    let la_wrap = a.push_box(
      stack,
      3UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(80.0))
      .with_h(@engine.Dim::Pt(80.0)),
      None,
      -1,
      -1,
    )
    let la_flags = @engine.layer_flag_layer |
      @engine.layer_flag_dismiss_outside |
      (if a_exiting { @engine.layer_flag_exiting } else { 0U })
    a.set_overlay_layer(la_wrap, la_flags, 0UL, p211_origin_anchor())
    let _la_body = a.push_box(
      la_wrap,
      4UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(80.0))
      .with_h(@engine.Dim::Pt(80.0)),
      Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(40, 40, 40), }),
      -1,
      -1,
    )

    // Layer B: transparent wrapper + rounded card body (radius 24, 100x100 at origin)
    let lb_wrap = a.push_box(
      stack,
      5UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(100.0))
      .with_h(@engine.Dim::Pt(100.0)),
      None,
      1,
      55,
    )
    a.set_overlay_layer(
      lb_wrap,
      @engine.layer_flag_layer | @engine.layer_flag_dismiss_outside,
      0UL,
      p211_origin_anchor(),
    )
    let _lb_body = a.push_box(
      lb_wrap,
      6UL,
      {
        ..@engine.LayoutStyle::default()
        .with_w(@engine.Dim::Pt(100.0))
        .with_h(@engine.Dim::Pt(100.0)),
        overflow: @engine.Overflow::Clip,
      },
      Some({
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(80, 90, 110),
        radius: @nb.Corners::all(24.0),
      }),
      -1,
      -1,
      control_flags=@engine.ctrl_clip_rounded,
    )
    a.set_root(stack)
    a
  }

  let a1 = build(false)
  scene.reconcile_with_springs(a1)
  scene.sync_cold_after_reconcile(a1, @engine.StableId::invalid())
  scene.layout_layer_stack(300.0, 200.0, shaper)
  let _ = scene.encode_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  scene.on_submit_result_presented(Accepted, 300.0, 200.0)

  let lb_id = scene.find_unique_by_key(5UL)
  // Inside rounded body center (50, 50) -> InsideOverlay
  assert_eq(
    scene.check_outside_click_accepted(50.0, 50.0),
    @engine.OutsideClickResult::InsideOverlay,
  )
  // Clipped outer corner (2, 2) of Layer B -> transparent wrapper skipped, rounded corner rejected -> DismissOutside(B)!
  assert_eq(
    scene.check_outside_click_accepted(2.0, 2.0),
    @engine.OutsideClickResult::DismissOutside(lb_id, 1, 55),
  )

  // Now transition Layer A to Exiting, reconcile (compacting accepted_hits!), and submit Retry
  let a2 = build(true)
  scene.reconcile_with_springs(a2)
  scene.sync_cold_after_reconcile(a2, @engine.StableId::invalid())
  scene.on_submit_result_presented(Retry, 300.0, 200.0)

  // Must STILL classify B's body as InsideOverlay and B's clipped corner as DismissOutside(B)!
  assert_eq(
    scene.check_outside_click_accepted(50.0, 50.0),
    @engine.OutsideClickResult::InsideOverlay,
  )
  assert_eq(
    scene.check_outside_click_accepted(2.0, 2.0),
    @engine.OutsideClickResult::DismissOutside(lb_id, 1, 55),
  )
}

///|
test "p211_icon_encode_svg_audit_need_icon_refresh_and_inspector_snapshot" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  assert_eq(
    icon_port.register_raw_r8(77UL, 16, 16, Bytes::make(256, b'\x80')),
    true,
  )

  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(200.0))
      .with_h(@engine.Dim::Pt(100.0)),
      overflow: @engine.Overflow::Clip,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(20, 24, 32),
      radius: @nb.Corners::all(16.0),
    }),
    -1,
    -1,
    control_flags=@engine.ctrl_clip_rounded,
  )
  let ico = arena.push_box(
    root,
    2UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(24.0))
    .with_h(@engine.Dim::Pt(24.0)),
    None,
    -1,
    -1,
  )
  arena.set_icon(ico, RawR8(77UL), @nb.Color::rgb(100, 220, 140))

  // Long emoji string (> 64 UTF-16 code units) to test surrogate-safe truncation in InspectorNode
  let emoji_buf = StringBuilder()
  for _i = 0; _i < 40; _i = _i + 1 {
    emoji_buf.write_string("😀")
  }
  let _txt = arena.push_text(
    root,
    3UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(120.0))
    .with_h(@engine.Dim::Pt(24.0)),
    None,
    emoji_buf.to_string(),
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena.set_root(root)

  scene.reconcile_with_springs(arena)
  scene.sync_cold_after_reconcile(arena, @engine.StableId::invalid())
  scene.layout(200.0, 100.0, shaper)
  scene.resolve_icons_with_port(icon_port)

  let (base_b, sc_b, req_caps) = scene.encode_ext(
    200.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  assert_eq(
    req_caps,
    @engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
  )
  scene.on_submit_result_presented(Accepted, 200.0, 100.0)

  // SVG ext output contains rounded <path> clipPath and data-icon-id rect
  let svg = @engine.nbfp_to_svg_ext(base_b, sc_b, @engine.host_cap_all)
  assert_true(svg.contains("<clipPath id=\"c0\"><path d=\"M "))
  assert_true(svg.contains("data-icon-id=\"1\""))
  assert_true(svg.contains("data-tint=\"#64dc8cff\""))

  // audit_scene_ext passes with 0 hard/warn on valid ext frame, fails Hard on unsupported caps
  let rep_ok = @engine.audit_scene_ext(
    scene, base_b, sc_b, @engine.host_cap_all,
  )
  assert_eq(rep_ok.hard_count(), 0)
  let rep_bad = @engine.audit_scene_ext(
    scene, base_b, sc_b, @engine.host_cap_none,
  )
  assert_eq(rep_bad.hard_count(), 1)
  assert_eq(rep_bad.packet_status, @engine.AuditStatus::Hard)

  // Inspector snapshot: read-only, surrogate-safe <= 64 UTF-16 CU preview, rounded corner pick_node_at
  let snap = scene.capture_inspector_snapshot(
    base_b, sc_b, @engine.host_cap_all,
  )
  assert_eq(snap.stale, false)
  assert_eq(snap.negotiated_caps, @engine.host_cap_all)
  assert_eq(snap.node_count, 3)
  assert_eq(snap.audit_hard_count, 0)
  assert_eq(snap.nodes[0].rounded_clip, true)
  assert_eq(snap.nodes[1].has_icon, true)
  assert_eq(snap.nodes[2].text_preview.length(), 64)
  // Pick in clipped corner (1, 1) -> invalid; pick in body center (100, 50) -> root
  assert_eq(snap.pick_node_at(1.0, 1.0), @engine.StableId::invalid())
  assert_eq(snap.pick_node_at(100.0, 50.0), scene.find_unique_by_key(1UL))

  // Verify NeedIconRefresh NEVER drops text shapes or marks dirty_layout!
  scene.clear_dirty(
    @engine.dirty_view | @engine.dirty_layout | @engine.dirty_hit,
  )
  assert_eq(scene.dirty_flags(), 0U)
  scene.on_submit_result_presented(NeedIconRefresh, 200.0, 100.0)
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)
  assert_eq(scene.dirty_flags() & @engine.dirty_paint, @engine.dirty_paint)
  // Re-encode immediately without relayout -> text DrawShape is STILL emitted!
  let (base_after, _, _) = scene.encode_ext(
    200.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  let dec_after = @engine.decode_packet(base_after)
  let mut has_draw_shape = false
  for cmd in dec_after.cmds {
    if cmd is DrawShape(_, _, _, _, _, _, _, _) {
      has_draw_shape = true
    }
  }
  assert_eq(has_draw_shape, true)

  // Surrogate-boundary odd limit (63 UTF-16 CU) must stop at 62 CU, never splitting a surrogate pair!
  let trunc63 = @engine.truncate_utf16_codepoint_safe(emoji_buf.to_string(), 63)
  assert_eq(trunc63.length(), 62)
}

///|
test "p211_scroll_ext_icon_color_spring_and_inspector_modal_exiting_pick" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  assert_eq(
    icon_port.register_raw_r8(88UL, 16, 16, Bytes::make(256, b'\xFF')),
    true,
  )

  // 1. Rounded scrollable container: wheel at clipped corner (2, 2) must NOT scroll; wheel at (50, 50) scrolls!
  let s1 = @engine.Scene::new()
  let a1 = @engine.FrameArena::new()
  let sc_box = a1.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(100.0))
      .with_h(@engine.Dim::Pt(100.0)),
      overflow: @engine.Overflow::Clip,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(20, 20, 20),
      radius: @nb.Corners::all(24.0),
    }),
    -1,
    -1,
    control_flags=@engine.ctrl_clip_rounded,
  )
  let _tall = a1.push_box(
    sc_box,
    2UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(100.0))
      .with_h(@engine.Dim::Pt(300.0)),
      flex_shrink: 0.0,
    },
    None,
    -1,
    -1,
  )
  a1.set_root(sc_box)
  s1.reconcile_with_springs(a1)
  s1.layout(100.0, 100.0, shaper)
  let _ = s1.encode_ext(
    100.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  s1.on_submit_result_presented(Accepted, 100.0, 100.0)
  // Clipped corner (2, 2) -> rejected
  assert_eq(
    s1.apply_scroll_ext(1_000_000UL, None, None, false, 2.0, 2.0, 0.0, 20.0),
    false,
  )
  // Center (50, 50) -> scrolls!
  assert_eq(
    s1.apply_scroll_ext(2_000_000UL, None, None, false, 50.0, 50.0, 0.0, 20.0),
    true,
  )

  // 2. Icon Box with SpringProp::TextColor animates from initial tint (red) -> target tint (blue)
  let s2 = @engine.Scene::new()
  let build_icon_scene = fn(tint : @nb.Color) -> @engine.FrameArena {
    let a = @engine.FrameArena::new()
    let r = a.push_box(
      -1,
      10UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(64.0))
      .with_h(@engine.Dim::Pt(64.0)),
      None,
      -1,
      -1,
    )
    a.set_icon(r, RawR8(88UL), tint)
    a.set_springs(r, [
      @engine.SpringSpec::new(
        @engine.SpringProp::TextColor,
        @engine.SpringConfig::snappy(),
      ),
    ])
    a.set_root(r)
    a
  }
  s2.reconcile_with_springs(build_icon_scene(@nb.Color::rgb(255, 0, 0)))
  s2.layout(64.0, 64.0, shaper)
  s2.resolve_icons_with_port(icon_port)
  s2.sync_spring_targets(0UL)
  let _ = s2.evaluate_springs_and_xforms(0UL)
  let _ = s2.encode_ext(
    64.0,
    64.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  s2.on_submit_result_presented(Accepted, 64.0, 64.0)

  // Change tint to pure blue -> TextColor spring should activate!
  s2.reconcile_with_springs(build_icon_scene(@nb.Color::rgb(0, 0, 255)))
  s2.resolve_icons_with_port(icon_port)
  s2.sync_spring_targets(16_000_000UL)
  assert_eq(s2.has_active_springs(), true)
  let _ = s2.evaluate_springs_and_xforms(48_000_000UL)
  let (b_mid, sc_mid, _) = s2.encode_ext(
    64.0,
    64.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  let (_, dec_mid) = @engine.decode_sidecar_ext(
    b_mid, sc_mid, @engine.host_cap_all,
  )
  match dec_mid {
    Some(sc) =>
      match sc.entries[0] {
        IconQuad(_, _, mid_tint, _) => {
          assert_true(mid_tint.r() > 0 && mid_tint.r() < 255)
          assert_true(mid_tint.b() > 0 && mid_tint.b() < 255)
        }
        _ => fail("expected IconQuad entry")
      }
    None => fail("expected Some(DecodedSidecar)")
  }

  // 3. InspectorSnapshot::pick_node_at skips modal-inerted (< accepted_inert_floor) and Exiting layers
  let s3 = @engine.Scene::new()
  let a3 = @engine.FrameArena::new()
  let stack = a3.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(200.0)),
    None,
    -1,
    -1,
  )
  a3.set_layer_stack_root(stack)
  let _main_box = a3.push_box(
    stack,
    2UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(200.0)),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(10, 10, 10), }),
    -1,
    -1,
  )
  let modal = a3.push_box(
    stack,
    3UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(80.0))
    .with_h(@engine.Dim::Pt(80.0)),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(60, 60, 80), }),
    -1,
    -1,
  )
  a3.set_overlay_layer(
    modal,
    @engine.layer_flag_layer | @engine.layer_flag_modal,
    0UL,
    p211_origin_anchor(),
  )
  let exiting_ov = a3.push_box(
    stack,
    4UL,
    @engine.LayoutStyle::default()
    .with_w(@engine.Dim::Pt(200.0))
    .with_h(@engine.Dim::Pt(200.0)),
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(90, 20, 20), }),
    -1,
    -1,
  )
  a3.set_overlay_layer(
    exiting_ov,
    @engine.layer_flag_layer | @engine.layer_flag_exiting,
    0UL,
    p211_origin_anchor(),
  )
  a3.set_root(stack)

  s3.reconcile_with_springs(a3)
  s3.sync_cold_after_reconcile(a3, @engine.StableId::invalid())
  s3.layout_layer_stack(200.0, 200.0, shaper)
  let (b3, sc3, _) = s3.encode_ext(
    200.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  s3.on_submit_result_presented(Accepted, 200.0, 200.0)
  let snap3 = s3.capture_inspector_snapshot(b3, sc3, @engine.host_cap_all)
  // At (40, 40): exiting_ov is skipped, modal is picked!
  assert_eq(snap3.pick_node_at(40.0, 40.0), s3.find_unique_by_key(3UL))
  // At (150, 150): outside modal, main_box is modal-inerted (< accepted_inert_floor) -> invalid!
  assert_eq(snap3.pick_node_at(150.0, 150.0), @engine.StableId::invalid())
}

///|
test "p211_review_ext_candidates_discarded_after_retry_and_encode_error" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let build = fn(arena : @engine.FrameArena, rounded : Bool) -> Unit {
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
        .with_h(@engine.Dim::Pt(100.0)),
        overflow: @engine.Overflow::Clip,
      },
      Some({
        ..@engine.PaintStyle::default(),
        bg: @nb.Color::rgb(20, 20, 20),
        radius: @nb.Corners::all(30.0),
      }),
      -1,
      -1,
      control_flags=if rounded { @engine.ctrl_clip_rounded } else { 0U },
    )
    let _ = arena.push_box(
      card,
      3UL,
      @engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(100.0))
      .with_h(@engine.Dim::Pt(100.0)),
      Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(200, 0, 0), }),
      0,
      7,
    )
    arena.set_root(root)
  }

  // Case 1: encode_ext -> Retry -> remove ctrl_clip_rounded -> plain Scene::encode -> Accepted
  let scene = @engine.Scene::new()
  let a1 = @engine.FrameArena::new()
  build(a1, true)
  scene.reconcile_with_springs(a1)
  scene.sync_cold_after_reconcile(a1, @engine.StableId::invalid())
  scene.layout(200.0, 200.0, shaper)
  let _ = scene.encode_ext(
    200.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  )
  scene.on_submit_result_presented(Retry, 200.0, 200.0)

  let a2 = @engine.FrameArena::new()
  build(a2, false)
  scene.reconcile_with_springs(a2)
  scene.sync_cold_after_reconcile(a2, @engine.StableId::invalid())
  scene.layout(200.0, 200.0, shaper)
  assert_eq(scene.needs_ext_encode(), false)
  let _ = scene.encode(200.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result_presented(Accepted, 200.0, 200.0)

  let child = scene.find_unique_by_key(3UL)
  assert_eq(scene.negotiated_caps(), 0U)
  assert_eq(scene.hit_test_accepted_ext(2.0, 2.0, require_action=true), child)
  assert_true(scene.apply_pointer_ext(1U, Down, 2.0, 2.0) is Captured(_, 0, 7))

  // Case 2: encode_ext raises ClipStackOverflow partway -> next plain Scene::encode -> Accepted
  // must NOT promote half-built ext candidates!
  let s2 = @engine.Scene::new()
  let deep = @engine.FrameArena::new()
  let mut cur = deep.push_box(
    -1,
    1UL,
    {
      ..@engine.LayoutStyle::default()
      .with_w(@engine.Dim::Pt(100.0))
      .with_h(@engine.Dim::Pt(100.0)),
      overflow: @engine.Overflow::Clip,
    },
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(20, 20, 20),
      radius: @nb.Corners::all(30.0),
    }),
    -1,
    -1,
    control_flags=@engine.ctrl_clip_rounded,
  )
  let deep_root = cur
  for i = 0; i < 66; i = i + 1 {
    cur = deep.push_box(
      cur,
      (100 + i).to_uint64(),
      {
        ..@engine.LayoutStyle::default()
        .with_w(@engine.Dim::Pt(100.0))
        .with_h(@engine.Dim::Pt(100.0)),
        overflow: @engine.Overflow::Clip,
      },
      None,
      -1,
      -1,
    )
  }
  deep.set_root(deep_root)
  s2.reconcile_with_springs(deep)
  s2.sync_cold_after_reconcile(deep, @engine.StableId::invalid())
  s2.layout(100.0, 100.0, shaper)
  let mut raised = false
  let _ = s2.encode_ext(
    100.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.host_cap_all,
  ) catch {
    _ => {
      raised = true
      (FixedArray::make(0, b'\x00'), FixedArray::make(0, b'\x00'), 0U)
    }
  }
  assert_true(raised)
  let flat = @engine.FrameArena::new()
  build(flat, false)
  s2.reconcile_with_springs(flat)
  s2.sync_cold_after_reconcile(flat, @engine.StableId::invalid())
  s2.layout(200.0, 200.0, shaper)
  let _ = s2.encode(200.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0))
  s2.on_submit_result_presented(Accepted, 200.0, 200.0)
  let c2 = s2.find_unique_by_key(3UL)
  assert_eq(s2.negotiated_caps(), 0U)
  assert_eq(s2.hit_test_accepted_ext(2.0, 2.0, require_action=true), c2)
}

///|
test "p211_review_validator_mixed_error_precedence_viewport_and_version" {
  // Combined malformed strict viewport (0x80000000) + unsupported NBEX version 2:
  // Per frozen spec §2.3 (Legacy Base P1a -> Sidecar Header P1b -> Strict Base P1.5 -> Entries P2),
  // sidecar version MUST be checked before strict viewport, yielding UnsupportedVersion
  // (matching C NB_SUBMIT_UNSUPPORTED_FEATURE).
  let enc = @engine.PacketEncoder::new(
    1U,
    100,
    100,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  enc.push_clip(0, 0, 100, 100)
  enc.pop_clip()
  let bad_base = enc.finish()
  // Patch viewport_w_px (offset 16..19) to 0x80000000
  bad_base[16] = b'\x00'
  bad_base[17] = b'\x00'
  bad_base[18] = b'\x00'
  bad_base[19] = b'\x80'

  let sc = @engine.SidecarEncoder::new(1U, 0U)
  sc.push_rounded_clip(0U, 0.0, 0.0, 100.0, 100.0, 8.0, 8.0, 8.0, 8.0)
  let bad_sc = sc.finish()
  // Patch sidecar version (offset 4..5) to 2
  bad_sc[4] = b'\x02'
  bad_sc[5] = b'\x00'

  let mut saw_unsup_ver = false
  try {
    let _ = @engine.decode_sidecar_ext(bad_base, bad_sc, @engine.host_cap_all)
    fail("expected UnsupportedVersion")
  } catch {
    @engine.SidecarDecodeError::UnsupportedVersion(2U) => saw_unsup_ver = true
    _ =>
      fail(
        "expected UnsupportedVersion(2) precedence over strict viewport per §2.3",
      )
  }
  assert_true(saw_unsup_ver)
}
