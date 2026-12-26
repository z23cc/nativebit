///|
fn zoomed_dock() -> DockHarness raise {
  let h = DockHarness::new()
  let ext = @sg.WorkbenchExt::new(h.driver)
  assert_true(ext.install())
  let scene = h.driver.scene()
  assert_true(scene.set_node_zoom(h.driver.root().unwrap().id(), 0.5, 0.0, 0.0))
  h.driver.frame_ext(@engine.DeterministicMetricsShaper::new()) |> ignore
  h
}

///|
test "a click on the divider of a zoomed dock keeps the ratio, and a drag follows the pointer" {
  let h = zoomed_dock()
  let (x, y) = center(h.ax("main pane divider", Slider(0.50)).rect)
  h.driver.push_pointer(x, y, Down)
  h.driver.push_pointer(x, y, Up)
  assert_eq(h.ratio(), 0.5)
  let span = h.driver
    .scene()
    .window_rect(h.driver.root().unwrap().id())
    .unwrap().w
  h.driver.push_pointer(x, y, Down)
  h.driver.push_pointer(x + span * 0.1, y, Move)
  h.driver.push_pointer(x + span * 0.1, y, Up)
  assert_true(h.ratio() > 0.59 && h.ratio() < 0.62, msg="\{h.ratio()}")
}

///|
test "a tab dropped on the body of a zoomed group goes last" {
  let h = zoomed_dock()
  let (x, y) = center(h.ax("two", Tab(true)).rect)
  let r = h.ax("three", TabPanel).rect
  h.driver.push_pointer(x, y, Down)
  h.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Move)
  h.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, Up)
  assert_true(h.tree() is Split(_, _, _, _, Tabs(_, ["three", "two"], _)))
}
