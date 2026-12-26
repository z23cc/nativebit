///|
fn cull_fixed(w : Float, h : Float) -> LayoutStyle {
  { ..LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)), flex_shrink: 0.0, }
}

///|
fn cull_fill() -> PaintStyle {
  { ..PaintStyle::default(), bg: @nb.Color::rgb(10, 20, 30), }
}

///|
fn cull_read_all(scene : Scene) -> DecodedPacket raise {
  let clear = @nb.Color::transparent()
  let plain = decode_packet(scene.encode(64.0, 64.0, 1.0, clear))
  let presented = decode_packet(scene.encode_presented(64.0, 64.0, 1.0, clear))
  let (base, _, _) = scene.encode_ext(64.0, 64.0, 1.0, clear, 0U)
  let ext = decode_packet(base)
  for frame in [presented, ext] {
    assert_eq(frame.cmds, plain.cmds)
    assert_eq(frame.quads, plain.quads)
  }
  plain
}

///|
fn cull_shapes(frame : DecodedPacket) -> Array[DecodedCmd] {
  frame.cmds.filter(fn(cmd) { cmd is DrawShape(_, _, _, _, _, _, _, _) })
}

///|
test "ADR-3: an offscreen box casts a shadow into the clip" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let child = scene.create_box(
    2UL,
    { ..cull_fixed(8.0, 8.0), margin_t: 76.0, },
    paint={
      ..PaintStyle::default(),
      shadows: [
        Shadow::new(@nb.Color::rgb(100, 20, 30), blur_pt=3.0, offset_y_pt=-5.0),
      ],
    },
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, child))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  assert_eq(scene.layout_rect(child).unwrap().y, 76.0)
  assert_true(scene.children_y_sorted[root.idx])
  let quads = cull_read_all(scene).quads
  assert_eq(quads.length(), 1)
  assert_eq(quads[0].y, 76.0)
  assert_eq(quads[0].shadow, @nb.Color::rgb(100, 20, 30))
}

///|
test "ADR-3: hover shadow and focus-visible outline extend reach on activation" {
  let color = @nb.Color::rgb(100, 20, 30)
  for
    (mask, paint_patch) in [
      (
        StateMask::hover(),
        patch().shadows([Shadow::new(color, blur_pt=3.0, offset_y_pt=-5.0)]),
      ),
      (StateMask::focus_visible(), patch().outline(4.0, color, offset_pt=10.0)),
    ] {
    let scene = Scene::new()
    let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
    let child = scene.create_box(2UL, {
      ..cull_fixed(8.0, 8.0),
      margin_t: 76.0,
    })
    assert_true(scene.set_root_node(root))
    assert_true(scene.append_child(root, child))
    assert_true(scene.set_style_deltas(child, [{ mask, patch: paint_patch, }]))
    scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
    assert_eq(scene.layout_rect(child).unwrap().y, 76.0)
    assert_eq(scene.cull_reach_pt, 0.0)
    assert_eq(cull_read_all(scene).quads.length(), 0)

    // Drive state resolution directly because the unpainted box is outside the hit viewport.
    if mask == StateMask::hover() {
      scene.hovered_chain = [child]
    } else {
      scene.focused_node = child
      scene.focus_visible = true
    }
    assert_true(scene.sync_slot_state_and_resolve(child.idx))
    assert_eq(scene.state_masks[child.idx], mask.0)
    assert_true(scene.cull_reach_pt >= 14.0)
    let quads = cull_read_all(scene).quads
    assert_eq(quads.length(), 1)
    if mask == StateMask::hover() {
      assert_eq(quads[0].shadow, color)
    } else {
      assert_eq(quads[0].border, color)
      assert_eq(quads[0].y, 62.0)
    }
  }
}

