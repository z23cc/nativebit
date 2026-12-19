///|
test "live append and replace sids reject duplicate bindings of either kind" {
  let (driver, work) = work_fixture()
  let owner = driver.root_scope()
  work.bind_append(owner, 1U, _ => ()).unwrap() |> ignore
  work.bind_replace(owner, 2U, _ => ()).unwrap() |> ignore
  for sid in [1U, 2U] {
    assert_true(work.bind_append(owner, sid, _ => ()) is None)
    assert_true(work.bind_replace(owner, sid, _ => ()) is None)
  }
}

///|
test "closed handles and their old owner cannot disturb reused sids" {
  let (driver, work) = work_fixture()
  let old = driver.root_scope().child()
  let current = driver.root_scope().child()
  let old_append = work.bind_append(old, 1U, _ => ()).unwrap()
  let old_replace = work.bind_replace(old, 2U, _ => ()).unwrap()
  old_append.cancel(1UL)
  old_replace.cancel(1UL)
  old_append.close()
  old_replace.close()
  let seen = []
  let append = work.bind_append(current, 1U, b => seen.push(b.text)).unwrap()
  let replace = work.bind_replace(current, 2U, s => seen.push(s)).unwrap()
  old.dispose()
  assert_true(work.stream(1U) is Some(Append(a)) && physical_equal(a, append))
  assert_true(work.stream(2U) is Some(Replace(r)) && physical_equal(r, replace))
  assert_eq(append.post(1UL, 1UL, "A"), Done)
  assert_eq(replace.post(1UL, 1UL, "R"), Done)
  old_append.cancel(1UL)
  old_replace.cancel(1UL)
  assert_eq(old_append.post(2UL, 1UL, "stale"), Dropped)
  assert_eq(old_replace.post(2UL, 1UL, "stale"), Dropped)
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(seen, ["A", "R"])
}

///|
test "a callback reaches higher sids this frame and lower sids next frame" {
  let (driver, work) = work_fixture()
  let owner = driver.root_scope()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen = []
  let high = work.bind_append(owner, 3U, b => seen.push(b.text)).unwrap()
  let low = work.bind_append(owner, 1U, b => seen.push(b.text)).unwrap()
  let middle = work
    .bind_replace(owner, 2U, text => {
      seen.push(text)
      low.post(1UL, 1UL, "low") |> ignore
      high.post(1UL, 1UL, "high") |> ignore
    })
    .unwrap()
  assert_eq(middle.post(1UL, 1UL, "middle"), Done)
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["middle", "high"])
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["middle", "high", "low"])
}

///|
test "input flush runs commands but leaves posted streams for the next frame" {
  let (driver, work) = work_fixture()
  let owner = driver.root_scope()
  let seen = []
  let stream = work.bind_replace(owner, 1U, text => seen.push(text)).unwrap()
  driver.set_clipboard_writer(Some((_, done) => done(Done)))
  assert_true(work.copy(owner, "copy", _ => seen.push("command")))
  assert_eq(stream.post(1UL, 1UL, "stream"), Done)
  assert_true(driver.flush_commands())
  assert_eq(seen, ["command"])
  driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_eq(seen, ["command", "stream"])
}

///|
test "only a frame task that runs triggers a second stream delivery" {
  let (driver, work) = work_fixture()
  let owner = driver.root_scope()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let seen = []
  let low = work.bind_replace(owner, 1U, text => seen.push(text)).unwrap()
  let high = work
    .bind_replace(owner, 2U, text => {
      seen.push(text)
      low.post(1UL, 1UL, "next") |> ignore
    })
    .unwrap()
  let mut ready = false
  assert_true(
    work.on_frame(owner, () => ready, () => low.post(1UL, 2UL, "task") |> ignore),
  )
  assert_eq(high.post(1UL, 1UL, "first"), Done)
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["first"])
  ready = true
  driver.frame(shaper) |> ignore
  assert_eq(seen, ["first", "next", "task"])
}
