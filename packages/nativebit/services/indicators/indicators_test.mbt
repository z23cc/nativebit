///|
test "independent indicator operations, bounds, clearing and close" {
  let sent = []
  let ui = @indicators.fake((op, n) => sent.push((op, n)))
  let errors = []
  let done = r => if r is Err(e) { errors.push(e) }
  (ui.badge.call)(-1, done) |> ignore
  (ui.progress.call)(Some(-1), done) |> ignore
  (ui.progress.call)(Some(101), done) |> ignore
  (ui.badge.call)(99, done) |> ignore
  (ui.progress.call)(Some(0), done) |> ignore
  (ui.progress.call)(Some(100), done) |> ignore
  (ui.progress.call)(None, done) |> ignore
  (ui.attention.call)(true, done) |> ignore
  (ui.attention.call)(false, done) |> ignore
  (ui.close)()
  (ui.close)()
  (ui.badge.call)(0, done) |> ignore
  let web = @indicators.connect(true, false, (_, _, _) => {
    abort("unexpected send")
  })
  (web.attention.call)(true, done) |> ignore
  assert_true(
    errors is [Invalid, Invalid, Invalid, Closed, Absent(Unsupported)],
  )
  assert_true(
    sent == [(0, 99), (1, 0), (1, 100), (1, -1), (2, 1), (2, 0), (3, 0)],
  )
}