///|
test "ADR-3: offscreen overflow-visible parent still emits its visible child" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let parent = scene.create_box(2UL, cull_fixed(8.0, 8.0), paint={
    ..PaintStyle::default(),
    bg: @nb.Color::rgb(90, 80, 70),
  })
  let leaf = scene.create_box(
    3UL,
    { ..cull_fixed(8.0, 8.0), margin_t: 40.0, },
    paint=cull_fill(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, parent))
  assert_true(scene.append_child(parent, leaf))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  let parent_rect = scene.layout_rect(parent).unwrap()
  scene.set_layout_rect(parent, { ..parent_rect, y: -20.0, })
  assert_true(parent_rect.h < 20.0)
  let quads = cull_read_all(scene).quads
  assert_eq(quads.length(), 1)
  assert_eq(quads[0].fill, cull_fill().bg)
  assert_eq(quads[0].y, 20.0)
}

///|
test "ADR-3: a second offscreen sibling moves into the clip with a transform" {
  for animated in [false, true] {
    let scene = Scene::new()
    let arena = FrameArena::new()
    let root = arena.push_box(-1, 1UL, cull_fixed(64.0, 64.0), None, -1, -1)
    let _ = arena.push_box(
      root,
      2UL,
      { ..cull_fixed(8.0, 8.0), margin_t: 80.0, },
      Some(cull_fill()),
      -1,
      -1,
    )
    let moving = arena.push_box(
      root,
      3UL,
      cull_fixed(8.0, 8.0),
      Some(cull_fill()),
      -1,
      -1,
    )
    if animated {
      arena.set_springs(moving, [
        SpringSpec::new(
          TranslateY,
          SpringConfig::gentle(),
          initial=Scalar(-80.0),
        ),
      ])
    } else {
      arena.set_transform(
        moving,
        { ..TransformStyle::default(), translate_y_pt: -80.0, },
        [],
      )
    }
    arena.set_root(root)
    scene.reconcile_with_springs(arena)
    scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
    assert_true(scene.cull_layout_ordered)
    assert_true(scene.children_y_sorted[scene.root_id().idx])
    let children = scene.children_ids(scene.root_id())
    assert_eq(scene.layout_rect(children[0]).unwrap().y, 80.0)
    assert_eq(scene.layout_rect(children[1]).unwrap().y, 88.0)
    scene.sync_spring_targets(0UL)
    assert_eq(scene.active_spring_count(), if animated { 1 } else { 0 })
    ignore(scene.evaluate_springs_and_xforms(0UL))
    assert_true(scene.needs_presented_encode())

    let clear = @nb.Color::transparent()
    assert_eq(
      decode_packet(scene.encode(64.0, 64.0, 1.0, clear)).quads.length(),
      0,
    )
    let (ext, _, _) = scene.encode_ext(64.0, 64.0, 1.0, clear, 0U)
    let presented = scene.encode_presented(64.0, 64.0, 1.0, clear)
    for packet in [ext, presented] {
      let quads = decode_packet(packet).quads
      assert_eq(quads.length(), 1)
      assert_eq(quads[0].fill, cull_fill().bg)
      assert_eq(quads[0].y, 8.0)
    }
  }
}

///|
test "ADR-3: gutter line numbers use the next sibling's visible anchor" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let gutter = scene.create_text(
    2UL,
    cull_fixed(24.0, 16.0),
    "1",
    TextStyle::default(),
  )
  let source = scene.create_text(
    3UL,
    cull_fixed(32.0, 16.0),
    "X",
    TextStyle::default(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, gutter))
  assert_true(scene.append_child(root, source))
  assert_true(scene.set_control_flags(gutter, ctrl_text_line_numbers))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  scene.set_layout_rect(gutter, {
    ..scene.layout_rect(gutter).unwrap(),
    x: 160.0,
  })
  scene.set_layout_rect(source, {
    ..scene.layout_rect(source).unwrap(),
    x: 32.0,
  })
  let gutter_shape = scene.shaped_paragraph(gutter).unwrap().shape_id
  let source_shape = scene.shaped_paragraph(source).unwrap().shape_id
  let shapes = cull_shapes(cull_read_all(scene))
  assert_true(
    shapes
    is [
      DrawShape(id, 0U, 1U, x, y, _, _, _),
      DrawShape(src, 0U, 1U, 32.0, 16.0, _, _, _),
    ] &&
    id == gutter_shape &&
    src == source_shape &&
    y > 15.0 &&
    y < 17.0 &&
    x > 0.0 &&
    x < 24.0,
  )
}

