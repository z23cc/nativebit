///|
test "sample converts sRGB and maps cancel to None" {
  let seen = []
  guard @panels.picker(@panels.fake(_ => 0x123456)) is Some(pick) else {
    fail("missing picker")
  }
  guard @panels.picker(@panels.fake(_ => -1)) is Some(cancel) else {
    fail("missing picker")
  }
  pick(c => seen.push(c))
  cancel(c => seen.push(c))
  assert_true(seen == [Some(@nb.Color::rgb(18, 52, 86)), None])
  assert_true(@panels.picker(None) is None)
}

///|
test "message preserves index, validates style inputs and rejects invalid default and cancel" {
  let log = []
  let msg = @panels.message(
    @panels.fake(s => {
      log.push(s)
      2
    }),
  )
  let m : @panels.Message = {
    title: "Sync",
    text: "Ready",
    buttons: ["Go", "No", "Later"],
    primary: 2,
    cancel: 1,
    style: Warning,
  }
  let results = []
  for
    x in [
      m,
      { ..m, text: "", },
      { ..m, title: "", },
      { ..m, buttons: [], },
      { ..m, buttons: ["a", "b", "c", "d"], },
      { ..m, primary: 3, },
      { ..m, cancel: -1, },
      { ..m, text: "x\u0000click", },
    ] {
    (msg.call)(x, r => results.push(r)) |> ignore
  }
  assert_true(
    results
    is [
      Ok(2),
      Ok(2),
      Err(Invalid),
      Err(Invalid),
      Err(Invalid),
      Err(Invalid),
      Err(Invalid),
      Err(Invalid),
    ],
  )
  assert_eq(log, [
    "1\u00002\u00001\u0000Sync\u0000Ready\u0000Go\u0000No\u0000Later", "1\u00002\u00001\u0000Sync\u0000\u0000Go\u0000No\u0000Later",
  ])
  assert_true((@panels.message(None).status)() is Unsupported)
}

///|
test "sharing checks URLs, preserves text, anchors and paths" {
  let log = []
  let share = @panels.share(
    @panels.fake(s => {
      log.push(s)
      0
    }),
  )
  let results = []
  let items : Array[@panels.Share] = [
    Text("x"),
    Url("javascript:bad"),
    Url("https://example.org"),
    Files(["/tmp/one", "/tmp/two"]),
    Files([]),
    Files(["a\u0000b"]),
  ]
  for item in items {
    (share.call)((item, @nb.Rect::new(1, 2, 3, 4)), r => results.push(r))
    |> ignore
  }
  assert_true(
    results is [Ok(_), Err(Invalid), Ok(_), Ok(_), Err(Invalid), Err(Invalid)],
  )
  assert_eq(log.length(), 3)
  assert_true(log[0].has_suffix("t\u0000x"))
  assert_true(log[2].has_suffix("f\u0000/tmp/one\u0000/tmp/two"))
}

///|
test "preview current item and close" {
  let log = []
  let panel = @panels.preview(
    @panels.fake(s => {
      log.push(s)
      0
    }),
  )
  let files = ["/a", "/b"]
  for i in [0, 1, 0, -1, 2] {
    (panel.call)(Show(files, i), _ => ()) |> ignore
  }
  (panel.call)(Close, _ => ()) |> ignore
  assert_eq(log, [
    "0\u0000/a\u0000/b", "1\u0000/a\u0000/b", "0\u0000/a\u0000/b", "",
  ])
  assert_true((@panels.preview(None).status)() is Unsupported)
}

///|
test "only a prepared document reaches the print port, with cancellation and success" {
  let doc = @pdf.PdfDocument::new((_, _, _, _) => [])
  doc.page(72, 72) |> ignore
  let pdf = doc.finish()
  for code in [0, -1] {
    let pages = []
    let port = @panels.fake_printer(p => {
      pages.push(p.count())
      code
    })
    let result = []
    let cancel = (port.call)(pdf, r => result.push(r))
    cancel()
    assert_eq(pages, [1])
    if code == 0 {
      assert_true(result[0] is Ok(Submitted))
    } else {
      assert_true(result[0] is Err(Cancelled))
    }
  }
}
