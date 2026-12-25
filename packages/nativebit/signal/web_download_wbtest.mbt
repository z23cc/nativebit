///|
test "a name from the network is one safe file name" {
  let long = "x".repeat(5000)
  for
    (raw, want) in [
      ("report.pdf", "report.pdf"),
      ("报告 2.pdf", "报告 2.pdf"),
      ("../../x", "x"),
      ("..\\..\\x.txt", "x.txt"),
      ("/etc/passwd", "passwd"),
      ("C:\\a\\b.txt", "b.txt"),
      ("a/", "download"),
      ("", "download"),
      ("...", "download"),
      (" . ", "download"),
      ("\n\u{0}\t", "download"),
      (".bashrc", "bashrc"),
      (" .a", "a"),
      ("a.txt. . ", "a.txt"),
      ("a\u{0}b\r\nc\u{7f}\u{85}.txt", "abc.txt"),
      // It reads as exe.txt otherwise.
      ("a\u{202e}txt.exe", "atxt.exe"),
      ("a\u{200b}\u{feff}\u{2066}b", "ab"),
      ("x.txt:evil.exe", "x.txt_evil.exe"),
      ("a<b>c\"d|e?f*g", "a_b_c_d_e_f_g"),
      ("CON.txt", "_CON.txt"),
      ("con", "_con"),
      ("Nul .tar.gz", "_Nul .tar.gz"),
      ("COM1", "_COM1"),
      ("lpt\u{b9}.x", "_lpt\u{b9}.x"),
      ("CONIN$", "_CONIN$"),
      ("COM", "COM"),
      ("COM10.txt", "COM10.txt"),
      ("console.txt", "console.txt"),
      (long, "x".repeat(199)),
      (long + ".pdf", "x".repeat(195) + ".pdf"),
      (long + "." + long, "x".repeat(199)),
      // The cut leaves no dot, space or half a character at the end.
      ("x".repeat(194) + ". " + long + ".pdf", "x".repeat(194) + ".pdf"),
      ("x".repeat(198) + " " + long, "x".repeat(198)),
      ("x".repeat(198) + "\u{1f30d}" + long, "x".repeat(198)),
      ("con." + long, "_con." + "x".repeat(195)),
    ] {
    assert_eq(web_file_name(raw), want)
  }
  for i in 0..<300 {
    let name = web_file_name(
      "CON." + "\u{1f30d}".repeat(i) + " .".repeat(i % 7) + "a",
    )
    assert_true(name.length() <= 200 && name.length() > 0)
    assert_false(name.has_suffix(" ") || name.has_suffix("."))
  }
}

///|
test "a download has one place, one end and none after the page" {
  let sc = Scope::root(Graph::new())
  let sent = []
  let ready = Ref(false)
  let port = {
    ..mock_page(sc).port,
    command: cmd => {
      match cmd {
        Save(id, path, over) => {
          sent.push("save \{id} \{path} \{over}")
          ready.val
        }
        Drop(id) => {
          sent.push("drop \{id}")
          false
        }
        _ => true
      }
    },
  }
  assert_true(
    WebPage::new(sc, { ..port, capabilities: WebCapabilities::browser(), }, on_download=_ => {
      ()
    })
    is Err(Unsupported),
  )
  let got : Array[WebDownload] = []
  let page = WebPage::new(sc, port, allow=(url, _) => url.has_suffix("/ok"), on_download=d => {
    got.push(d)
  }).unwrap()
  assert_eq(page.switches(), 16)
  // A page without a view is asked and offered nothing.
  assert_false(page.permits(Link, "https://a.example/ok"))
  page.offer(1, "https://a.example/ok", "a", None)
  assert_eq(got.length(), 0)
  page.live = true
  assert_true(page.permits(Link, "https://a.example/ok"))
  for
    bad in [
      "https://a.example/no", "HTTPS://a.example/ok", "blob:https://a.example/ok",
    ] {
    assert_false(page.permits(Link, bad))
  }
  for i in 1..<5 {
    page.offer(i, "https://a.example/ok", "../a\{i}", Some(7L))
  }
  let state = got[0].state
  assert_eq(got[0].name, "a1")
  assert_eq(state.peek(), Asking)
  // A path that did not work leaves the question open.
  assert_false(got[0].save("a"))
  assert_false(got[0].save("/a\u{0}b"))
  assert_eq(state.peek(), Asking)
  ready.val = true
  assert_true(got[0].save("/a", overwrite=true))
  assert_false(got[0].save("/b"))
  assert_eq(state.peek(), Running(0L))
  page.advance(1, Running(3L))
  assert_eq(state.peek(), Running(3L))
  page.advance(1, Done)
  page.advance(1, Failed(LoadFailed))
  got[0].cancel()
  assert_eq(state.peek(), Done)
  got[1].cancel()
  got[1].cancel()
  assert_false(got[1].save("/c"))
  assert_eq(got[1].state.peek(), Failed(Cancelled))
  page.advance(3, Failed(LoadFailed))
  assert_eq(got[2].state.peek(), Failed(LoadFailed))
  assert_eq(sent, ["save 1 a false", "save 1 /a true", "drop 2"])
  assert_true(got[3].save("/d"))
  sent.clear()
  page.close()
  assert_eq(got[3].state.peek(), Failed(Cancelled))
  got[3].cancel()
  assert_false(got[3].save("/e"))
  page.offer(9, "https://a.example/ok", "a", None)
  assert_eq(got.length(), 4)
  assert_eq(sent, ["drop 4"])
  // The application can keep the download longer than the page.
  sc.dispose()
  assert_eq(got[3].state.peek(), Failed(Cancelled))
  assert_eq(got[0].state.get(), Done)
  got[3].cancel()
}

