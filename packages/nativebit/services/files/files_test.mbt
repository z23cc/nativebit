///|
test "invalid paths and byte budgets never enter the worker" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let sent = []
  let port = @files.fake((_, q, _) => sent.push(q))
  let errors = []
  let done = fn(r : Result[Unit, @files.Failure]) {
    if r is Err(e) {
      errors.push(e)
    }
  }
  for name in ["", "tmp\u0000x"] {
    port.remove(sc, name, done) |> ignore
    port.rename(sc, "a", name, done) |> ignore
  }
  port.write(sc, "a", b"\x00\xff", done, max_bytes=1) |> ignore
  port.read(
    sc,
    "a",
    fn(r) { if r is Err(e) { errors.push(e) } },
    max_bytes=3,
    length=4,
  )
  |> ignore
  port.read(
    sc,
    "a",
    fn(r) { if r is Err(e) { errors.push(e) } },
    max_bytes=3,
    offset=-1L,
  )
  |> ignore
  port.list(
    sc,
    "a",
    fn(r) { if r is Err(e) { errors.push(e) } },
    max_bytes=3,
    count=0,
  )
  |> ignore
  assert_eq(errors, [
    Invalid,
    Invalid,
    Invalid,
    Invalid,
    Limit,
    Limit,
    Invalid,
    Invalid,
  ])
  assert_true(sent.is_empty())
  assert_eq(sc.child_count(), 0)
}

///|
test "read ranges, explicit cancel, scope teardown and duplicate replies" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let asks = []
  let sends = []
  let port = @files.fake((_, q, send) => {
    asks.push(q)
    sends.push(send)
  })
  let values = []
  let done = r => values.push(r)
  let cancel = port.read(
    sc,
    "x",
    done,
    max_bytes=4,
    length=3,
    offset=4294967296L,
  )
  assert_true(
    asks[0] is { action: "range", offset: 4294967296L, max_bytes: 3, .. },
  )
  cancel()
  cancel()
  sends[0](Err(Io))
  port.read(sc, "x", done, max_bytes=2) |> ignore
  sends[1](Ok((b"\x00\xff", "", false)))
  sends[1](Err(Io))
  assert_eq(sc.child_count(), 0)
  port.read(sc, "x", done, max_bytes=2) |> ignore
  sc.dispose()
  sends[2](Err(Io))
  port.read(sc, "x", done, max_bytes=2) |> ignore
  assert_eq(asks.length(), 3)
  assert_eq(values, [Ok(b"\x00\xff")])
}

///|
test "listing keeps one ticket, pages pull once, late pages cannot revive a closed scope" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let ids = []
  let sends = []
  let closed = []
  let port = @files.fake(
    (id, _, send) => {
      ids.push(id)
      sends.push(send)
    },
    cancel=id => closed.push(id),
  )
  let pages = []
  port.list(
    sc,
    "a",
    fn(reply) { if reply is Ok(page) { pages.push(page) } },
    count=2,
    max_bytes=64,
  )
  |> ignore
  sends[0](Ok((b"", "d目录\u0000fline\nname", true)))
  assert_eq(pages[0].entries.map(e => e.name), ["目录", "line\nname"])
  assert_eq(ids, [1])
  let next = pages[0].next.unwrap()
  next()
  next()
  assert_eq(ids, [1, 1])
  sends[1](Ok((b"", "llink", true)))
  sc.dispose()
  pages[1].next.unwrap()()
  assert_eq(ids, [1, 1])
  assert_eq(closed, [1])
}

///|
test "a link answers with its own text and an ordinary file with Invalid" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let port = @files.fake((id, q, send) => {
    assert_eq(q.action, "link") catch {
      _ => abort("wrong request")
    }
    send(
      if id == 1 {
        Ok((b"", "../gone/文档", false))
      } else {
        Err(@files.failure(-1))
      },
    )
  })
  let seen = []
  port.link_target(sc, "a", r => seen.push(r)) |> ignore
  port.link_target(sc, "b", r => seen.push(r)) |> ignore
  port.link_target(sc, "", r => seen.push(r)) |> ignore
  assert_eq(seen, [Ok("../gone/文档"), Err(Invalid), Err(Invalid)])
  assert_eq(sc.child_count(), 0)
}

///|
test "watch rearms after delivery and cancellation in the callback wins" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  let sends = []
  let changes = []
  let port = @files.fake((_, _, send) => sends.push(send))
  port.watch(sc, "a", fn(r) {
    changes.push(r)
    if changes.length() == 2 {
      sc.dispose()
    }
  })
  |> ignore
  sends[0](Ok((b"", "old\u0000new", true)))
  sends[1](Ok((b"", "", true)))
  sends[0](Err(Missing))
  assert_eq(changes, [Ok(Paths(["old", "new"])), Ok(Rescan)])
  assert_eq(sends.length(), 2)
}
