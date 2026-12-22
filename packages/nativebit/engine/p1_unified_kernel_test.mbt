///|
/// Phase 1 unified retained-`Scene` kernel: the incremental `Scene::set_*` primitives must
/// agree bit-for-bit with a full `FrameArena::reconcile` of the same logical tree, the
/// `dirty_hit` gate must skip exactly the rebuilds it claims to, and the engine-owned
/// VirtualList window must commit atomically.

///|
/// Full geometry dump including `content_w` / `content_h`, which `dump_tree` omits.
fn p1_rect_dump(scene : @engine.Scene, id : @engine.StableId) -> String {
  let buf = StringBuilder()
  p1_rect_dump_node(scene, id, buf)
  buf.to_string()
}

///|
fn p1_rect_dump_node(
  scene : @engine.Scene,
  id : @engine.StableId,
  buf : StringBuilder,
) -> Unit {
  match scene.layout_rect(id) {
    Some(r) =>
      buf.write_string(
        "\{r.x},\{r.y},\{r.w},\{r.h},\{r.content_w},\{r.content_h};",
      )
    None => buf.write_string("<dead>;")
  }
  for c in scene.children_ids(id) {
    p1_rect_dump_node(scene, c, buf)
  }
}

///|
/// One frame boundary as `element::Runtime` drives it: lay out, then consume `dirty_layout`.
fn p1_settle(
  scene : @engine.Scene,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit {
  scene.layout(300.0, 400.0, shaper)
  scene.clear_dirty(@engine.dirty_layout)
}

///|
/// 20 x Pt row list; `texts[i]` is the label of row `i`.
fn p1_build_arena(
  arena : @engine.FrameArena,
  texts : Array[String],
  colors : Array[@nb.Color],
) -> Unit {
  arena.clear()
  let root = arena.push_box(
    -1,
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0)),
    None,
    -1,
    -1,
  )
  for i = 0; i < texts.length(); i = i + 1 {
    let _ = arena.push_text(
      root,
      (100 + i).to_uint64(),
      @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
      Some({ ..@engine.PaintStyle::default(), bg: colors[i], }),
      texts[i],
      @engine.TextStyle::default(),
      -1,
      -1,
    )
  }
  arena.set_root(root)
}

///|
test "incremental primitives match FrameArena::reconcile bit for bit" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let texts : Array[String] = []
  let colors : Array[@nb.Color] = []
  for i = 0; i < 20; i = i + 1 {
    texts.push("row \{i}")
    colors.push(@nb.Color::rgb(10, 20, 30))
  }

  // Reference scene: whole-tree lower + reconcile every frame.
  let ref_arena = @engine.FrameArena::new()
  let ref_scene = @engine.Scene::new()
  p1_build_arena(ref_arena, texts, colors)
  ref_scene.reconcile(ref_arena)
  ref_scene.layout(300.0, 400.0, shaper)

  // Incremental scene: the same tree assembled through the new primitives.
  let inc = @engine.Scene::new()
  let inc_root = inc.create_box(
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0)),
  )
  assert_true(inc.set_root_node(inc_root))
  let inc_rows : Array[@engine.StableId] = []
  for i = 0; i < 20; i = i + 1 {
    let row = inc.create_text(
      (100 + i).to_uint64(),
      @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
      texts[i],
      @engine.TextStyle::default(),
      paint={ ..@engine.PaintStyle::default(), bg: colors[i], },
    )
    assert_true(inc.append_child(inc_root, row))
    inc_rows.push(row)
  }
  p1_settle(inc, shaper)
  assert_eq(inc.dump_tree(), ref_scene.dump_tree())
  assert_eq(
    p1_rect_dump(inc, inc.root_id()),
    p1_rect_dump(ref_scene, ref_scene.root_id()),
  )

  // Single-point text edit inside a strict Relayout Boundary (Pt x Pt Text leaf).
  texts[7] = "row seven edited to a much longer label"
  assert_true(inc.set_text(inc_rows[7], texts[7]))
  p1_settle(inc, shaper)
  p1_build_arena(ref_arena, texts, colors)
  ref_scene.reconcile(ref_arena)
  ref_scene.layout(300.0, 400.0, shaper)
  assert_eq(inc.dump_tree(), ref_scene.dump_tree())
  assert_eq(
    p1_rect_dump(inc, inc.root_id()),
    p1_rect_dump(ref_scene, ref_scene.root_id()),
  )

  // Single-point colour edit: pure paint.
  colors[3] = @nb.Color::rgb(200, 100, 50)
  assert_true(
    inc.set_paint(
      inc_rows[3],
      Some({ ..@engine.PaintStyle::default(), bg: colors[3], }),
    ),
  )
  p1_settle(inc, shaper)
  p1_build_arena(ref_arena, texts, colors)
  ref_scene.reconcile(ref_arena)
  ref_scene.layout(300.0, 400.0, shaper)
  assert_eq(inc.dump_tree(), ref_scene.dump_tree())
  assert_eq(
    p1_rect_dump(inc, inc.root_id()),
    p1_rect_dump(ref_scene, ref_scene.root_id()),
  )

  // Structural removal.
  assert_true(inc.remove_subtree(inc_rows[11]))
  p1_settle(inc, shaper)
  let texts2 : Array[String] = []
  let colors2 : Array[@nb.Color] = []
  for i = 0; i < 20; i = i + 1 {
    if i != 11 {
      texts2.push(texts[i])
      colors2.push(colors[i])
    }
  }
  let ref2_arena = @engine.FrameArena::new()
  let ref2 = @engine.Scene::new()
  p1_build_arena(ref2_arena, texts2, colors2)
  ref2.reconcile(ref2_arena)
  ref2.layout(300.0, 400.0, shaper)
  assert_eq(
    p1_rect_dump(inc, inc.root_id()),
    p1_rect_dump(ref2, ref2.root_id()),
  )
}

