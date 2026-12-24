///|
fn note(id : String) -> @notify.Notice {
  {
    id,
    title: "<title>",
    body: "hello & 你好",
    actions: [Button("open", "Open"), Reply("reply", "Reply")],
  }
}

///|
test "only Request grants, denied is a typed result, UUID replacement and withdrawal" {
  let id = "12345678-1234-5678-9abc-000000000000"
  let n = note(id)
  let log = []
  let api = @notify.fake(Undecided, (op, s) => log.push((op, s)))
  let seen = []
  let done = r => seen.push(r)
  (api.permission.call)(Read, done) |> ignore
  (api.show.call)(n, done) |> ignore
  assert_true(log.map(p => p.0) == [0, 2])
  (api.permission.call)(Request, done) |> ignore
  (api.show.call)(n, done) |> ignore
  (api.show.call)({ ..n, title: "second", }, done) |> ignore
  let denied = @notify.fake(Denied, (_, _) => ())
  (denied.permission.call)(Request, done) |> ignore
  (denied.show.call)(n, done) |> ignore
  assert_true(
    seen
    is [
      Ok(Undecided),
      Ok(Undecided),
      Ok(Granted),
      Ok(Granted),
      Ok(Granted),
      Ok(Denied),
      Ok(Denied),
    ],
  )
  assert_true(
    log[3].1 ==
    id +
    "\u0000<title>\u0000hello & 你好\u0000b\u0000open\u0000Open\u0000r\u0000reply\u0000Reply",
  )
  (api.withdraw.call)(One(id), _ => ()) |> ignore
  (api.withdraw.call)(All, _ => ()) |> ignore
  (api.close)()
  (api.close)()
  assert_true(log.map(p => p.0) == [0, 2, 1, 2, 2, 3, 4, 4])
}

///|
test "invalid notification fields are rejected before submission" {
  let api = @notify.fake(Granted, (_, _) => abort("unexpected submit"))
  let n = note("id")
  for
    bad in [
      note(""),
      note("a/b"),
      note("a".repeat(65)),
      { ..n, title: "", },
      { ..n, title: "x".repeat(129), },
      { ..n, body: "\u0000", },
      { ..n, body: "x".repeat(1025), },
      { ..n, actions: [Button("x", "1"), Reply("x", "2")], },
      { ..n, actions: [Button("x", "x".repeat(49))], },
      { ..n, actions: [Button("x", "1"), Button("y", "2"), Button("z", "3")], },
    ] {
    let err = Ref(false)
    (api.show.call)(bad, r => err.val = r is Err(Invalid)) |> ignore
    assert_true(err.val)
  }
}

///|
test "32 slots, replace at capacity, withdraw releases one and all" {
  let api = @notify.fake(Granted, (_, _) => ())
  let r = Ref(false)
  let push = id => {
    (api.show.call)(note(id), result => r.val = result is Ok(Granted)) |> ignore
    r.val
  }
  for i in 0..<32 {
    assert_true(push(i.to_string()))
  }
  assert_false(push("full"))
  assert_true(push("1"))
  (api.withdraw.call)(One("1"), _ => ()) |> ignore
  assert_true(push("x".repeat(64)))
  (api.withdraw.call)(All, _ => ()) |> ignore
  assert_true(push("new"))
}

///|
test "unsupported replies, cancellation, reentrancy and close with pending response" {
  let pending = []
  let seen = []
  let api = @notify.connect(Available, false, (_, _, f) => pending.push(f), () => {
    ()
  })
  let done = e => seen.push(e)
  assert_true(api.replies is Unsupported)
  (api.show.call)(note("one"), done) |> ignore
  let cancel = (api.permission.call)(Read, done)
  cancel()
  (api.permission.call)(Request, done) |> ignore
  pending[0](Ok(1))
  (api.permission.call)(Read, done) |> ignore
  (api.close)()
  pending[1](Ok(1))
  (api.permission.call)(Read, done) |> ignore
  assert_true(seen is [Err(Absent(Unsupported)), Err(Busy), Err(Closed)])
}