///|
test "ADR-3: ink escapes a flex-shrunk text rect from the padded anchor" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 2.0))
  let text = scene.create_text(
    2UL,
    { ..cull_fixed(64.0, 40.0), flex_shrink: 1.0, pad_t: 12.0, },
    "X",
    { ..TextStyle::default(), font_size_pt: 28.0, },
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  let rect = scene.layout_rect(text).unwrap()
  assert_eq(rect.h, 2.0)
  scene.set_layout_rect(text, { ..rect, y: -40.0, })
  let shaped = scene.shaped_paragraph(text).unwrap()
  assert_true(
    shaped.lines[0].baseline_y_pt + shaped.lines[0].ink_bottom_pt > 28.0,
  )
  assert_true(shaped_ink_reach_pt(shaped) + rect.h + 3.0 < 40.0)
  assert_true(
    cull_shapes(cull_read_all(scene))
    is [DrawShape(id, 0U, 1U, 0.0, -28.0, _, _, _)] &&
    id == shaped.shape_id,
  )
}

///|
test "ADR-3: changing text inside a relayout boundary refreshes ink reach" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let text = scene.create_text(
    2UL,
    { ..cull_fixed(64.0, 4.0), margin_t: -50.0, },
    "A",
    TextStyle::default(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(64.0, 64.0, shaper)
  scene.clear_dirty(dirty_layout)
  let original_rect = scene.layout_rect(text).unwrap()
  let original_shape = scene.shaped_paragraph(text).unwrap()
  let original_reach = scene.cull_reach_pt
  let passes = scene.layout_count()
  assert_eq(original_rect.y, -50.0)
  assert_true(original_rect.y + original_rect.h + original_reach + 3.0 < 0.0)
  assert_eq(cull_shapes(cull_read_all(scene)), [])

  assert_true(scene.set_text(text, "A\nB\nC\nD\nE"))
  assert_eq(scene.dirty_flags() & dirty_layout, 0U)
  scene.layout(64.0, 64.0, shaper)
  assert_eq(scene.layout_count(), passes)
  let updated_rect = scene.layout_rect(text).unwrap()
  assert_eq(
    (updated_rect.y, updated_rect.h),
    (original_rect.y, original_rect.h),
  )
  let updated_shape = scene.shaped_paragraph(text).unwrap()
  assert_true(updated_shape.shape_id != original_shape.shape_id)
  assert_true(scene.cull_reach_pt > original_reach)
  let shapes = cull_shapes(cull_read_all(scene))
  assert_true(shapes.length() > 0)
  for shape in shapes {
    assert_true(
      shape is DrawShape(id, line, 1U, _, _, _, _, _) &&
      id == updated_shape.shape_id &&
      line >= 2U,
    )
  }
}

///|
test "ADR-3: negative margins can place later siblings higher" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let first = scene.create_box(
    2UL,
    { ..cull_fixed(8.0, 8.0), margin_t: 80.0, },
    paint=cull_fill(),
  )
  let second = scene.create_box(
    3UL,
    { ..cull_fixed(8.0, 8.0), margin_t: -80.0, },
    paint=cull_fill(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, first))
  assert_true(scene.append_child(root, second))
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(64.0, 64.0, shaper)
  assert_eq(scene.layout_rect(first).unwrap().y, 80.0)
  assert_eq(scene.layout_rect(second).unwrap().y, 8.0)
  assert_false(scene.cull_layout_ordered)
  assert_false(scene.children_y_sorted[root.idx])
  let quads = cull_read_all(scene).quads
  assert_eq(quads.length(), 1)
  assert_eq(quads[0].y, 8.0)

  assert_true(scene.set_layout(second, cull_fixed(8.0, 8.0)))
  scene.layout(64.0, 64.0, shaper)
  assert_true(scene.children_y_sorted[root.idx])
  assert_false(scene.cull_layout_ordered)
}