///|
test "Relayout Boundary keeps a bounded text edit O(1) and bubbles an Auto one" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let root = scene.create_box(
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0)),
  )
  let _ = scene.set_root_node(root)
  let bounded = scene.create_text(
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
    "bounded",
    @engine.TextStyle::default(),
  )
  let auto_row = scene.create_text(
    3UL,
    @engine.LayoutStyle::default(),
    "auto",
    @engine.TextStyle::default(),
  )
  let _ = scene.append_child(root, bounded)
  let _ = scene.append_child(root, auto_row)
  p1_settle(scene, shaper)
  let passes0 = scene.layout_count()
  let auto_rect0 = scene.layout_rect(auto_row).unwrap()

  // Pt x Pt leaf: no `dirty_layout`, and the full-pass counter does not move.
  let _ = scene.set_text(bounded, "bounded but considerably longer now")
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)
  p1_settle(scene, shaper)
  assert_eq(scene.layout_count(), passes0)
  assert_eq(scene.layout_rect(auto_row).unwrap(), auto_rect0)

  // Auto-sized leaf: must invalidate upwards and run a real pass.
  let _ = scene.set_text(auto_row, "auto grown much much wider than before")
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, @engine.dirty_layout)
  p1_settle(scene, shaper)
  assert_eq(scene.layout_count(), passes0 + 1)
}

///|
test "dirty_hit skips accepted_hits rebuilds for pure paint only" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let root = scene.create_box(
    1UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0)),
  )
  let _ = scene.set_root_node(root)
  let row = scene.create_text(
    2UL,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(16.0)),
    "hello",
    @engine.TextStyle::default(),
  )
  let _ = scene.append_child(root, row)
  p1_settle(scene, shaper)
  let _ = scene.next_frame_id()
  scene.on_submit_result(Accepted, 300.0, 400.0)
  let base = scene.accepted_hits_rebuilds()
  assert_true(base > 0U)

  // Pure colour change -> zero rebuild.
  let _ = scene.set_paint(
    row,
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(9, 9, 9), }),
  )
  p1_settle(scene, shaper)
  let _ = scene.next_frame_id()
  scene.on_submit_result(Accepted, 300.0, 400.0)
  assert_eq(scene.accepted_hits_rebuilds(), base)

  // Shape-preserving text edit inside a boundary -> still zero rebuild.
  let _ = scene.set_text(row, "hello again")
  p1_settle(scene, shaper)
  let _ = scene.next_frame_id()
  scene.on_submit_result(Accepted, 300.0, 400.0)
  assert_eq(scene.accepted_hits_rebuilds(), base)

  // Action change -> must rebuild.
  let _ = scene.set_action(row, 0, 5)
  p1_settle(scene, shaper)
  let _ = scene.next_frame_id()
  scene.on_submit_result(Accepted, 300.0, 400.0)
  assert_eq(scene.accepted_hits_rebuilds(), base + 1U)

  // Layout change -> must rebuild.
  let _ = scene.set_layout(
    row,
    @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(24.0)),
  )
  p1_settle(scene, shaper)
  let _ = scene.next_frame_id()
  scene.on_submit_result(Accepted, 300.0, 400.0)
  assert_eq(scene.accepted_hits_rebuilds(), base + 2U)

  // Retry must never publish, and must not drop the pending rebuild.
  let _ = scene.set_action(row, 0, 6)
  scene.on_submit_result(Retry, 300.0, 400.0)
  assert_eq(scene.accepted_hits_rebuilds(), base + 2U)
  assert_eq(scene.dirty_flags() & @engine.dirty_hit, @engine.dirty_hit)
  let _ = scene.next_frame_id()
  scene.on_submit_result(Accepted, 300.0, 400.0)
  assert_eq(scene.accepted_hits_rebuilds(), base + 3U)
}

