///|
test "scope cancellation, late work and teardown never deliver twice" {
  let p = @services.Pump::new()
  let requests = []
  let replies = []
  let start = () => {
    p.submit(id => requests.push(id), code => Ok(code), r => replies.push(r))
  }
  let off = start()
  off()
  off()
  start() |> ignore
  start() |> ignore
  for ticket in [requests[0], requests[1], requests[1]] {
    p.finish(ticket, 7)
  }
  assert_true(replies is [Ok(7)])
  p.close()
  p.close()
  p.finish(requests[2], 8)
  start() |> ignore
  assert_eq(requests.length(), 3)
  assert_true(replies is [Ok(7), Err(Closed)])
}

///|
test "cancellation reserves space for the native completion" {
  let p = @services.Pump::new()
  let tickets = []
  let busy = Ref(0)
  for _ in 0..<65 {
    let off = p.submit(i => tickets.push(i), n => Ok(n), r => {
      if r is Err(Busy) {
        busy.val += 1
      }
    })
    off()
  }
  assert_eq(tickets.length(), 64)
  assert_eq(busy.val, 1)
  p.finish(tickets[0], 0)
  p.submit(i => tickets.push(i), n => Ok(n), _ => ()) |> ignore
  assert_eq(tickets.length(), 65)
}

///|
test "100 lost posts do not occupy tickets, queued posts respect cancellation and close" {
  let p = @services.Pump::new()
  let replies = []
  let posted : Array[() -> Unit] = []
  let call = (post : (() -> Unit) -> Unit) => {
    p.submit(id => p.finish(id, 3, post~), n => Ok(n), r => replies.push(r))
  }
  for _ in 0..<100 {
    call(_ => ()) |> ignore
  }
  let cancel = call(f => posted.push(f))
  cancel()
  posted[0]()
  assert_true(replies.is_empty())
  call(f => {
    f()
    f()
  })
  |> ignore
  assert_true(replies is [Ok(3)])
  call(f => posted.push(f)) |> ignore
  p.close()
  posted[1]()
  assert_true(replies is [Ok(3)])
}