///|
test "ADR-3: a negative margin can draw above a sorted offscreen branch" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let spacer = scene.create_box(2UL, cull_fixed(8.0, 80.0))
  let branch = scene.create_box(3UL, cull_fixed(8.0, 8.0))
  let leaf = scene.create_box(
    4UL,
    { ..cull_fixed(8.0, 8.0), margin_t: -72.0, },
    paint=cull_fill(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, spacer))
  assert_true(scene.append_child(root, branch))
  assert_true(scene.append_child(branch, leaf))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  assert_eq(scene.layout_rect(branch).unwrap().y, 80.0)
  assert_eq(scene.layout_rect(leaf).unwrap().y, -72.0)
  assert_true(scene.children_y_sorted[root.idx])
  assert_false(scene.cull_layout_ordered)
  let quads = cull_read_all(scene).quads
  assert_eq(quads.length(), 1)
  assert_eq(quads[0].y, 8.0)
}

///|
test "ADR-3: negative gap retires sibling stopping even with sorted actual tops" {
  let scene = Scene::new()
  let layout = cull_fixed(64.0, 64.0)
  let root = scene.create_box(1UL, layout)
  assert_true(scene.set_root_node(root))
  assert_true(
    scene.append_child(root, scene.create_box(2UL, cull_fixed(8.0, 8.0))),
  )
  assert_true(
    scene.append_child(root, scene.create_box(3UL, cull_fixed(8.0, 8.0))),
  )
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(64.0, 64.0, shaper)
  assert_true(scene.cull_layout_ordered)
  assert_true(scene.set_layout(root, { ..layout, gap: -4.0, }))
  scene.layout(64.0, 64.0, shaper)
  assert_true(scene.children_y_sorted[root.idx])
  assert_false(scene.cull_layout_ordered)
  assert_true(scene.set_layout(root, layout))
  scene.layout(64.0, 64.0, shaper)
  assert_false(scene.cull_layout_ordered)
}

///|
test "ADR-3: a manual rect write clears cached sibling ordering" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let first = scene.create_box(
    2UL,
    { ..cull_fixed(8.0, 8.0), margin_t: 80.0, },
    paint=cull_fill(),
  )
  let second = scene.create_box(3UL, cull_fixed(8.0, 8.0), paint=cull_fill())
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, first))
  assert_true(scene.append_child(root, second))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  assert_eq(scene.layout_rect(first).unwrap().y, 80.0)
  let rect = scene.layout_rect(second).unwrap()
  assert_eq(rect.y, 88.0)
  assert_true(scene.children_y_sorted[root.idx])
  assert_eq(cull_read_all(scene).quads.length(), 0)
  scene.set_layout_rect(second, { ..rect, y: 8.0, })
  assert_false(scene.children_y_sorted[root.idx])
  assert_true(scene.cull_layout_ordered)
  let quads = cull_read_all(scene).quads
  assert_eq(quads.length(), 1)
  assert_eq(quads[0].y, 8.0)
}

