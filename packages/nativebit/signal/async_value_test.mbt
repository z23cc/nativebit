///|
priv enum LoadError {
  Offline
  Missing
}

///|
test "batch and refetch supersede replies immediately, even from cancellation" {
  let g = @signal.Graph::new()
  let sc = @signal.Scope::root(g)
  let source = sc.signal(0)
  let unrelated = sc.signal(false)
  let starts = []
  let runs : Array[@signal.Load[Int32, LoadError]] = []
  let stops = []
  let value = sc.async_value(run => {
    let id = source.get()
    starts.push(id)
    if id < 0 {
      run.skip()
    } else {
      runs.push(run)
      run.on_cancel(() => {
        unrelated.get() |> ignore
        stops.push(id)
        run.finish(Ok(500))
      })
    }
  })
  assert_true(value.get() is Loading(None, None))
  g.batch(() => {
    source.set(1)
    source.set(2)
    runs[0].finish(Ok(42))
  })
  assert_eq(starts, [0, 2])
  assert_eq(stops, [0])
  assert_true(value.get() is Loading(None, None))
  g.batch(() => unrelated.set(true))
  runs[1].progress(0.0 / 0.0)
  runs[1].progress(1.0 / 0.0)
  assert_true(value.get() is Loading(None, None))
  runs[1].progress(-1)
  assert_true(value.get() is Loading(None, Some(0.0)))
  runs[1].progress(3)
  assert_true(value.get() is Loading(None, Some(1.0)))
  g.batch(() => {
    value.refetch()
    runs[1].finish(Err(Offline))
  })
  assert_eq(starts, [0, 2, 2])
  assert_eq(stops, [0, 2])
  runs[0].finish(Ok(10))
  assert_true(value.get() is Loading(None, None))
  value.set(12)
  runs[2].finish(Ok(11))
  assert_true(value.get() is Ready(12))
  assert_eq(stops, [0, 2, 2])
  g.batch(() => value.refetch())
  runs[3].progress(0.3)
  assert_true(value.get() is Loading(Some(12), Some(0.3)))
  runs[3].finish(Err(Missing))
  runs[3].finish(Ok(88))
  assert_true(value.get() is Failed(Missing, Some(12)))
  g.batch(() => source.set(-1))
  assert_true(value.get() is Idle)
  g.batch(() => source.set(3))
  assert_true(value.get() is Loading(None, None))
  sc.dispose()
  runs[4].finish(Ok(22))
  runs[4].progress(0.1)
  value.set(3)
  g.batch(() => value.refetch())
  assert_true(value.get() is Loading(None, None))
  assert_eq(stops, [0, 2, 2, 3])
  assert_eq(g.live_subscriptions(), 0)
}

///|
test "refetch in start rejects that run's immediate result, never recurses" {
  let g = @signal.Graph::new()
  let sc = @signal.Scope::root(g)
  let mut n = 0
  let mut stops = 0
  let again : Ref[() -> Unit] = Ref(() => ())
  let value : @signal.AsyncValue[Int32, String] = sc.async_value(run => {
    n += 1
    if n == 2 {
      (again.val)()
      run.on_cancel(() => stops += 1)
      run.finish(Ok(99))
    } else if n == 1 {
      run.finish(Ok(1))
    }
  })
  assert_true(value.get() is Ready(1))
  again.val = () => value.refetch()
  g.batch(() => value.refetch())
  assert_eq((n, stops), (3, 1))
  assert_true(value.get() is Loading(Some(1), None))
  sc.dispose()
}

///|
test "only a real change behind a memo invalidates a pending answer" {
  let g = @signal.Graph::new()
  let sc = @signal.Scope::root(g)
  let raw = sc.signal(0)
  let group = sc.memo(() => raw.get() / 10)
  let runs : Array[@signal.Load[Int32, String]] = []
  let value = sc.async_value(run => {
    group.get() |> ignore
    runs.push(run)
  })
  g.batch(() => {
    raw.set(2)
    runs[0].finish(Ok(1))
  })
  assert_true(value.get() is Ready(1))
  g.batch(() => value.refetch())
  g.batch(() => {
    raw.set(12)
    runs[1].finish(Ok(2))
  })
  assert_true(value.get() is Loading(Some(1), None))
  assert_eq(runs.length(), 3)
  sc.dispose()
}

///|
test "a thousand restarts leave no scopes, subscriptions or effects" {
  let g = @signal.Graph::new()
  let root = @signal.Scope::root(g)
  let source = root.signal(0)
  let sc = root.child()
  let mut stops = 0
  let value : @signal.AsyncValue[Int32, String] = sc.async_value(run => {
    source.get() |> ignore
    run.on_cancel(() => stops += 1)
  })
  sc.effect(() => value.get() |> ignore)
  let baseline = (g.live_scopes(), g.live_subscriptions(), sc.cleanup_count())
  for i in 1..<1001 {
    g.batch(() => source.set(i))
  }
  assert_eq(
    (g.live_scopes(), g.live_subscriptions(), sc.cleanup_count()),
    baseline,
  )
  source.set(1001)
  sc.dispose()
  assert_eq(stops, 1001)
  assert_eq(g.live_scopes(), 1)
  assert_eq(g.live_subscriptions(), 0)
  assert_eq(g.pending_effects(), 0)
  assert_eq(g.flush(), 0)
  root.dispose()
  assert_eq(g.live_scopes(), 0)
}
