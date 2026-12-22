///|
test "frame task storage releases captured owners once the last task is gone" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let work = FrameWork::install(driver).unwrap()
  let a = driver.root_scope().child()
  let b = driver.root_scope().child()
  assert_true(work.on_frame(a, () => true, () => ()))
  assert_true(work.on_frame(b, () => true, () => ()))
  a.dispose()
  assert_eq(work.frame_tasks.length(), 1)
  assert_true(physical_equal(work.frame_tasks[0].owner, b))
  b.dispose()
  assert_eq(work.frame_tasks.capacity(), 0)
  driver.root_scope().dispose()
  assert_false(work.on_frame(b, () => true, () => ()))
}
