///|
test "each window removes exactly its own listener" {
  let source = Source::new(decode("de\nDE\n1\n1\n100\n0\n0").unwrap())
  let a = @signal.Scope::root(@signal.Graph::new())
  let b = a.child()
  source.watch(a) |> ignore
  source.watch(b) |> ignore
  assert_eq(source.listeners.length(), 2)
  assert_eq(source.reader.windows.length(), 2)
  b.dispose()
  assert_eq(source.listeners.length(), 1)
  assert_eq(source.reader.windows.length(), 1)
  a.dispose()
  assert_eq(source.listeners.length(), 0)
  assert_eq(source.reader.windows.length(), 0)
}

///|
test "wall alarm follows clock changes once and releases all observers" {
  let source = Source::new(decode("en\nUS\n7\n0\n100\n0\n0").unwrap())
  let graph = @signal.Graph::new()
  let driver = @signal.SceneDriver::new(graph)
  let sc = @signal.Scope::root(graph)
  let clock = source.clock(sc)
  let mut now = 1000L
  let mut reads = 0
  let mut fired = 0
  source.deadline(
    sc,
    driver,
    2000L,
    now_ms=() => {
      reads += 1
      now
    },
    () => fired += 1,
  )
  graph.flush() |> ignore
  source.publish_clock("America/New_York\nM/d/yy")
  source.publish_clock("America/New_York\nM/d/yy")
  graph.flush() |> ignore
  assert_eq(clock.get().revision, 1)
  assert_eq(reads, 2)
  assert_eq(clock.get().short_date_pattern, Some("M/d/yy"))
  now = 500L
  source.publish_clock("America/New_York\nM/d/yy", adjusted=true)
  graph.flush() |> ignore
  assert_eq(fired, 0)
  assert_eq(reads, 3)
  now = 2500L
  source.publish_clock("Europe/Paris\n", adjusted=true)
  graph.flush() |> ignore
  assert_eq(fired, 1)
  assert_eq(clock.get().zone, Some("Europe/Paris"))
  assert_eq(clock.get().short_date_pattern, None)
  source.publish_clock("Europe/Paris\n", adjusted=true)
  graph.flush() |> ignore
  assert_eq(fired, 1)
  sc.dispose()
  assert_true(source.clocks.is_empty())
}

///|
test "deadlines recheck the wall before firing and leave no idle wake" {
  let source = Source::new(decode("en\nUS\n7\n0\n100\n0\n0").unwrap())
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
    )
    .unwrap()
  let scope = root.scope().child()
  let mut now = 1000L
  let mut calls = 0
  fn frame(at : UInt64) -> Unit {
    driver.set_frame_time(at)
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  }
  source.deadline(scope, driver, 1100L, now_ms=() => now, () => calls += 1)
  frame(100UL)
  frame(100UL)
  assert_eq(driver.work_wait_ms(100UL, -1), 100)
  now = 1050L
  frame(200UL)
  assert_eq(calls, 0)
  frame(200UL)
  assert_eq(driver.work_wait_ms(200UL, -1), 50)
  now = 1100L
  frame(250UL)
  assert_eq(calls, 1)
  assert_eq(driver.work_wait_ms(250UL, -1), -1)
  source.deadline(scope, driver, 1200L, now_ms=() => now, () => calls += 1)
  frame(300UL)
  scope.dispose()
  now = 1600L
  frame(800UL)
  assert_eq(calls, 1)
  assert_eq(driver.work_wait_ms(800UL, -1), -1)
}
