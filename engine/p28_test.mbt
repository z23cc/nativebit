///|
test "p28: pure place() preferred side, flip, cross-axis clamp, and max_main/max_cross" {
  let vp = @nb.Rect::new(0.0, 0.0, 400.0, 300.0)

  // 1. Preferred BottomStart fits cleanly
  let a1 = @nb.Rect::new(40.0, 50.0, 80.0, 30.0)
  let r1 = @engine.place(
    a1,
    120.0,
    80.0,
    vp,
    BottomStart,
    gap_pt=4.0,
    margin_pt=8.0,
  )
  assert_false(r1.flipped)
  assert_eq(r1.max_main, -1.0)
  assert_eq(r1.max_cross, -1.0)
  assert_eq(r1.rect, @nb.Rect::new(40.0, 84.0, 120.0, 80.0))

  // 2. Near bottom edge -> flips to TopStart because space above > space below
  let a2 = @nb.Rect::new(320.0, 250.0, 60.0, 30.0)
  let r2 = @engine.place(
    a2,
    120.0,
    80.0,
    vp,
    BottomStart,
    gap_pt=4.0,
    margin_pt=8.0,
  )
  assert_true(r2.flipped)
  assert_eq(r2.max_main, -1.0)
  // Cross-axis clamped inside [8, 400-8-120=272]; flipped above: 250 - 4 - 80 = 166
  assert_eq(r2.rect, @nb.Rect::new(272.0, 166.0, 120.0, 80.0))

  // 3. Oversized on both axes -> reports max_main & max_cross and clamps inside viewport
  let a3 = @nb.Rect::new(100.0, 140.0, 50.0, 20.0)
  let r3 = @engine.place(
    a3,
    500.0,
    400.0,
    vp,
    BottomStart,
    gap_pt=4.0,
    margin_pt=8.0,
  )
  assert_true(r3.max_main >= 0.0)
  assert_true(r3.max_cross >= 0.0)
  assert_true(r3.rect.x >= 8.0 && r3.rect.x + r3.rect.w <= 392.0)
  assert_true(r3.rect.y >= 8.0 && r3.rect.y + r3.rect.h <= 292.0)

  // 4. RightStart near right edge flips to LeftStart
  let a4 = @nb.Rect::new(340.0, 100.0, 40.0, 30.0)
  let r4 = @engine.place(
    a4,
    100.0,
    60.0,
    vp,
    RightStart,
    gap_pt=6.0,
    margin_pt=8.0,
  )
  assert_true(r4.flipped)
  assert_eq(r4.rect, @nb.Rect::new(234.0, 100.0, 100.0, 60.0))

  // 5. Center & ViewportOffset clamp inside viewport margins
  let rc = @engine.place(vp, 100.0, 60.0, vp, Center, margin_pt=8.0)
  assert_eq(rc.rect, @nb.Rect::new(150.0, 120.0, 100.0, 60.0))
  let ro = @engine.place(
    vp,
    100.0,
    60.0,
    vp,
    ViewportOffset(999.0, -50.0),
    margin_pt=8.0,
  )
  assert_eq(ro.rect, @nb.Rect::new(292.0, 8.0, 100.0, 60.0))

  // 6. Off-screen anchor (y=-600) MUST still clamp oversized popover strictly inside viewport!
  let a_off = @nb.Rect::new(10.0, -600.0, 30.0, 20.0)
  let r_off = @engine.place(
    a_off,
    80.0,
    500.0,
    vp,
    BottomStart,
    gap_pt=4.0,
    margin_pt=8.0,
  )
  assert_true(r_off.max_main >= 0.0)
  assert_true(r_off.rect.y >= 8.0)
  assert_true(r_off.rect.y + r_off.rect.h <= 292.0)
  assert_eq(r_off.rect.h, 284.0)
}