///|
test "ADR-3: the spring candidate shadow can reach farther than logical paint" {
  let scene = Scene::new()
  let arena = FrameArena::new()
  let root = arena.push_box(-1, 1UL, cull_fixed(64.0, 64.0), None, -1, -1)
  let child = arena.push_box(
    root,
    2UL,
    { ..cull_fixed(8.0, 8.0), margin_t: 76.0, },
    Some({
      ..PaintStyle::default(),
      shadows: [Shadow::new(@nb.Color::rgb(100, 20, 30), blur_pt=1.0)],
    }),
    -1,
    -1,
  )
  arena.set_springs(child, [
    SpringSpec::new(
      ShadowOffsetY,
      SpringConfig::gentle(),
      initial=Scalar(-16.0),
    ),
  ])
  arena.set_root(root)
  scene.reconcile_with_springs(arena)
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  assert_eq(scene.cull_reach_pt, 4.0)
  assert_eq(cull_read_all(scene).quads.length(), 0)

  scene.sync_spring_targets(0UL)
  assert_true(scene.evaluate_springs_and_xforms(0UL))
  assert_eq(scene.cull_reach_pt, 20.0)
  let clear = @nb.Color::transparent()
  let (ext, _, _) = scene.encode_ext(64.0, 64.0, 1.0, clear, 0U)
  let presented = scene.encode_presented(64.0, 64.0, 1.0, clear)
  for packet in [ext, presented] {
    let quads = decode_packet(packet).quads
    assert_eq(quads.length(), 1)
    assert_eq(quads[0].shadow_offset_y, -16.0)
  }
}

///|
test "ADR-3: a text caret can extend into the clip beyond the glyph ink" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let text = scene.create_text(
    2UL,
    cull_fixed(8.0, 18.0),
    "X",
    TextStyle::default(),
  )
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  assert_true(scene.set_text_target(root, text))
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(64.0, 64.0, shaper)
  scene.set_layout_rect(text, { ..scene.layout_rect(text).unwrap(), x: -32.0, })
  let reach = scene.cull_reach_pt
  assert_true(reach + 11.0 < 32.0)
  assert_eq(cull_read_all(scene).cmds, [])

  let edit = TextEditState::new(text="X").apply_pointer_caret(1, Downstream)
  let style = { ..TextOverlayStyle::default(), caret_w_pt: 36.0, }
  ignore(
    scene.apply_text_edit_overlay(
      root, edit, style, true, false, 64.0, 64.0, shaper,
    ),
  )
  assert_true(scene.cull_reach_pt > 32.0)
  let frame = cull_read_all(scene)
  assert_eq(frame.cmds, [DrawQuadRange(0U, 1U)])
  assert_eq(frame.quads[0].fill, style.caret_color)
  assert_true(
    frame.quads[0].x < 0.0 && frame.quads[0].x + frame.quads[0].w > 0.0,
  )
}

///|
fn cull_rows(overflow : Overflow) -> Scene raise {
  let scene = Scene::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(64.0, 12_000.0),
    overflow: Clip,
  })
  assert_true(scene.set_root_node(root))
  let row_style = { ..cull_fixed(64.0, 12.0), overflow, }
  let text_style = { ..TextStyle::default(), font_size_pt: 8.0, }
  for i in 0..<1000 {
    let row = scene.create_text(
      (i + 2).to_uint64(),
      row_style,
      "X",
      text_style,
      paint=cull_fill(),
    )
    assert_true(scene.append_child(root, row))
  }
  scene.layout(64.0, 600.0, DeterministicMetricsShaper::new())
  assert_true(scene.cull_layout_ordered)
  assert_true(scene.children_y_sorted[root.idx])
  scene
}

///|
fn cull_disable_early_outs(scene : Scene) -> Unit {
  // A tree-sized reach disables the node early-out and the ordering flag disables the
  // sibling break. Exact per-quad and per-line clipping remain active in this reference.
  scene.cull_reach_pt = 1.0e9
  scene.cull_layout_ordered = false
}

///|
test "ADR-3: 1000 rows preserve NBFP bytes with only the visible rows painted" {
  let scene = cull_rows(Visible)
  let clear = @nb.Color::transparent()
  let frame_id = scene.frame_id
  let fast = scene.encode(64.0, 597.0, 1.0, clear)
  let frame = decode_packet(fast)
  assert_eq(frame.quads.length(), 50)
  assert_eq(cull_shapes(frame).length(), 50)
  cull_disable_early_outs(scene)
  scene.frame_id = frame_id
  let reference = scene.encode(64.0, 597.0, 1.0, clear)
  assert_eq(fast, reference)

  let all_visible = scene.encode(64.0, 12_000.0, 1.0, clear)
  let full_frame = decode_packet(all_visible)
  assert_eq(full_frame.quads.length(), 1000)
  assert_eq(cull_shapes(full_frame).length(), 1000)
  assert_true(fast.length() * 10 < all_visible.length())
}