///|
test "duplicate keys stay exact across incremental add and remove" {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, @engine.LayoutStyle::default())
  let _ = scene.set_root_node(root)
  let a = scene.create_box(77UL, @engine.LayoutStyle::default())
  let b = scene.create_box(77UL, @engine.LayoutStyle::default())
  let _ = scene.append_child(root, a)
  let _ = scene.append_child(root, b)
  assert_true(scene.is_key_duplicated(77UL))
  assert_eq(scene.duplicate_key_count(), 1)
  assert_eq(scene.find_unique_by_key(77UL), @engine.StableId::invalid())

  // Dropping one of the two restores the survivor's unique lookup.
  let _ = scene.remove_subtree(b)
  assert_false(scene.is_key_duplicated(77UL))
  assert_eq(scene.duplicate_key_count(), 0)
  assert_eq(scene.find_unique_by_key(77UL), a)

  let _ = scene.remove_subtree(a)
  assert_eq(scene.find_unique_by_key(77UL), @engine.StableId::invalid())
  assert_eq(scene.duplicate_key_count(), 0)
}

///|
test "set_virtual_list_window commits atomically or not at all" {
  let scene = @engine.Scene::new()
  let list = scene.create_box(1UL, {
    ..@engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(80.0)),
    overflow: Clip,
  })
  let _ = scene.set_root_node(list)
  let rows : Array[@engine.StableId] = []
  for i = 0; i < 4; i = i + 1 {
    rows.push(
      scene.create_box(
        (10 + i).to_uint64(),
        @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(20.0)),
      ),
    )
  }
  // Rejected: more mounted rows than remain after `first_row`.
  let bad = scene.set_virtual_list_window(
    list,
    {
      row_h_pt: 20.0,
      total_rows: 5,
      first_row: 3,
      bucket_h_pt: 80.0,
      rendered_bucket: 0,
    },
    rows,
  )
  assert_true(bad is Err(MountedExceedsRemaining(4, 2)))
  // Zero side effects: no children attached, no VirtualList state.
  assert_eq(scene.children_ids(list).length(), 0)
  assert_true(scene.virtual_list_state(list) is None)

  // Rejected: non-positive row height.
  assert_true(
    scene.set_virtual_list_window(
      list,
      {
        row_h_pt: 0.0,
        total_rows: 5,
        first_row: 0,
        bucket_h_pt: 80.0,
        rendered_bucket: 0,
      },
      rows,
    )
    is Err(NonPositiveRowHeight(_)),
  )
  assert_eq(scene.children_ids(list).length(), 0)

  // Accepted.
  assert_true(
    scene.set_virtual_list_window(
      list,
      {
        row_h_pt: 20.0,
        total_rows: 100,
        first_row: 0,
        bucket_h_pt: 80.0,
        rendered_bucket: 0,
      },
      rows,
    )
    is Ok(_),
  )
  assert_eq(scene.children_ids(list).length(), 4)
  assert_true(scene.validate_virtual_list(list).is_empty())

  // D11: reveal scrolls by the minimum amount and reports no-op when already visible.
  let shaper = @engine.DeterministicMetricsShaper::new()
  scene.layout(300.0, 80.0, shaper)
  assert_false(scene.reveal_virtual_list_row(list, 0))
  assert_true(scene.reveal_virtual_list_row(list, 10))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 140.0)))
  assert_true(scene.reveal_virtual_list_row(list, 2))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 40.0)))
  // Clamped past the end, never beyond `max_scroll`.
  assert_true(scene.reveal_virtual_list_row(list, 10_000))
  assert_eq(scene.scroll_offset_d(list), Some((0.0, 1920.0)))
}

///|
test "D3 and D4 read-only diagnostics" {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, {
    ..@engine.LayoutStyle::default(),
    overflow: Clip,
  })
  let _ = scene.set_root_node(root)
  let child = scene.create_box(2UL, @engine.LayoutStyle::default())
  let _ = scene.append_child(root, child)
  assert_eq(scene.overflow_of(root), Some(Clip))
  assert_eq(scene.overflow_of(child), Some(Visible))
  assert_eq(scene.overflow_of(@engine.StableId::invalid()), None)

  assert_true(scene.validate_keymap_owners().is_empty())
  assert_true(scene.set_keymap(child, [@engine.chord_char(0U, 'k')], [42U]))
  assert_eq(scene.validate_keymap_owners(), [child])
  let _ = scene.set_action(child, 0, 1)
  assert_true(scene.validate_keymap_owners().is_empty())
  // Releasing the owner drops its bindings with it.
  let _ = scene.remove_subtree(child)
  assert_true(scene.validate_keymap_owners().is_empty())
}
