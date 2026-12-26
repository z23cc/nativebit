///|
test "balanced columns expose one continuous selection and hit positions down the second column" {
  let f = layered_fx(w=140)
  assert_true(f.driver.surface_ext().install())
  let source = "aaaa\nbbbb\ncccc\ndddd\neeee"
  let area = f.ui.text_columns(
    f.scope,
    f.root,
    42UL,
    source,
    columns=2,
    gap=8,
    size=10,
    color=p => p.text_primary,
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<3 {
    assert_true(
      f.driver.frame_ext(shaper, viewport_w=140, viewport_h=360)
      is (Staged(Accepted) | Unchanged),
    )
  }
  let items = area.region.text_items()
  let shown = (items.shown)()
  assert_eq(shown.length(), 2)
  let scene = f.driver.scene()
  assert_eq(scene.text_of(shown[0].1).unwrap().0, "aaaa\nbbbb\ncccc")
  assert_eq(scene.text_of(shown[1].1).unwrap().0, "dddd\neeee")
  let left = scene.abs_rect(shown[0].1).unwrap()
  let right = scene.abs_rect(shown[1].1).unwrap()
  assert_true(right.x > left.x && right.y == left.y)
  f.driver.push_pointer(left.x + 6, left.y + 4, Down)
  f.driver.push_pointer(right.x + 12, right.y + 4, Move)
  f.driver.push_pointer(right.x + 12, right.y + 4, Up)
  assert_eq(area.region.selected_text(), "aaa\nbbbb\ncccc\ndd")
  area.region.select_all()
  assert_eq(area.region.selected_text(), source)
}