///|
fn cull_without_empty_clip_pairs(
  cmds : Array[DecodedCmd],
) -> Array[DecodedCmd] raise {
  let visible : Array[DecodedCmd] = []
  let mut i = 0
  while i < cmds.length() {
    let cmd = cmds[i]
    if cmd is PushClip(_, _, w, h, _) && (w == 0 || h == 0) {
      assert_eq(cmds[i + 1], PopClip)
      i += 2
    } else {
      visible.push(cmd)
      i += 1
    }
  }
  visible
}

///|
test "ADR-3: 1000 clipped rows skip empty clip pairs across all encoders" {
  let scene = cull_rows(Clip)
  let last = scene.find_by_key(1001UL)
  assert_true(scene.set_control_flags(last, ctrl_clip_rounded))
  let last_key = pack_stable_id(last)
  let clear = @nb.Color::transparent()
  let plain = scene.encode(64.0, 597.0, 1.0, clear)
  let (ext, _, _) = scene.encode_ext(64.0, 597.0, 1.0, clear, 0U)
  // Even an early-culled rounded clip records a zero scissor if visited.
  let ext_state = scene.ensure_cold().ensure_ext()
  assert_eq(ext_state.candidate_rounds.inner.get(last_key), None)
  scene.cull_layout_ordered = false
  ignore(scene.encode_ext(64.0, 597.0, 1.0, clear, 0U))
  assert_eq(
    ext_state.candidate_rounds.inner.get(last_key),
    Some(@nb.Rect::zero()),
  )
  scene.cull_layout_ordered = true
  let presented = scene.encode_presented(64.0, 597.0, 1.0, clear)
  let fast = decode_packet(plain)
  assert_eq(fast.quads.length(), 50)
  assert_eq(cull_shapes(fast).length(), 50)
  cull_disable_early_outs(scene)
  let reference_bytes = scene.encode(64.0, 597.0, 1.0, clear)
  let reference = decode_packet(reference_bytes)
  let reference_draws = cull_without_empty_clip_pairs(reference.cmds)
  for bytes in [plain, ext, presented] {
    let frame = decode_packet(bytes)
    assert_eq(frame.cmds, fast.cmds)
    assert_eq(frame.quads, fast.quads)
    assert_eq(cull_without_empty_clip_pairs(frame.cmds), reference_draws)
    assert_eq(frame.quads, reference.quads)
    assert_true(bytes.length() * 2 < reference_bytes.length())
  }
}

///|
test "ADR-3: an offscreen clipping container omits its empty clip pair" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, cull_fixed(64.0, 64.0))
  let clip = scene.create_box(2UL, { ..cull_fixed(8.0, 8.0), overflow: Clip, })
  let child = scene.create_box(3UL, cull_fixed(8.0, 8.0), paint=cull_fill())
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, clip))
  assert_true(scene.append_child(clip, child))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  scene.set_layout_rect(clip, { ..scene.layout_rect(clip).unwrap(), x: 96.0, })
  scene.set_layout_rect(child, {
    ..scene.layout_rect(child).unwrap(),
    x: -96.0,
  })
  let culled = cull_read_all(scene)
  assert_eq(culled.cmds, [])
  assert_eq(culled.quads, [])
  cull_disable_early_outs(scene)
  let reference = cull_read_all(scene)
  assert_eq(reference.cmds, [PushClip(64, 0, 0, 8, 0U), PopClip])
  assert_eq(reference.quads, [])
}

