///|
fn dummy_shaped(shape_id : UInt32, font_epoch : UInt32) -> ShapedParagraph {
  { shape_id, font_epoch, width_pt: 0.0, height_pt: 0.0, lines: [], }
}

///|
test "let_go_fresh keeps epoch monotonic and ignores shape_id 0 and older epochs" {
  let scene = Scene::new()
  assert_eq(scene.fresh_epoch, 0U)
  assert_eq(scene.fresh_shape_ids, [])

  // shape_id == 0 is always ignored, even if its epoch is higher.
  scene.let_go_fresh(dummy_shaped(0U, 5U))
  assert_eq(scene.fresh_epoch, 0U)
  assert_eq(scene.fresh_shape_ids, [])

  // First non-zero shape advances fresh_epoch and records the shape.
  scene.let_go_fresh(dummy_shaped(10U, 2U))
  assert_eq(scene.fresh_epoch, 2U)
  assert_eq(scene.fresh_shape_ids, [10U])

  // Equal epoch appends to the list.
  scene.let_go_fresh(dummy_shaped(11U, 2U))
  assert_eq(scene.fresh_epoch, 2U)
  assert_eq(scene.fresh_shape_ids, [10U, 11U])

  // Newer epoch clears older shapes and advances fresh_epoch.
  scene.let_go_fresh(dummy_shaped(20U, 3U))
  assert_eq(scene.fresh_epoch, 3U)
  assert_eq(scene.fresh_shape_ids, [20U])

  // Older epoch retired later is ignored without wiping epoch-3 shapes.
  scene.let_go_fresh(dummy_shaped(12U, 2U))
  assert_eq(scene.fresh_epoch, 3U)
  assert_eq(scene.fresh_shape_ids, [20U])

  // shape_id == 0 with a higher epoch does not wipe epoch-3 shapes either.
  scene.let_go_fresh(dummy_shaped(0U, 4U))
  assert_eq(scene.fresh_epoch, 3U)
  assert_eq(scene.fresh_shape_ids, [20U])

  // Another shape from epoch 3 appends normally.
  scene.let_go_fresh(dummy_shaped(21U, 3U))
  assert_eq(scene.fresh_epoch, 3U)
  assert_eq(scene.fresh_shape_ids, [20U, 21U])
}
