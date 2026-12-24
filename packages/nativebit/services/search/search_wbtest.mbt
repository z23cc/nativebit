///|
test "search validates the entire batch in UTF-8 before submitting to the host" {
  let sent = []
  let port = connect((op, text, done) => {
    sent.push((op, text))
    done(Ok(()))
    () => ()
  })
  let item : Item = {
    id: "海".repeat(170) + "ab",
    group: "g",
    title: "a".repeat(1024),
    text: "x".repeat(65536),
    keywords: ["a", "海"],
    thumbnail: Some(Bytes::make(262144, 0)),
    expires: Some(1234),
  }
  let mut invalid = 0
  let bad : Array[Request] = [
    Index([item, { ..item, id: item.id + "a", }]),
    Index([{ ..item, group: "", }]),
    Index([{ ..item, title: item.title + "a", }]),
    Index([{ ..item, text: item.text + "a", }]),
    Index([{ ..item, thumbnail: Some(Bytes::make(262145, 0)), }]),
    Index(Array::make(1001, item)),
    Delete([""]),
    Delete(Array::make(1001, "a")),
    DeleteGroup("海".repeat(171)),
  ]
  for r in bad {
    (port.call)(r, result => if result is Err(Invalid) { invalid += 1 })
    |> ignore
  }
  assert_eq(invalid, bad.length())
  assert_true(sent.is_empty())
  for r in [Index([item]), Delete(Array::make(1000, "a")), DeleteGroup("g")] {
    (port.call)(r, _ => ()) |> ignore
  }
  assert_eq(sent.map(p => p.0), [0, 1, 2])
  assert_true(sent[0].1.contains("海"))
  assert_true((unsupported().status)() is Unsupported)
}

///|
test "cancelled and closed search tickets drop posted and late completions" {
  let pump = @services.Pump::new()
  let ids = []
  let posted = []
  let port = connect((_, _, done) => {
    pump.submit(id => ids.push(id), _ => Ok(()), done)
  })
  let mut calls = 0
  let cancel = (port.call)(DeleteGroup("g"), _ => calls += 1)
  cancel()
  pump.finish(ids[0], 0)
  for _ in 0..<2 {
    (port.call)(Delete(["x"]), _ => calls += 1) |> ignore
  }
  pump.finish(ids[1], 0, post=f => posted.push(f))
  pump.close()
  pump.finish(ids[2], 0)
  posted[0]()
  assert_eq(calls, 0)
}
