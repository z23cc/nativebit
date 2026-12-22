///|
test "P1 a fixed Text with a child is outside the relayout boundary" {
  let scene = Scene::new()
  let fixed = LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(20.0))
  let text = scene.create_text(1UL, fixed, "leaf", TextStyle::default())
  assert_true(scene.set_root_node(text))
  assert_true(scene.is_relayout_boundary(text.idx))
  let child = scene.create_box(2UL, LayoutStyle::default())
  assert_true(scene.append_child(text, child))
  assert_false(scene.is_relayout_boundary(text.idx))
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(100.0, 80.0, shaper)
  scene.clear_dirty(dirty_layout)
  assert_true(scene.set_text(text, "parent"))
  assert_eq(scene.dirty_flags() & dirty_layout, dirty_layout)
}

///|
test "P1 flushing a demoted boundary forces a full pass with a cached root" {
  let scene = Scene::new()
  let root = scene.create_box(1UL, LayoutStyle::default())
  let fixed = LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(50.0))
  let text = scene.create_text(2UL, fixed, "abc", TextStyle::default())
  let sibling = scene.create_box(3UL, fixed)
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  assert_true(scene.append_child(root, sibling))
  let shaper = DeterministicMetricsShaper::new()
  scene.layout(100.0, 160.0, shaper)
  scene.clear_dirty(dirty_layout | dirty_hit)
  let before = scene.layout_count()
  let saved_root_placement = scene.measure_cache[root.idx]
  assert_true(saved_root_placement.placed_nodes > 0UL)
  assert_true(scene.set_text(text, "updated"))
  assert_true(scene.relayout_leaves.contains(text.idx))
  assert_true(scene.set_layout(text, fixed.with_h(Auto)))

  // Keep the cached-root and dirty inputs explicit so this hits demotion inside
  // the queue walk, independently of the earlier missing-placement fallback.
  scene.measure_cache[root.idx] = saved_root_placement
  scene.clear_dirty(dirty_layout | dirty_hit)
  scene.layout(100.0, 160.0, shaper)

  assert_eq(scene.layout_count(), before + 1)
  assert_eq(scene.dirty_flags() & dirty_hit, dirty_hit)
  assert_true(scene.relayout_leaves.is_empty())
  assert_true(scene.layout_rect(sibling).unwrap().y < 50.0)
}
