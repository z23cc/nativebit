///|
fn direct_ext_scene() -> (@engine.Scene, @engine.StableId, @engine.StableId) {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, {
    ..@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(200.0)),
    direction: Column,
    overflow: Clip,
  })
  ignore(scene.set_root_node(root))
  let card = scene.create_box(
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(30, 60, 90), },
  )
  ignore(scene.replace_children(root, [card]))
  (scene, root, card)
}

///|
fn direct_ext_frame(
  scene : @engine.Scene,
  now_ns : UInt64,
  res : @engine.SubmitResult,
  caps~ : UInt32 = @engine.host_cap_all,
) -> Unit raise @engine.PacketError {
  let shaper = @engine.DeterministicMetricsShaper::new()
  scene.prune_direct_ext()
  if scene.needs_layout() {
    scene.layout(300.0, 200.0, shaper)
    scene.clear_dirty(@engine.dirty_layout)
  }
  scene.sync_spring_targets(now_ns)
  ignore(scene.evaluate_springs_and_xforms(now_ns))
  if scene.needs_ext_encode() {
    let _ = scene.encode_ext(300.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0), caps)
  } else {
    let _ = scene.encode(300.0, 200.0, 1.0, @nb.Color::rgb(0, 0, 0))
  }
  if res is Accepted {
    scene.on_submit_result_presented(res, 300.0, 200.0)
  } else {
    scene.on_submit_result(res, 300.0, 200.0)
    scene.discard_presented_on_refusal(res)
  }
  if res is Accepted {
    scene.clear_dirty(@engine.dirty_view)
  }
}

///|
test "direct_ext: transform and deltas set/clear return values, dirty flags, and presented hover" {
  let (scene, _root, card) = direct_ext_scene()
  let bad = @engine.StableId::invalid()
  let id_xform = @engine.TransformStyle::default()
  let shift_x : @engine.TransformStyle = { ..id_xform, translate_x_pt: 25.0, }
  let hover_delta : @engine.TransformDelta = {
    mask: @engine.StateMask::hover(),
    patch: @engine.TransformPatch::new().translate(25.0, 10.0),
  }

  // Invalid id and no-op clear return false without setting dirty flags.
  direct_ext_frame(scene, 1_000_000UL, Accepted)
  assert_eq(scene.dirty_flags(), 0U)
  assert_false(scene.set_node_transform(bad, shift_x, []))
  assert_false(scene.set_node_transform(card, id_xform, []))
  assert_eq(scene.dirty_flags(), 0U)

  // Non-identity transform marks paint + hit, never layout.
  assert_true(scene.set_node_transform(card, shift_x, [hover_delta]))
  let flags = scene.dirty_flags()
  assert_true((flags & @engine.dirty_paint) != 0U)
  assert_true((flags & @engine.dirty_hit) != 0U)
  assert_eq(flags & @engine.dirty_layout, 0U)

  // Accepted frame commits presented_rect with translate_x = 25.
  direct_ext_frame(scene, 2_000_000UL, Accepted)
  let r0 = scene.presented_rect(card).unwrap()
  assert_true((r0.x - 25.0).abs() < 0.01)
  assert_true(r0.y.abs() < 0.01)

  // Hovering at presented rect applies the hover TransformDelta (+10y).
  ignore(scene.apply_pointer_ext(0U, Move, 40.0, 15.0))
  assert_eq(scene.hovered_id(), card)
  direct_ext_frame(scene, 3_000_000UL, Accepted)
  let r1 = scene.presented_rect(card).unwrap()
  assert_true((r1.x - 25.0).abs() < 0.01)
  assert_true((r1.y - 10.0).abs() < 0.01)

  // Identity base with non-empty delta stays installed (returns true).
  assert_true(scene.set_node_transform(card, id_xform, [hover_delta]))
  // Clearing both returns true once, then false on repeat.
  assert_true(scene.set_node_transform(card, id_xform, []))
  assert_false(scene.set_node_transform(card, id_xform, []))
  direct_ext_frame(scene, 4_000_000UL, Accepted)
  let r2 = scene.presented_rect(card).unwrap()
  assert_true(r2.x.abs() < 0.01)
  assert_true(r2.y.abs() < 0.01)
}