///|
test "p28: encode_vl_anchor / decode_vl_anchor Sterbenz bitwise exactness & row_h change" {
  // Flagship 100k-row VirtualList sy = 1_999_000.1 @ row_h = 20.0
  let sy0 : Double = 1_999_000.1
  let h0 : Double = 20.0
  let (fr0, off0) = @engine.encode_vl_anchor(sy0, h0)
  assert_eq(fr0, 99950)
  let rt0 = @engine.decode_vl_anchor(
    fr0,
    off0.reinterpret_as_uint64(),
    h0.reinterpret_as_uint64(),
    h0,
  )
  assert_eq(rt0.reinterpret_as_uint64(), sy0.reinterpret_as_uint64())

  // Non-power-of-two row heights across large Double offsets
  let heights : Array[Double] = [20.0, 17.3, 22.75, 0.1, 1.0 / 3.0]
  let offsets : Array[Double] = [
    0.0, 0.05, 19.999, 12345.6789, 1_999_000.1, 2_499_999.75,
  ]
  for h in heights {
    for sy in offsets {
      let (fr, off) = @engine.encode_vl_anchor(sy, h)
      let dec = @engine.decode_vl_anchor(
        fr,
        off.reinterpret_as_uint64(),
        h.reinterpret_as_uint64(),
        h,
      )
      assert_eq(dec.reinterpret_as_uint64(), sy.reinterpret_as_uint64())
    }
  }

  // Changing row_h (e.g. font size zoom 20 -> 30) keeps first_row anchored and scales offset
  let (fr_z, off_z) = @engine.encode_vl_anchor(2010.0, 20.0) // row 100, off 10 (50% of row)
  assert_eq(fr_z, 100)
  let dec_z = @engine.decode_vl_anchor(
    fr_z,
    off_z.reinterpret_as_uint64(),
    20.0.reinterpret_as_uint64(),
    30.0,
  )
  assert_eq(dec_z, 3015.0) // 100 * 30 + 15
}

///|
test "p28: audit #5 OverlayPenetration dual-path Hard & duplicate key Warn" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()

  // Stack root -> main (child 0, btn key=10) + Open modal (child 1, key=20, btn key=21)
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    -1,
    -1,
  )
  arena.set_layer_stack_root(root)
  let main_box = arena.push_box(
    root,
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    main_box,
    10UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
    None,
    0,
    0,
    control_flags=@engine.ctrl_focusable,
  )
  let modal = arena.push_box(
    root,
    20UL,
    @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(120.0)),
    None,
    -1,
    -1,
  )
  arena.set_overlay_layer(
    modal,
    @engine.layer_flag_modal,
    0UL,
    @engine.AnchorSpec::centered(),
  )
  arena.set_focus_scope(modal, @engine.scope_trap | @engine.scope_autofocus)
  let _ = arena.push_box(
    modal,
    21UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(30.0)),
    None,
    0,
    1,
    control_flags=@engine.ctrl_focusable,
  )
  arena.set_root(root)

  let pf = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf)
  scene.layout_layer_stack(400.0, 300.0, shaper)
  let _ = scene.place_overlay_layers(400.0, 300.0, shaper)
  let _ = scene.settle_focus_scopes(400.0, 300.0)
  let pkt = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)

  // Before republish_layer_hits: main's nodes leaked into accepted_hits -> audit #5 MUST fail Hard!
  let leak_rep = @engine.audit_scene(scene, pkt)
  assert_true(leak_rep.overlay_status is Hard)
  assert_true(leak_rep.hard_count() >= 1)

  // After republish_layer_hits: only modal layer is in accepted_hits -> audit #5 MUST Pass!
  scene.republish_layer_hits(400.0, 300.0)
  let clean_rep = @engine.audit_scene(scene, pkt)
  assert_eq(clean_rep.stale, false)
  assert_true(clean_rep.overlay_status is Pass)
  assert_eq(clean_rep.hard_count(), 0)
  assert_eq(clean_rep.warn_count(), 0)

  // Duplicate non-zero key -> find_unique_by_key returns invalid & audit emits Warn
  arena.clear()
  let r2 = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(400.0)).with_h(Pt(300.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    r2,
    777UL,
    @engine.LayoutStyle::default().with_w(Pt(50.0)).with_h(Pt(30.0)),
    None,
    -1,
    -1,
  )
  let _ = arena.push_box(
    r2,
    777UL,
    @engine.LayoutStyle::default().with_w(Pt(50.0)).with_h(Pt(30.0)),
    None,
    -1,
    -1,
  )
  arena.set_root(r2)
  let pf2 = scene.focused_id()
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, pf2)
  assert_eq(scene.duplicate_key_count(), 1)
  assert_false(scene.find_unique_by_key(777UL).is_present())
  scene.layout(400.0, 300.0, shaper)
  let pkt2 = scene.encode(400.0, 300.0, 1.0, @nb.Color::rgb(0, 0, 0))
  scene.on_submit_result(Accepted, 400.0, 300.0)
  let dup_rep = @engine.audit_scene(scene, pkt2)
  assert_true(dup_rep.warn_count() >= 1)
}
