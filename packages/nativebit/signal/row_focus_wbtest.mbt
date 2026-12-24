///|
test "inactive lists do not run row callbacks on frames or Tab" {
  let driver = SceneDriver::new(Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let mut visits = 0
  for key in 2..<=11 {
    let list = NodeHandle::box(root.scope(), driver.scene(), key.to_uint64())
    root.append(list) |> ignore
    driver.follow_row(
      list,
      () => {
        visits += 1
        -1
      },
      _ => None,
      () => 1,
      _ => (),
      () => {
        visits += 1
        false
      },
    )
  }
  let outside = driver
    .mount_text_field(root.scope(), root, 12UL, TextBuffer::new(root.scope()))
    .unwrap()
  let frame = () => {
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  }
  frame()
  assert_true(driver.focus_id(outside.id()))
  frame()
  assert_false((driver.row_route().tab)(false))
  frame()
  assert_eq(visits, 0)
}
