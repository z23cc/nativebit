///|
fn p1_boundary_reference(
  container : @engine.LayoutStyle,
  text_layout : @engine.LayoutStyle,
  text : String,
  shaper : @engine.DeterministicMetricsShaper,
) -> @engine.Scene {
  let arena = @engine.FrameArena::new()
  let root = arena.push_box(-1, 1UL, p1_boundary_root_style(), None, -1, -1)
  let box = arena.push_box(root, 2UL, container, None, -1, -1)
  let _ = arena.push_text(
    box,
    3UL,
    text_layout,
    None,
    text,
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  let _ = arena.push_box(box, 4UL, p1_boundary_sibling_style(), None, -1, -1)
  let _ = arena.push_box(root, 5UL, p1_boundary_sibling_style(), None, -1, -1)
  arena.set_root(root)
  let reference = @engine.Scene::new()
  reference.reconcile(arena)
  p1_settle(reference, shaper)
  reference
}

///|
fn p1_boundary_root_style() -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(300.0)).with_h(Pt(400.0))
}

///|
fn p1_boundary_sibling_style() -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(30.0)).with_h(Pt(10.0))
}

///|
fn p1_boundary_fixture(
  container : @engine.LayoutStyle,
  text_layout : @engine.LayoutStyle,
) -> (@engine.Scene, @engine.StableId, @engine.StableId) raise {
  let scene = @engine.Scene::new()
  let root = scene.create_box(1UL, p1_boundary_root_style())
  let box = scene.create_box(2UL, container)
  let text = scene.create_text(
    3UL,
    text_layout,
    "abc",
    @engine.TextStyle::default(),
  )
  let inner = scene.create_box(4UL, p1_boundary_sibling_style())
  let outer = scene.create_box(5UL, p1_boundary_sibling_style())
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, box))
  assert_true(scene.append_child(box, text))
  assert_true(scene.append_child(box, inner))
  assert_true(scene.append_child(root, outer))
  (scene, box, text)
}

///|
test "P1 text boundary requires Pt on both axes" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let container = @engine.LayoutStyle::default()
  let fixed = container.with_w(Pt(150.0)).with_h(Pt(40.0))
  let edited = "abc grew to a much longer label"
  for
    (style, expected_passes) in [
      (fixed, 0),
      (fixed.with_w(Auto), 1),
      (fixed.with_h(Auto), 1),
      (fixed.with_w(Pct(0.5)), 1),
      (fixed.with_h(Pct(0.5)), 1),
    ] {
    let (scene, _, text) = p1_boundary_fixture(container, style)
    p1_settle(scene, shaper)
    let before = scene.layout_count()
    assert_true(scene.set_text(text, edited))
    assert_eq(
      (scene.dirty_flags() & @engine.dirty_layout) != 0U,
      expected_passes == 1,
    )
    p1_settle(scene, shaper)
    assert_eq(scene.layout_count(), before + expected_passes)
    let reference = p1_boundary_reference(container, style, edited, shaper)
    p1_assert_geometry(scene, scene.root_id(), reference, reference.root_id())
  }
}

///|
test "P1 box boundary requires Clip and complete placement" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let visible = @engine.LayoutStyle::default()
    .with_w(Pt(180.0))
    .with_h(Pt(100.0))
  let clip = { ..visible, overflow: Clip, }
  let text_layout = @engine.LayoutStyle::default()
    .with_w(Pt(100.0))
    .with_h(Pt(20.0))
  for
    (initial, placed, expected_passes) in [
      (visible, true, 1),
      (clip, false, 1),
      (clip, true, 0),
    ] {
    let (scene, box, _) = p1_boundary_fixture(initial, text_layout)
    if placed {
      p1_settle(scene, shaper)
    } else {
      // Isolate the pending write from the initial mount's already dirty layout.
      scene.clear_dirty(@engine.dirty_layout)
    }
    let before = scene.layout_count()
    let changed = { ..initial, gap: 12.0, }
    assert_true(scene.set_layout(box, changed))
    assert_eq(
      (scene.dirty_flags() & @engine.dirty_layout) != 0U,
      expected_passes == 1,
    )
    p1_settle(scene, shaper)
    assert_eq(scene.layout_count(), before + expected_passes)
    let reference = p1_boundary_reference(changed, text_layout, "abc", shaper)
    p1_assert_geometry(scene, scene.root_id(), reference, reference.root_id())
  }
}

///|
test "P1 a queued text boundary demoted to Auto still lays out siblings" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let container = @engine.LayoutStyle::default()
  let fixed = container.with_w(Pt(120.0)).with_h(Pt(50.0))
  let (scene, box, text) = p1_boundary_fixture(container, fixed)
  p1_settle(scene, shaper)
  let before = scene.layout_count()
  let sibling = scene.children_ids(box)[1]
  let sibling_before = scene.layout_rect(sibling).unwrap()
  let edited = "edited before demoting the queued boundary"
  assert_true(scene.set_text(text, edited))
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)
  let demoted = fixed.with_h(Auto)
  assert_true(scene.set_layout(text, demoted))
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, @engine.dirty_layout)
  p1_settle(scene, shaper)
  assert_eq(scene.layout_count(), before + 1)
  assert_true(scene.layout_rect(sibling).unwrap().y != sibling_before.y)
  let reference = p1_boundary_reference(container, demoted, edited, shaper)
  p1_assert_geometry(scene, scene.root_id(), reference, reference.root_id())
}

///|
test "P1 full layout leaves a fixed text boundary ready to queue again" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = @engine.Scene::new()
  let root_style = p1_boundary_root_style()
  let root = scene.create_box(1UL, root_style)
  let first = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(20.0))
  let initial_style = @engine.TextStyle::default()
  let text = scene.create_text(2UL, first, "abc", initial_style)
  assert_true(scene.set_root_node(root))
  assert_true(scene.append_child(root, text))
  p1_settle(scene, shaper)

  let fixed = first.with_h(Pt(24.0))
  assert_true(scene.set_layout(text, fixed))
  p1_settle(scene, shaper)
  let before = scene.layout_count()
  let grown = { ..initial_style, font_size_pt: 40.0, }
  assert_true(scene.set_text_style(text, grown))
  assert_eq(scene.dirty_flags() & @engine.dirty_layout, 0U)
  p1_settle(scene, shaper)
  assert_eq(scene.layout_count(), before)

  let arena = @engine.FrameArena::new()
  let arena_root = arena.push_box(-1, 1UL, root_style, None, -1, -1)
  let _ = arena.push_text(arena_root, 2UL, fixed, None, "abc", grown, -1, -1)
  arena.set_root(arena_root)
  let reference = @engine.Scene::new()
  reference.reconcile(arena)
  p1_settle(reference, shaper)
  p1_assert_geometry(scene, root, reference, reference.root_id())
}
