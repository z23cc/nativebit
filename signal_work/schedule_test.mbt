///|
test "frame task advances once even through Retry and pauses when occluded" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope().child()
  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.frame(shaper) |> ignore
  assert_false(driver.needs_frame())
  let mut remaining = 3
  assert_true(
    work.on_frame(scope, () => remaining > 0, () => {
      remaining -= 1
      driver.scene().mark_dirty(@engine.dirty_paint)
    }),
  )
  assert_true(driver.needs_frame())
  let color = @nb.Color::rgb(0, 0, 0)
  assert_true(driver.begin_frame(900.0, 600.0, 1.0, color, shaper) is Staged(_))
  driver.on_submit_result(Retry)
  assert_true(
    driver.begin_frame(900.0, 600.0, 1.0, color, shaper) is HeldForRetry,
  )
  assert_eq(remaining, 2)
  driver.on_submit_result(Accepted)
  driver.set_occluded(true)
  assert_false(driver.needs_frame())
  driver.frame(shaper) |> ignore
  assert_eq(remaining, 2)
  driver.set_occluded(false)
  assert_true(driver.needs_frame())
  driver.frame(shaper) |> ignore
  assert_eq(remaining, 1)
  scope.dispose()
  assert_false(driver.needs_frame())
}

///|
test "stream updates and cancellation precede frame tasks, which precede commands" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut pending = "initial"
  let results = []
  let stream = work
    .bind_append(scope, 1U, chunk => pending = chunk.text)
    .unwrap()
  driver.set_clipboard_writer(
    Some((text, done) => {
      results.push(text)
      done(Done)
    }),
  )
  assert_true(
    work.on_frame(scope, () => pending != "", () => {
      work.copy(scope, pending, _ => ()) |> ignore
      pending = ""
    }),
  )
  assert_eq(stream.post(1UL, 1UL, "retracted"), Done)
  stream.cancel(1UL)
  driver.frame(shaper) |> ignore
  assert_eq(results, ["initial"])
  assert_eq(stream.post(2UL, 1UL, "external"), Done)
  driver.frame(shaper) |> ignore
  assert_eq(results, ["initial", "external"])
}

///|
test "stream disposal ends the batch before task polls and frame steps" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope().child()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let released = []
  let ran = []
  let stream : @signal_work.ScopedStreams[Int32, String, Unit, Unit] = work
    .streams(scope, 1, handle => released.push(handle), (_, _) => {
      scope.dispose()
    })
    .unwrap()
  let task : @signal_work.ScopedTasks[Int32, String] = work
    .tasks(driver.root_scope(), 1, _ => (), (_, _) => ran.push("poll"))
    .unwrap()
  assert_true(task.start(1, () => 19))
  assert_eq(task.post(1, Event("pending")), Accepted)
  assert_true(
    work.on_frame(driver.root_scope(), () => ran.length() < 2, () => {
      ran.push("step")
    }),
  )
  assert_true(stream.start(1, () => 17))
  assert_eq(stream.post(1, Data(1UL, "dispose")), Accepted)
  driver.frame(shaper) |> ignore
  assert_eq(released, [17])
  assert_eq(ran.length(), 0)
  assert_eq(driver.staged_frames(), 0)
  assert_eq(stream.post(1, Data(2UL, "late")), Dropped)
  assert_false(stream.start(2, () => 18))
  driver.frame(shaper) |> ignore
  assert_eq(ran, ["poll", "step"])
}

///|
test "closing a held root drops work and retires deferred node cleanup on settlement" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let color = @nb.Color::rgb(0, 0, 0)
  assert_true(driver.begin_frame(900.0, 600.0, 1.0, color, shaper) is Staged(_))
  let pending = []
  assert_true(work.copy(scope, "closed", result => pending.push(result)))
  scope.dispose()
  assert_true(driver.graph().deferred_cleanups() > 0)
  driver.on_submit_result(Accepted)
  assert_true(driver.needs_frame())
  assert_true(driver.frame(shaper) is NoRoot)
  assert_eq(driver.graph().deferred_cleanups(), 0)
  assert_eq(pending.length(), 0)
  assert_false(driver.needs_frame())
}

///|
test "an unmounted driver leaves host wait unchanged even with an expired task" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let owner = driver.root_scope()
  let mounted = owner.child()
  assert_true(driver.mount_root_in(mounted, 1UL) is Some(_))
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let seen = []
  let tasks : @signal_work.ScopedTasks[Unit, String] = work
    .tasks(owner, 1, _ => (), (_, update) => seen.push(update))
    .unwrap()
  assert_true(tasks.start(1, () => (), timeout=(5UL, "expired")))
  driver.set_frame_time(10UL)
  assert_eq(driver.work_wait_ms(10UL, 250), 0)
  mounted.dispose()
  assert_false(driver.needs_frame())
  assert_eq(driver.work_wait_ms(10UL, 250), 250)
  assert_eq(driver.work_wait_ms(10UL, -1), -1)
  assert_true(driver.frame(@engine.DeterministicMetricsShaper::new()) is NoRoot)
  assert_eq(seen.length(), 0)
}
