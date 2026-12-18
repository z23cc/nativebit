///|
fn work_fixture() -> (@signal.SceneDriver, @signal_work.FrameWork) {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  driver.mount_root(1UL) |> ignore
  (driver, @signal_work.FrameWork::install(driver).unwrap())
}

///|
test "copy activation, synchronous verdicts, and asynchronous completion order" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope().child()
  let waiting : Array[(@signal.ClipboardResult) -> Unit] = []
  let seen = []
  driver.set_clipboard_writer(
    Some(fn(text, done) {
      if text == "sync" {
        done(Done)
      } else {
        waiting.push(done)
      }
    }),
  )
  for text in ["sync", "first", "second"] {
    assert_true(work.copy(scope, text, result => seen.push((text, result))))
  }
  driver.flush_commands() |> ignore
  assert_eq(seen, [("sync", Done)])
  assert_eq(waiting.length(), 2)
  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.frame(shaper) |> ignore
  assert_false(driver.needs_frame())
  waiting[1](Denied)
  waiting[0](Unavailable)
  waiting[1](Done)
  assert_true(driver.needs_frame())
  driver.frame(shaper) |> ignore
  assert_eq(seen, [("sync", Done), ("second", Denied), ("first", Unavailable)])
  assert_true(work.copy(scope, "late", _ => seen.push(("late", Done))))
  driver.flush_commands() |> ignore
  scope.dispose()
  waiting[2](Done)
  assert_false(driver.needs_frame())
}

///|
test "disposing from a clipboard port aborts the render and later writes" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope()
  let calls = []
  let verdicts = []
  driver.set_clipboard_writer(
    Some(fn(text, done) {
      calls.push(text)
      scope.dispose()
      done(Done)
    }),
  )
  assert_true(work.copy(scope, "close", verdict => verdicts.push(verdict)))
  assert_true(work.copy(scope, "later", verdict => verdicts.push(verdict)))
  let shaper = @engine.DeterministicMetricsShaper::new()
  driver.frame(shaper) |> ignore
  driver.frame(shaper) |> ignore
  assert_eq(calls, ["close"])
  assert_eq(verdicts.length(), 0)
  assert_eq(driver.staged_frames(), 0)
}

///|
test "copy verdict callback can dispose a scope before the next command" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope().child()
  let seen = []
  driver.set_clipboard_writer(
    Some((text, done) => {
      seen.push(text)
      done(Done)
    }),
  )
  assert_true(work.copy(scope, "first", _ => scope.dispose()))
  assert_true(work.copy(scope, "second", _ => seen.push("unexpected")))
  assert_false(driver.flush_commands())
  assert_eq(seen, ["first"])
  assert_false(work.copy(scope, "late", _ => ()))
}

///|
test "scroll clamps after layout, preserves x and reports ordered results once through Retry" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope()
  let root = driver.root().unwrap()
  let scene = driver.scene()
  let layout = @engine.LayoutStyle::default()
    .with_w(Pt(100.0))
    .with_h(Pt(100.0))
  let scroll = @signal.NodeHandle::box(scope, scene, 11UL, layout={
    ..layout,
    overflow: Clip,
  })
  assert_true(root.append(scroll))
  let child = @signal.NodeHandle::box(scope, scene, 12UL, layout={
    ..layout.with_w(Pt(200.0)).with_h(Pt(200.0)),
    flex_shrink: 0.0,
  })
  assert_true(scroll.append(child))
  assert_true(root.append(@signal.NodeHandle::box(scope, scene, 13UL, layout~)))
  for _ in 0..<2 {
    assert_true(
      root.append(@signal.NodeHandle::box(scope, scene, 14UL, layout~)),
    )
  }
  let results = []
  let copied = []
  driver.set_clipboard_writer(
    Some((text, done) => {
      copied.push(text)
      done(Done)
    }),
  )
  assert_true(work.copy(scope, "once", _ => ()))
  for (key, y) in [(11UL, 900.0), (99UL, 20.0), (13UL, 20.0), (14UL, 20.0)] {
    assert_true(
      work.scroll_to(scope, key, y, result => results.push((key, result))),
    )
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let color = @nb.Color::rgb(0, 0, 0)
  assert_true(driver.begin_frame(900.0, 600.0, 1.0, color, shaper) is Staged(_))
  assert_eq(scene.scroll_offset_d(scroll.id()), Some((0.0, 100.0)))
  assert_eq(results.length(), 0)
  driver.on_submit_result(Retry)
  assert_true(
    driver.begin_frame(900.0, 600.0, 1.0, color, shaper) is HeldForRetry,
  )
  assert_eq(copied, ["once"])
  assert_eq(results.length(), 0)
  driver.on_submit_result(Accepted)
  scene.set_scroll_offset_d(scroll.id(), 15.0, 100.0)
  assert_true(
    work.scroll_to(scope, 11UL, 40.0, result => results.push((11UL, result))),
  )
  driver.frame(shaper) |> ignore
  assert_eq(scene.scroll_offset_d(scroll.id()), Some((15.0, 40.0)))
  assert_eq(results, [
    (11UL, Done),
    (99UL, MissingTarget),
    (13UL, MissingTarget),
    (14UL, MissingTarget),
  ])
  driver.frame(shaper) |> ignore
  driver.frame(shaper) |> ignore
  assert_eq(results.length(), 5)
  assert_eq(results[4], (11UL, Done))
  assert_eq(copied, ["once"])
}