///|
/// The sibling break stops at the first child below the clip and trusts that nothing in the
/// remaining subtrees paints above its own root. `layout_box` earns that by clamping both free
/// spaces with `max_f(0.0, ...)`: a cross-axis child larger than its line overflows downward,
/// never upward. Drop either clamp and the tall child below lands at a negative `y` inside the
/// viewport while the break has already stopped, so this fails.
test "ADR-3: a cross-axis overflowing child stays below its line" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, {
    ..cull_fixed(64.0, 64.0),
    direction: Column,
    overflow: Clip,
  })
  let head = scene.create_box(2UL, cull_fixed(64.0, 8.0), paint=cull_fill())
  let line = scene.create_box(3UL, {
    ..cull_fixed(64.0, 10.0),
    margin_t: 68.0,
    direction: Row,
    align_items: Center,
  })
  let tall = scene.create_box(4UL, cull_fixed(8.0, 200.0), paint=cull_fill())
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, head))
  assert_true(scene.append_child(root, line))
  assert_true(scene.append_child(line, tall))
  scene.layout(64.0, 64.0, DeterministicMetricsShaper::new())
  // The break fires here: `line` starts past the clip and the ordering flag survived.
  assert_eq(scene.layout_rect(line).unwrap().y, 76.0)
  assert_true(scene.children_y_sorted[root.idx])
  assert_true(scene.cull_layout_ordered)
  // Clamped: 200 pt inside a 10 pt line still starts at the line's top, not above it.
  assert_eq(scene.layout_rect(tall).unwrap().y, 0.0)
  let culled = cull_read_all(scene)
  cull_disable_early_outs(scene)
  let reference = cull_read_all(scene)
  assert_eq(culled.quads, reference.quads)
  assert_eq(culled.quads.length(), 1)
  assert_eq(culled.quads[0].h, 8.0)
}

///|
/// `place_overlay_layers` writes a layer's final rect straight into `self.rects` AFTER
/// `layout_box` has already recorded how it ordered the root's children, so the record
/// describes where the layer was, not where it is. The layer below starts past the clip,
/// which is exactly where the sibling break stops, and is then anchored back into the
/// viewport.
test "ADR-3: an anchored overlay layer retires the stale sibling order" {
  let scene = Scene::new()
  let shaper = DeterministicMetricsShaper::new()
  let show = (stack : Bool) => {
    let arena = FrameArena::new()
    let root = arena.push_box(
      -1,
      1UL,
      { ..cull_fixed(64.0, 64.0), direction: Column, overflow: Clip, },
      None,
      -1,
      -1,
    )
    let _ = arena.push_box(
      root,
      2UL,
      cull_fixed(64.0, 8.0),
      Some(cull_fill()),
      -1,
      -1,
    )
    // The sibling the break stops at: `layout_box` puts it past the clip and nothing moves it.
    let _ = arena.push_box(
      root,
      3UL,
      { ..cull_fixed(64.0, 8.0), margin_t: 68.0, },
      Some(cull_fill()),
      -1,
      -1,
    )
    let layer = arena.push_box(
      root,
      4UL,
      { ..cull_fixed(16.0, 16.0), margin_t: 16.0, },
      Some(cull_fill()),
      -1,
      -1,
    )
    if stack {
      arena.set_layer_stack_root(root)
      arena.set_overlay_layer(
        layer,
        layer_flag_modal,
        0UL,
        AnchorSpec::centered(),
      )
    }
    arena.set_root(root)
    let pf = scene.focused_id()
    scene.reconcile(arena)
    scene.sync_cold_after_reconcile(arena, pf)
    scene.layout(64.0, 64.0, shaper)
  }
  show(false)
  assert_true(scene.children_y_sorted[scene.root_id().idx])
  // Below the root's clip, where the order just recorded lets the break stop.
  assert_eq(
    scene.layout_rect(scene.children_ids(scene.root_id())[2]).unwrap().y,
    100.0,
  )
  show(true)
  let _ = scene.place_overlay_layers(64.0, 64.0, shaper)
  let layer_id = scene.children_ids(scene.root_id())[2]
  let placed = scene.layout_rect(layer_id).unwrap()
  // Moved from past the clip back into the viewport, out of the order `layout_box` recorded.
  assert_eq(placed.y, 24.0)
  // The order record has to be retired, or the break would stop at the sibling above and
  // never reach this layer.
  assert_false(scene.children_y_sorted[scene.root_id().idx])
  let culled = cull_read_all(scene)
  cull_disable_early_outs(scene)
  let reference = cull_read_all(scene)
  assert_eq(culled.quads, reference.quads)
}

