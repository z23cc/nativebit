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

///|
test "silent and normal notices share IDs and quota, history survives withdrawal" {
  let ids = Ref("old\nnew")
  let ops = []
  let center = @notify.connect_center(
    Available,
    false,
    (op, _, done) => {
      ops.push(op)
      done(Ok(if op == 8 { 2 } else { 1 }))
    },
    () => (),
    history=Some(() => ids.val),
    focus=true,
  )
  let post = (id : String) => @notify.Notice::{
    id,
    title: "t",
    body: "",
    actions: [],
  }
  let results = []
  for i in 0..<32 {
    (center.silent.call)(post(i.to_string()), r => results.push(r)) |> ignore
  }
  let notes = center.notifications
  (notes.show.call)(post("0"), r => results.push(r)) |> ignore
  (notes.show.call)(post("33"), r => results.push(r)) |> ignore
  assert_true(results[32] is Ok(Granted))
  assert_true(results[33] is Err(Busy))
  let history = []
  (notes.withdraw.call)(All, _ => ()) |> ignore
  (center.delivered.call)((), r => history.push(r)) |> ignore
  assert_true(history is [Ok(["old", "new"])])
  ids.val = "invalid\n"
  (center.delivered.call)((), r => history.push(r)) |> ignore
  assert_true(history[1] is Err(Invalid))
  let policy = []
  (center.interruptions.call)((), r => policy.push(r)) |> ignore
  assert_true(policy is [Ok(false)])
  (center.clear_history.call)((), _ => ()) |> ignore
  assert_eq(ops[31:].to_owned(), [6, 2, 4, 9, 9, 8, 7])
  (notes.close)()
  (center.silent.call)(post("1"), r => results.push(r)) |> ignore
  assert_true(results[34] is Err(Closed))
}

///|
test "no system history or focus API is distinct from an empty list and permission" {
  let center = @notify.connect_center(
    Available,
    false,
    (_, _, _) => abort("no request"),
    () => (),
    history=None,
    focus=false,
  )
  assert_true((center.delivered.status)() is Unsupported)
  assert_true((center.clear_history.status)() is Unsupported)
  assert_true((center.interruptions.status)() is Unsupported)
}
