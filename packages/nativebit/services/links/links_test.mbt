///|
test "URL policy runs before a fake, with a per-call allow list" {
  let accepted = []
  let links = @links.fake((name, _) => accepted.push(name))
  let bad = [
    "", "https:", "http:///missing", "https://", "zoommtg:42", " file:x", "http://ex ample.com",
    "https://x\n", "9thing:ok",
  ]
  for input in bad {
    assert_false(@links.Url::new(input).valid(), msg=input)
  }
  let state = Ref(false)
  for name in ["javascript", "file"] {
    (links.open_url.call)(
      @links.Url::new(name.to_upper() + ":test", allow=[name]),
      r => state.val = r is Err(Invalid),
    )
    |> ignore
    assert_true(state.val)
    state.val = false
  }
  for value in ["http://a", "HTTPS://b", "mailto:a@b.c", "zoommtg:42"] {
    (links.open_url.call)(@links.Url::new(value, allow=["ZoomMtg"]), _ => ())
    |> ignore
  }
  let file = "/path"
  (links.open.call)(file, _ => ()) |> ignore
  (links.reveal.call)(file, _ => ()) |> ignore
  (links.trash.call)(file, _ => ()) |> ignore
  assert_eq(accepted, ["URL", "URL", "URL", "URL", "Open", "Reveal", "Trash"])
}

///|
test "unavailable operations answer without a host" {
  let links = @links.Links::absent()
  assert_true((links.open.status)() is Unsupported)
  let absent = Ref(false)
  (links.trash.call)("/test", r => absent.val = r is Err(Absent(Unsupported)))
  |> ignore
  assert_true(absent.val)
}

///|
test "invalid UTF-16, embedded zero and a quoted URL never reach a handler" {
  let seen = []
  let links = @links.fake((_, value) => seen.push(value))
  let failed = Ref(0)
  let check = (r : Result[@links.Receipt, @services.Failure]) => {
    if r is Err(Invalid) {
      failed.val += 1
    }
  }
  let pair = "👍"
  for
    bad in [
      pair.unsafe_substring(start=0, end=1),
      pair.unsafe_substring(start=1, end=2),
      "\u0000",
    ] {
    (links.open_url.call)(@links.Url::new("https://example.org/" + bad), check)
    |> ignore
    for op in [links.open, links.reveal, links.trash] {
      (op.call)("/a" + bad + "/b", check) |> ignore
    }
  }
  (links.open_url.call)(@links.Url::new("https://example.org/\""), check)
  |> ignore
  assert_eq(failed.val, 13)
  assert_true(seen.is_empty())
  for path in ["/folder", "/app.command", "C:\\test.lnk", "/report👍.pdf"] {
    (links.open.call)(path, check) |> ignore
  }
  assert_eq(seen.length(), 4)
}