///|
test "append backpressure, gap, sequence zero, reset and unavailable delivery" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen : Array[@signal_work.AppendChunk] = []
  let stream = work.bind_append(scope, chunk => seen.push(chunk)).unwrap()
  let results = []
  let collect = result => results.push(result)
  assert_true(work.append(scope, Some(stream), 1UL, 0UL, "zero", collect))
  assert_true(work.append(scope, None, 1UL, 1UL, "unbound", collect))
  assert_true(work.append(scope, Some(stream), 1UL, 1UL, "A", collect))
  assert_true(work.append(scope, Some(stream), 1UL, 2UL, "B", collect))
  driver.frame(shaper) |> ignore
  assert_eq(results, [Dropped, Unavailable, Done, Backpressured])
  driver.frame(shaper) |> ignore
  assert_eq(seen, [
    { epoch: 1UL, seq: 1UL, text: "A", reset: false, missing_before: false, },
  ])
  assert_true(work.append(scope, Some(stream), 1UL, 2UL, "B", collect))
  driver.frame(shaper) |> ignore
  driver.frame(shaper) |> ignore
  assert_eq(seen[1].text, "B")
  assert_true(work.append(scope, Some(stream), 1UL, 4UL, "D", collect))
  driver.frame(shaper) |> ignore
  driver.frame(shaper) |> ignore
  assert_eq(results[5], Gap(3UL))
  assert_eq(seen[2], {
    epoch: 1UL,
    seq: 4UL,
    text: "D",
    reset: false,
    missing_before: true,
  })
  assert_true(work.append(scope, Some(stream), 2UL, 1UL, "new", collect))
  driver.frame(shaper) |> ignore
  driver.frame(shaper) |> ignore
  assert_eq(seen[3], {
    epoch: 2UL,
    seq: 1UL,
    text: "new",
    reset: true,
    missing_before: false,
  })
}

///|
test "append cancellation drops queued data and scope close drops late posts" {
  let (driver, work) = work_fixture()
  let scope = driver.root_scope().child()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen = []
  let stream = work.bind_append(scope, chunk => seen.push(chunk.text)).unwrap()
  let results = []
  assert_true(
    work.append(scope, Some(stream), 1UL, 1UL, "discard", result => {
      results.push(result)
    }),
  )
  assert_true(
    work.cancel_through(scope, Some(stream), 1UL, result => results.push(result)),
  )
  driver.frame(shaper) |> ignore
  assert_eq(results, [Done, Done])
  assert_eq(stream.post(1UL, 2UL, "late"), Dropped)
  assert_eq(stream.post(2UL, 1UL, "kept"), Done)
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["kept"])
  assert_eq(stream.post(2UL, 2UL, "queued"), Done)
  scope.dispose()
  assert_eq(stream.post(3UL, 1UL, "closed"), Dropped)
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["kept"])
}