///|
/// A virtual list recycles one ring of row slots while `set_virtual_list_window` and
/// `reveal_virtual_list_row` move which rows they stand for, so the sibling break runs over
/// slots whose meaning changed without the tree's shape changing. The rows keep their rects
/// from `layout_box`'s placement loop and the container shifts them through `vl_origin_d`,
/// so the recorded order still holds -- this pins that, byte for byte, across a window swap
/// and a reveal.
test "ADR-3: a recycled virtual list window keeps its NBFP bytes" {
  let scene = Scene::new()
  let arena = FrameArena::new()
  let shaper = DeterministicMetricsShaper::new()
  let root = arena.push_box(
    -1,
    1UL,
    { ..cull_fixed(64.0, 64.0), direction: Column, overflow: Clip, },
    None,
    -1,
    -1,
  )
  for i in 0..<12 {
    let _ = arena.push_text(
      root,
      (i + 2).to_uint64(),
      { ..cull_fixed(64.0, 12.0), overflow: Visible, },
      Some(cull_fill()),
      "R\{i}",
      { ..TextStyle::default(), font_size_pt: 8.0, },
      -1,
      -1,
    )
  }
  arena.set_root(root)
  arena.set_virtual_list(root, 12.0, 1000, 0, 64.0, 0)
  scene.reconcile(arena)
  scene.sync_cold_after_reconcile(arena, StableId::invalid())
  scene.layout(64.0, 64.0, shaper)
  let vl = scene.root_id()
  let rows = scene.children_ids(vl)
  assert_eq(rows.length(), 12)
  for first in [0, 7, 331, 988] {
    let spec : VirtualListWindowSpec = {
      row_h_pt: 12.0,
      total_rows: 1000,
      first_row: first,
      bucket_h_pt: 12.0,
      rendered_bucket: first,
    }
    assert_true(scene.set_virtual_list_window(vl, spec, rows) is Ok(_))
    let _ = scene.reveal_virtual_list_row(vl, first + 400)
    scene.layout(64.0, 64.0, shaper)
    let clear = @nb.Color::transparent()
    let frame_id = scene.frame_id
    let fast = scene.encode(64.0, 64.0, 1.0, clear)
    // Restore the real reach afterwards: it only ever grows, and forcing it back to zero
    // would make the next window's culled encode unsound for a reason of this test's own.
    let real_reach = scene.cull_reach_pt
    cull_disable_early_outs(scene)
    scene.frame_id = frame_id
    let reference = scene.encode(64.0, 64.0, 1.0, clear)
    assert_eq(fast, reference)
    scene.cull_reach_pt = real_reach
    scene.cull_layout_ordered = true
  }
}

///|
test "rounded corners preserve the ordered stop and text shadows extend it by their reach" {
  let scene = cull_rows(Clip)
  for i in 0..<1000 {
    let id = scene.find_by_key((i + 2).to_uint64())
    scene.set_control_flags(id, ctrl_clip_rounded) |> ignore
  }
  let count = () => {
    ignore(scene.encode_ext(64, 597, 1, @nb.Color::transparent(), host_cap_all))
    scene.ensure_cold().ensure_ext().candidate_rounds.inner.length()
  }
  let n = count()
  assert_true(n >= 50 && n <= 52)
  assert_true(scene.set_corner_smoothing(scene.find_by_key(1UL), 0.6))
  assert_eq(count(), n)
  assert_true(
    scene.set_text_shadows(scene.find_by_key(12UL), [
      Shadow::new(@nb.Color::rgb(4, 5, 6), offset_y_pt=-36),
    ]),
  )
  assert_eq(count(), n + 3)
}