///|
test "direct_ext: springs dedup last-wins, dirty_paint only, and settle_presented_after_base on refusal vs accept" {
  let (scene, _root, card) = direct_ext_scene()
  direct_ext_frame(scene, 1_000_000_000UL, Accepted)
  assert_eq(scene.dirty_flags(), 0U)

  // Invalid id and clearing absent specs return false.
  assert_false(
    scene.set_node_springs(@engine.StableId::invalid(), [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_false(scene.set_node_springs(card, []))
  assert_eq(scene.dirty_flags(), 0U)

  // Duplicate specs for TranslateX dedup with last-wins; marks dirty_paint only.
  // Verify last-wins: [gentle, snappy] must move farther in 16ms than [snappy, gentle].
  let (s_slow, _, c_slow) = direct_ext_scene()
  assert_true(
    s_slow.set_node_springs(c_slow, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::gentle()),
    ]),
  )
  direct_ext_frame(s_slow, 1_000_000_000UL, Accepted)
  assert_true(
    s_slow.set_node_transform(
      c_slow,
      { ..@engine.TransformStyle::default(), translate_x_pt: 100.0, },
      [],
    ),
  )
  direct_ext_frame(s_slow, 1_008_000_000UL, Accepted)
  direct_ext_frame(s_slow, 1_024_000_000UL, Accepted)
  let x_slow = s_slow.presented_rect(c_slow).unwrap().x

  assert_true(
    scene.set_node_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::gentle()),
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_true((scene.dirty_flags() & @engine.dirty_paint) != 0U)
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)
  assert_eq(scene.dirty_flags() & @engine.dirty_hit, 0U)

  // Seed initial baseline at x=0, then retarget to x=100 so a spring starts.
  direct_ext_frame(scene, 1_000_000_000UL, Accepted)
  assert_false(scene.has_active_springs())
  assert_true(
    scene.set_node_transform(
      card,
      { ..@engine.TransformStyle::default(), translate_x_pt: 100.0, },
      [],
    ),
  )
  direct_ext_frame(scene, 1_008_000_000UL, Accepted)
  assert_true(scene.has_active_springs())
  direct_ext_frame(scene, 1_024_000_000UL, Accepted)
  let x_accepted = scene.presented_rect(card).unwrap().x
  assert_true(x_accepted > x_slow + 1.0 && x_accepted < 99.0)

  // Advance 5s so spring reaches terminal candidate, but answer Retry -> must NOT commit or clear springs.
  direct_ext_frame(scene, 6_008_000_000UL, Retry)
  assert_true(scene.has_active_springs())
  assert_true((scene.presented_rect(card).unwrap().x - x_accepted).abs() < 0.01)

  // Same for NeedFull: candidates dropped, still active.
  direct_ext_frame(scene, 6_016_000_000UL, NeedFull)
  assert_true(scene.has_active_springs())
  assert_true((scene.presented_rect(card).unwrap().x - x_accepted).abs() < 0.01)

  // Accepted settles the terminal candidate to 100.0 and retires the spring.
  direct_ext_frame(scene, 6_024_000_000UL, Accepted)
  assert_false(scene.has_active_springs())
  assert_true((scene.presented_rect(card).unwrap().x - 100.0).abs() < 0.01)

  // Clearing springs returns true once, then false.
  assert_true(scene.set_node_springs(card, []))
  assert_false(scene.set_node_springs(card, []))
}

///|
test "direct_ext: icon and surface set/clear, dirty flags, and ext_node_count dedup across rounded + icon + surface" {
  let (scene, root, card) = direct_ext_scene()
  let extra_a = scene.create_box(
    3UL,
    @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
  )
  let extra_b = scene.create_box(
    4UL,
    @engine.LayoutStyle::default().with_w(Pt(20.0)).with_h(Pt(20.0)),
  )
  ignore(scene.replace_children(root, [card, extra_a, extra_b]))
  direct_ext_frame(scene, 1_000_000UL, Accepted)
  assert_eq(scene.ext_node_count(), 0)
  assert_false(scene.needs_ext_encode())

  let bad = @engine.StableId::invalid()
  let icon_src = @engine.IconSource::SfSymbol("star.fill", 16.0, 1)
  let sref : @engine.SurfaceRef = { id: 42U, gen: 1U, }
  let surf : @engine.SurfaceSpec = {
    surface: sref,
    fit: TopLeft1to1,
    straight_alpha: false,
  }

  // Invalid id / absent clear return false.
  assert_false(
    scene.set_node_icon(bad, Some((icon_src, @nb.Color::rgb(255, 0, 0)))),
  )
  assert_false(scene.set_node_icon(card, None))
  assert_false(scene.set_node_surface(bad, Some(surf)))
  assert_false(scene.set_node_surface(card, None))
  assert_eq(scene.dirty_flags(), 0U)

  // Set icon on card -> count = 1, dirty_paint only.
  assert_true(
    scene.set_node_icon(card, Some((icon_src, @nb.Color::rgb(255, 200, 0)))),
  )
  assert_eq(scene.ext_node_count(), 1)
  assert_true(scene.needs_ext_encode())
  assert_eq(scene.active_icon_sources().length(), 1)
  assert_true((scene.dirty_flags() & @engine.dirty_paint) != 0U)
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)

  // Add surface AND rounded clip on the SAME card -> still deduped to 1!
  assert_true(scene.set_node_surface(card, Some(surf)))
  assert_eq(scene.ext_node_count(), 1)
  assert_eq(scene.active_surface_refs().length(), 1)
  assert_true(scene.set_control_flags(card, @engine.ctrl_clip_rounded))
  scene.prune_direct_ext()
  assert_eq(scene.ext_node_count(), 1)

  // Distinct nodes count separately: card (all 3) + extra_a (rounded) + extra_b (surface) = 3.
  assert_true(scene.set_control_flags(extra_a, @engine.ctrl_clip_rounded))
  assert_true(scene.set_node_surface(extra_b, Some(surf)))
  scene.prune_direct_ext()
  assert_eq(scene.ext_node_count(), 3)

  // Remove icon and surface on card while rounded clip stays -> card still counted (total 3).
  assert_true(scene.set_node_icon(card, None))
  assert_false(scene.set_node_icon(card, None))
  assert_eq(scene.active_icon_sources().length(), 0)
  assert_eq(scene.ext_node_count(), 3)
  assert_true(scene.set_node_surface(card, None))
  assert_false(scene.set_node_surface(card, None))
  assert_eq(scene.ext_node_count(), 3)

  // Clearing rounded clips + remaining surface returns count to 0.
  assert_true(scene.set_control_flags(card, @engine.ctrl_none))
  assert_true(scene.set_control_flags(extra_a, @engine.ctrl_none))
  assert_true(scene.set_node_surface(extra_b, None))
  scene.prune_direct_ext()
  assert_eq(scene.ext_node_count(), 0)
  assert_false(scene.needs_ext_encode())
}

