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

///|
test "canceling an owner drops clipboard commands and undelivered replies" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let work = FrameWork::install(driver).unwrap()
  let callbacks : Array[(@signal.ClipboardResult) -> Unit] = []
  driver.set_clipboard_writer(Some((_, done) => callbacks.push(done)))
  let seen = []
  let a = driver.root_scope().child()
  let b = driver.root_scope().child()
  for owner in [a, b] {
    assert_true(work.copy(owner, "copy", status => seen.push(status)))
  }
  driver.flush_commands() |> ignore
  callbacks[0](Done)
  callbacks[1](Denied)
  let commands = work.commands[:]
  let replies = work.replies[:]
  b.dispose()
  assert_eq(work.commands.length(), 1)
  assert_eq(work.replies.length(), 1)
  assert_true(physical_equal(commands[1].owner, a))
  assert_true(physical_equal(replies[1].0.owner, a))
  a.dispose()
  callbacks[1](Done)
  assert_true(seen.is_empty())
  assert_eq(work.commands.capacity(), 0)
  assert_eq(work.replies.capacity(), 0)
  driver.root_scope().dispose()
}
