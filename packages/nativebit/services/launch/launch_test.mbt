///|
test "cold FIFO, explicit schemes, files, cwd, reopen, overflow and late callbacks" {
  let q = [
    "uWEB+notes://one", "uother://bad", "f/a b\u0000/second", "a/tmp\u0000--nb-url\u0000web+notes://two",
    "a/tmp\u0000--nb-file\u0000C:\\foo.bar", "a/tmp\u0000a b\u0000\u0000end", "a/home",
    "r", "v", "!",
  ]
  let source = @launch.Source::new(
    () => if q.is_empty() { "" } else { q.remove(0) },
    ["web+notes"],
  )
  let log = []
  source.drain()
  assert_eq(q.length(), 10)
  let cancel = (source.events().listen)(e => log.push(e))
  assert_true(
    log ==
    [
      Url("WEB+notes://one"),
      Files(["/a b", "/second"]),
      Url("web+notes://two"),
      Files(["C:\\foo.bar"]),
      Args(["a b", "", "end"], "/tmp"),
      Args([], "/home"),
      Reopen(false),
      Reopen(true),
      Overflow,
    ],
  )
  cancel()
  cancel()
  q.push("uweb+notes://late")
  source.drain()
  let off = (source.events().listen)(e => log.push(e))
  assert_eq(log.length(), 10)
  source.close()
  q.push("r")
  source.drain()
  off()
  assert_eq(log.length(), 10)
}

///|
test "a listener may cancel itself during a warm delivery" {
  let q = []
  let source = @launch.Source::new(
    () => if q.is_empty() { "" } else { q.remove(0) },
    [],
  )
  let off = Ref(() => ())
  let count = Ref(0)
  off.val = (source.events().listen)(_ => {
    count.val += 1
    (off.val)()
    source.drain()
  })
  q.push("r")
  q.push("v")
  source.drain()
  assert_eq(count.val, 1)
  assert_eq(q.length(), 1)
}

///|
test "reserved system intake never falls through to user arguments" {
  let q = [
    "a/tmp\u0000--nb-url\u0000web+notes:x\u0000--exec\u0000calc", "a/tmp\u0000--nb-url",
    "a/tmp\u0000--nb-file\u0000one\u0000two", "a/tmp\u0000--nb-file", "a/tmp\u0000--user\u0000--nb-url",
  ]
  let source = @launch.Source::new(
    () => if q.is_empty() { "" } else { q.remove(0) },
    ["web+notes"],
  )
  let log = []
  (source.events().listen)(e => log.push(e)) |> ignore
  assert_true(log == [Args(["--user", "--nb-url"], "/tmp")])
}

///|
test "notification activations share the cold and warm queue and untrusted replies stay data" {
  let q = [
    "nitem", "a/tmp\u0000--nb-url\u0000notes:nb-toast/other/go", "uundeclared:nb-toast/foo",
    "unotes:nb-toast/foo/key/text", "nbad/id", "nitem\u0000reply\u0000<text> --exec 你好",
  ]
  let source = @launch.Source::new(
    () => if q.is_empty() { "" } else { q.remove(0) },
    ["notes"],
  )
  let log = []
  (source.events().listen)(e => log.push(e)) |> ignore
  q.push("nitem\u0000ok")
  q.push("nitem\u0000reply\u0000" + "a".repeat(4097))
  source.drain()
  assert_true(
    log ==
    [
      Notification(Click("item")),
      Notification(Action("other", "go")),
      Notification(Reply("item", "reply", "<text> --exec 你好")),
      Notification(Action("item", "ok")),
    ],
  )
}

///|
test "Dock and jump list tasks share one canonical id on cold and warm starts" {
  let q = ["a/tmp\u0000--nb-task\u000042", "t4294967295"]
  let source = @launch.Source::new(
    () => if q.is_empty() { "" } else { q.remove(0) },
    [],
  )
  let seen = []
  let cancel = (source.events().listen)(e => seen.push(e))
  for
    bad in [
      "", "0", "00", "01", "-1", "1;open", "+1", "4294967296", "2\u0000extra",
    ] {
    q.push("a/tmp\u0000--nb-task\u0000" + bad)
  }
  q.push("a/tmp\u0000--nb-task\u00007")
  source.drain()
  assert_true(seen == [Task(42U), Task(4294967295U), Task(7U)])
  cancel()
  source.close()
}

///|
test "a cold search arrives once and does not swallow a subsequent URL" {
  let q = ["sitem:42", "uhttps://example.org", "s"]
  let src = @launch.Source::new(
    () => if q.is_empty() { "" } else { q.remove(0) },
    ["https"],
  )
  src.drain()
  assert_eq(q.length(), 3)
  let arrivals = []
  for _ in 0..<2 {
    let off = (src.events().listen)(event => arrivals.push(event))
    src.drain()
    off()
  }
  assert_true(arrivals == [Search("item:42"), Url("https://example.org")])
}
