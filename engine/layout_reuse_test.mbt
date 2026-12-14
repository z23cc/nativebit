///|
test "placement reuses clean branches and repairs explicitly changed rects" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root_style : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
    direction: Row,
    gap: 8.0,
  }
  let branch_style : @engine.LayoutStyle = {
    ..@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(40.0)),
    pad_l: 4.0,
    pad_t: 2.0,
    pad_b: 2.0,
  }
  let build = fn(order : Array[UInt64], left_width : Float) {
    arena.clear()
    let root = arena.push_box(-1, 1UL, root_style, None, -1, -1)
    for key in order {
      let branch = arena.push_box(root, key, branch_style, None, -1, -1)
      let (width, height) = if key == 2UL {
        (left_width, (10.0 : Float))
      } else {
        ((20.0 : Float), (48.0 : Float))
      }
      let leaf_style : @engine.LayoutStyle = {
        ..@engine.LayoutStyle::default().with_w(Pt(width)).with_h(Pt(height)),
        flex_shrink: 0.0,
      }
      let _ = arena.push_box(branch, key + 10UL, leaf_style, None, -1, -1)
    }
    arena.set_root(root)
    scene.reconcile(arena)
  }

  build([2UL, 3UL], 20.0)
  scene.layout(200.0, 80.0, shaper)
  assert_eq(scene.layout_work(), (5UL, 0UL))
  let left = scene.find_by_key(2UL)
  let right = scene.find_by_key(3UL)
  let left_leaf = scene.find_by_key(12UL)
  let right_leaf = scene.find_by_key(13UL)
  let left_rect = scene.layout_rect(left).unwrap()
  let right_rect = scene.layout_rect(right).unwrap()
  let first_left_leaf = scene.layout_rect(left_leaf).unwrap()
  let right_leaf_rect = scene.layout_rect(right_leaf).unwrap()
  assert_eq(first_left_leaf.w, (20.0 : Float))
  assert_eq(right_rect.content_h, (52.0 : Float))
  assert_eq(
    scene.abs_rect(right_leaf),
    Some(@nb.Rect::new(72.0, 2.0, 20.0, 48.0)),
  )

  build([2UL, 3UL], 20.0)
  scene.layout(200.0, 80.0, shaper)
  assert_eq(scene.layout_work(), (5UL, 5UL))
  assert_eq(scene.layout_rect(left_leaf), Some(first_left_leaf))
  assert_eq(scene.layout_rect(right), Some(right_rect))
  assert_eq(scene.layout_rect(right_leaf), Some(right_leaf_rect))

  build([2UL, 3UL], 36.0)
  scene.layout(200.0, 80.0, shaper)
  let (edited_computed, edited_reused) = scene.layout_work()
  assert_true(edited_computed > 5UL)
  assert_true(edited_reused > 5UL)
  assert_eq(scene.layout_rect(left), Some(left_rect))
  let edited_leaf : @engine.LayoutRect = {
    ..first_left_leaf,
    w: 36.0,
    content_w: 36.0,
  }
  assert_eq(scene.layout_rect(left_leaf), Some(edited_leaf))
  assert_eq(scene.layout_rect(right), Some(right_rect))
  assert_eq(scene.layout_rect(right_leaf), Some(right_leaf_rect))

  build([3UL, 2UL], 36.0)
  scene.layout(200.0, 80.0, shaper)
  let (reordered_computed, reordered_reused) = scene.layout_work()
  assert_true(reordered_computed > edited_computed)
  assert_true(reordered_reused > edited_reused)
  assert_eq(scene.children_ids(scene.root_id()), [right, left])
  assert_eq(scene.layout_rect(right), Some({ ..right_rect, x: 0.0, }))
  assert_eq(scene.layout_rect(left), Some({ ..left_rect, x: 68.0, }))
  assert_eq(scene.layout_rect(right_leaf), Some(right_leaf_rect))
  assert_eq(
    scene.abs_rect(right_leaf),
    Some(@nb.Rect::new(4.0, 2.0, 20.0, 48.0)),
  )
  assert_eq(
    scene.abs_rect(left_leaf),
    Some(@nb.Rect::new(72.0, 2.0, 36.0, 10.0)),
  )

  let override_rect : @engine.LayoutRect = { ..right_leaf_rect, x: 12.0, }
  scene.set_layout_rect(right_leaf, override_rect)
  assert_eq(scene.layout_rect(right_leaf), Some(override_rect))
  scene.layout(200.0, 80.0, shaper)
  let (restored_computed, _) = scene.layout_work()
  assert_true(restored_computed > reordered_computed)
  assert_eq(scene.layout_rect(right_leaf), Some(right_leaf_rect))
  assert_eq(
    scene.abs_rect(right_leaf),
    Some(@nb.Rect::new(4.0, 2.0, 20.0, 48.0)),
  )
}

///|
test "placement updates percentage sizing and text after viewport and font changes" {
  let arena = @engine.FrameArena::new()
  let scene = @engine.Scene::new()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root_style = @engine.LayoutStyle::default()
    .with_w(Pct(100.0))
    .with_h(Pt(200.0))
  let branch_style = @engine.LayoutStyle::default()
    .with_w(Pct(50.0))
    .with_h(Pt(180.0))
  let text_layout = @engine.LayoutStyle::default().with_w(Pct(100.0))
  let root = arena.push_box(-1, 1UL, root_style, None, -1, -1)
  let branch = arena.push_box(root, 2UL, branch_style, None, -1, -1)
  let _ = arena.push_text(
    branch,
    3UL,
    text_layout,
    None,
    "abcdefghijklmnop",
    @engine.TextStyle::default(),
    -1,
    -1,
  )
  arena.set_root(root)
  scene.reconcile(arena)
  let branch_id = scene.find_by_key(2UL)
  let text_id = scene.find_by_key(3UL)

  scene.layout(240.0, 200.0, shaper)
  let wide_text = scene.layout_rect(text_id).unwrap()
  let wide_shape = scene.shaped_paragraph(text_id).unwrap()
  assert_eq(scene.layout_rect(branch_id).unwrap().w, (120.0 : Float))
  assert_eq(wide_text.w, (120.0 : Float))
  let (wide_computed, _) = scene.layout_work()

  scene.layout(80.0, 200.0, shaper)
  let (narrow_computed, _) = scene.layout_work()
  let narrow_branch = scene.layout_rect(branch_id).unwrap()
  let narrow_text = scene.layout_rect(text_id).unwrap()
  let narrow_shape = scene.shaped_paragraph(text_id).unwrap()
  assert_true(narrow_computed > wide_computed)
  assert_eq(narrow_branch.w, (40.0 : Float))
  assert_eq(narrow_text.w, (40.0 : Float))
  assert_true(narrow_text.h > wide_text.h)
  assert_true(narrow_shape.lines.length() > wide_shape.lines.length())

  let epoch = shaper.bump_font_epoch()
  scene.layout(80.0, 200.0, shaper)
  let (refreshed_computed, _) = scene.layout_work()
  let refreshed_shape = scene.shaped_paragraph(text_id).unwrap()
  assert_true(refreshed_computed > narrow_computed)
  assert_eq(scene.layout_rect(branch_id), Some(narrow_branch))
  assert_eq(scene.layout_rect(text_id), Some(narrow_text))
  assert_eq(refreshed_shape.font_epoch, epoch)
  assert_eq(refreshed_shape.lines.length(), narrow_shape.lines.length())
}