///|
test "a question about a file does not end the application's own request" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let owner : Ref[WebPage?] = Ref(None)
  let nested : Ref[Bool?] = Ref(None)
  let p = mock_page(sc, allow=(url, _) => {
    if url == "https://a.example/" {
      nested.val = Some(
        owner.val.unwrap().permits(Link, "https://a.example/file"),
      )
    }
    true
  })
  owner.val = Some(p)
  assert_true(p.load("https://a.example/"))
  assert_eq(nested.val, Some(true))
}

///|
test "a download that is unmounted with its page says so to whoever watches it" {
  let graph = Graph::new()
  let app = Scope::root(graph)
  defer app.dispose()
  let sc = app.child()
  let got : Array[WebDownload] = []
  let page = WebPage::new(sc, mock_page(sc).port, on_download=d => got.push(d)).unwrap()
  page.live = true
  page.offer(1, "https://a.example/ok", "a", None)
  page.offer(2, "https://a.example/ok", "b", None)
  let seen = []
  app.effect(() => seen.push(got[0].state.get()))
  graph.flush() |> ignore
  assert_true(got[0].save("/a"))
  page.advance(1, Running(3L))
  graph.flush() |> ignore
  page.advance(2, Done)
  let scopes = graph.live_scopes
  sc.dispose()
  graph.flush() |> ignore
  assert_eq(got[0].state.peek(), Failed(Cancelled))
  assert_eq(got[1].state.peek(), Done)
  assert_eq(seen.last(), Some(Failed(Cancelled)))
  assert_eq(graph.live_scopes, scopes - 2)
}

///|
test "a cancelled download is forgotten, and one in its place is done" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let got : Array[WebDownload] = []
  // The host has the file in its place, and its event is still on the way.
  let port = {
    ..mock_page(sc).port,
    command: cmd => cmd is (Save(_, _, _) | Drop(1 | 2)),
  }
  let page = WebPage::new(sc, port, on_download=d => got.push(d)).unwrap()
  page.live = true
  for i in 1..<104 {
    page.offer(i, "https://a.example/ok", "a", None)
  }
  for file in got[:3] {
    assert_true(file.save("/a"))
  }
  got[0].cancel()
  assert_eq(got[0].state.peek(), Done)
  for file in got[3:] {
    file.cancel()
    assert_eq(file.state.peek(), Failed(Cancelled))
  }
  assert_eq(page.files.length(), 2)
  page.close()
  assert_eq(got[1].state.peek(), Done)
  assert_eq(got[2].state.peek(), Failed(Cancelled))
  assert_eq(page.files.length(), 0)
}
