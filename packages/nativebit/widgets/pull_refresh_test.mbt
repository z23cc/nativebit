///|
test "pull only on release" {
  let f = fx()
  let l = feed(f, f.scope.signal(20))
  let mut calls = 0
  let replies : Array[() -> Unit] = []
  let read = l.scroll.pull_refresh(threshold=50, done => {
    calls += 1
    replies.push(done)
  })
  f.frame()
  f.driver.push_scroll(8, 8, 0, -20, phase=Began, precise=true) |> ignore
  assert_eq(read(), (0.4, false))
  assert_eq(calls, 0)
  f.driver.push_scroll(8, 8, 0, -50, phase=Changed, precise=true) |> ignore
  assert_eq(calls, 0)
  f.driver.push_scroll(8, 8, 0, 0, phase=Ended, precise=true) |> ignore
  assert_eq(calls, 1)
  assert_eq(read(), (1.0, true))
  for _ in 0..<2 {
    f.driver.push_scroll(8, 8, 0, -70, phase=Began, precise=true) |> ignore
    f.driver.push_scroll(8, 8, 0, 0, phase=Ended, precise=true) |> ignore
  }
  assert_eq(calls, 1)
  replies[0]()
  assert_eq(read(), (0.0, false))
  f.driver.push_scroll(8, 8, 0, 0, phase=Began, precise=true) |> ignore
  f.driver.push_scroll(8, 8, 0, -70, phase=Changed, precise=true) |> ignore
  f.driver.push_scroll(8, 8, 0, 0, phase=Ended, precise=true) |> ignore
  replies[0]()
  assert_eq(read(), (1.0, true))
  replies[1]()
}

///|
test "neither wheel, short pull, reversal, momentum nor cancel requests a refresh" {
  let f = fx()
  let l = feed(f, f.scope.signal(20))
  let mut calls = 0
  let read = l.scroll.pull_refresh(_ => calls += 1)
  f.frame()
  for precise in [false, true] {
    f.driver.push_scroll(8, 8, 0, -90, precise~) |> ignore
  }
  for
    (dy, back, phase) in [
      (-32.0F, 0.0F, @engine.ScrollPhase::Ended),
      (-90, 40, Ended),
      (-90, 0, Cancelled),
    ] {
    f.driver.push_scroll(8, 8, 0, dy, phase=Began, precise=true) |> ignore
    f.driver.push_scroll(8, 8, 0, back, phase=Changed, precise=true) |> ignore
    f.driver.push_scroll(8, 8, 0, 0, phase~, precise=true) |> ignore
    assert_eq(read(), (0.0, false))
  }
  f.driver.push_scroll(8, 8, 0, -90, momentum=Began, precise=true) |> ignore
  f.driver.push_scroll(8, 8, 0, 0, momentum=Ended, precise=true) |> ignore
  assert_eq(calls, 0)
}