///|
test "direct_ext: slot reuse with prune_direct_ext drops stale gen entries without aliasing new node" {
  let (scene, root, old_card) = direct_ext_scene()
  let icon_src = @engine.IconSource::RawR8(99UL)
  let sref : @engine.SurfaceRef = { id: 7U, gen: 1U, }
  let surf : @engine.SurfaceSpec = {
    surface: sref,
    fit: TopLeft1to1,
    straight_alpha: false,
  }
  assert_true(
    scene.set_node_transform(
      old_card,
      { ..@engine.TransformStyle::default(), translate_x_pt: 50.0, },
      [
        {
          mask: @engine.StateMask::hover(),
          patch: @engine.TransformPatch::new().translate(50.0, 20.0),
        },
      ],
    ),
  )
  assert_true(
    scene.set_node_springs(old_card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_true(
    scene.set_node_icon(old_card, Some((icon_src, @nb.Color::rgb(255, 0, 0)))),
  )
  assert_true(scene.set_node_surface(old_card, Some(surf)))
  assert_true(scene.set_control_flags(old_card, @engine.ctrl_clip_rounded))
  direct_ext_frame(scene, 1_000_000_000UL, Accepted)
  // Trigger active spring on old_card.
  assert_true(
    scene.set_node_transform(
      old_card,
      { ..@engine.TransformStyle::default(), translate_x_pt: 120.0, },
      [],
    ),
  )
  direct_ext_frame(scene, 1_008_000_000UL, Accepted)
  assert_true(scene.has_active_springs())
  assert_eq(scene.ext_node_count(), 1)

  // Free old_card and immediately reuse its slot with a fresh node.
  assert_true(scene.replace_children(root, []))
  assert_false(scene.is_valid(old_card))
  let new_card = scene.create_box(
    200UL,
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 128, 0), },
  )
  assert_eq(new_card.idx, old_card.idx)
  assert_true(new_card.gen != old_card.gen)
  assert_true(scene.replace_children(root, [new_card]))

  // Prune drops every stale-gen entry and recounts ext_node_count to 0.
  scene.prune_direct_ext()
  assert_eq(scene.ext_node_count(), 0)
  assert_eq(scene.active_icon_sources().length(), 0)
  assert_eq(scene.active_surface_refs().length(), 0)
  assert_false(scene.has_active_springs())

  // Frame settles with new_card unaliased: presented_rect equals logical abs_rect (x=0, y=0).
  direct_ext_frame(scene, 1_016_000_000UL, Accepted)
  assert_false(scene.needs_ext_encode())
  let abs_r = scene.abs_rect(new_card).unwrap()
  let pres_r = scene.presented_rect(new_card).unwrap()
  assert_eq(pres_r, abs_r)
  assert_true(pres_r.x.abs() < 0.01 && pres_r.y.abs() < 0.01)
  // Hovering new_card must NOT inherit old_card's TransformDelta.
  ignore(scene.apply_pointer_ext(0U, Move, 20.0, 20.0))
  direct_ext_frame(scene, 1_024_000_000UL, Accepted)
  assert_eq(scene.presented_rect(new_card).unwrap(), abs_r)
}
