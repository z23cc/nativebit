///|
/// The questions that reach the host, and what comes of each.
fn asking(
  sc : Scope,
  scripts~ : Bool = true,
  accepts~ : (WebCommand) -> Bool = _ => true,
) -> (WebPage, Array[(Int32, Int32, Int32, String)], Array[String]) {
  let sent = []
  let page = WebPage::new(
    sc,
    {
      ..mock_page(sc).port,
      command: cmd => {
        if cmd is Evaluate(id, n, ms, text) {
          sent.push((id, n, ms, text))
        }
        accepts(cmd)
      },
    },
    allow=(url, _) => url != "https://no.example/",
    scripts~,
  ).unwrap()
  page.live = true
  (page, sent, [])
}

///|
fn show(url : String, page : WebPage, n : Int32) -> Unit {
  page.publish(n, url, "", None, None, false, false)
}

///|
fn note(
  log : Array[String],
  name : String,
) -> (Result[Json, WebScriptError]) -> Unit {
  result => {
    log.push(
      name +
      " " +
      (match result {
        Ok(String(s)) => "ok " + s
        Ok(_) => "ok"
        Err(Failed(s)) => "failed " + s
        Err(TooLarge) => "large"
        Err(TimedOut) => "late"
        Err(Ended) => "ended"
        Err(_) => "refused"
      }),
    )
  }
}

///|
/// Stands for the JSON parser of an adapter, which `signal` does not import.
fn text_only(s : String) -> Json? {
  Some(Json::string(s))
}

///|
test "a script has one answer of each kind" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let (page, sent, log) = asking(sc)
  show("https://a.example/x?\\\"#f", page, 1)
  let deep = "v" + "[".repeat(65)
  assert_true(web_shallow("[".repeat(64) + "]".repeat(64)))
  assert_true(web_shallow("[{},".repeat(64).replace_all(old="[", new="") + "1"))
  assert_true(web_shallow("[\"\\\"" + "[".repeat(99) + "\"]"))
  assert_false(web_shallow("{\"a\\\\\":" + "[".repeat(64)))
  for i, name in ["value", "error", "large", "deep", "late"] {
    assert_true(page.evaluate("return " + name, note(log, name)) is Ok(_))
    assert_true(sent[i] is (_, 1, 30000, _))
    assert_true(sent[i].3.contains("return " + name + "\n"))
    // The address cannot end its own literal.
    assert_true(
      sent[i].3.contains("new URL(\"https://a.example/x?\\\\\\\"#f\")"),
    )
  }
  for i, text in ["v1", "eTypeError: x", "l", deep, "t"] {
    for _ in 0..<2 {
      page.answer(sent[i].0, text, text_only)
    }
  }
  debug_inspect(
    log,
    content=(
      #|[
      #|  "value ok 1",
      #|  "error failed TypeError: x",
      #|  "large large",
      #|  "deep large",
      #|  "late late",
      #|]
    ),
  )
  assert_true(page.evaluate("", note(log, ""), timeout_ms=0) is Ok(_))
  assert_true(sent[5] is (_, _, 1, _))
}

///|
test "a page that moved in its document is asked again and the clock goes on" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let (page, sent, log) = asking(sc)
  show("https://a.example/", page, 1)
  assert_true(page.evaluate("return 1", note(log, "q")) is Ok(_))
  show("https://a.example/next", page, 1)
  let id = sent[0].0
  page.answer(id, "m", text_only)
  assert_true(sent[1] is (again, 1, 0, _) && again == id)
  assert_true(sent[1].3.contains("https://a.example/next"))
  page.answer(id, "v2", text_only)
  page.answer(id, "m", text_only)
  assert_eq(log, ["q ok 2"])
  assert_eq(sent.length(), 2)
}

///|
test "a question ends with its document" {
  let sc = Scope::root(Graph::new())
  let (page, sent, log) = asking(sc)
  show("https://a.example/", page, 1)
  let ask = fn(name : String) raise {
    assert_true(page.evaluate("", note(log, name)) is Ok(_))
  }
  ask("document")
  // Neither of these is another document.
  assert_true(page.load("https://a.example/#f"))
  assert_false(page.load("https://no.example/"))
  assert_true(page.back() && page.reload())
  show("https://a.example/#f", page, 1)
  assert_eq(log, [])
  show("https://a.example/", page, 2)
  assert_eq(log, ["document ended"])
  page.answer(sent[0].0, "v1", text_only)
  ask("load")
  assert_true(page.load("https://b.example/"))
  ask("inline")
  assert_true(page.inline_html("x"))
  ask("denied")
  show("", page, 3)
  assert_true(page.evaluate("", note(log, "none")) is Err(NoDocument))
  show("https://a.example/", page, 4)
  // A callback can ask in the document that is there now.
  assert_true(
    page.evaluate("", _ => {
      log.push("nested \{page.evaluate("", note(log, "new")) is Ok(_)}")
    })
    is Ok(_),
  )
  show("https://a.example/", page, 5)
  sc.dispose()
  assert_true(page.evaluate("", note(log, "closed")) is Err(NoDocument))
  debug_inspect(
    log,
    content=(
      #|[
      #|  "document ended",
      #|  "load ended",
      #|  "inline ended",
      #|  "denied ended",
      #|  "nested true",
      #|  "new ended",
      #|]
    ),
  )
}

///|
test "a script that cannot run is refused at once" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let (page, sent, log) = asking(sc)
  assert_true(page.evaluate("", note(log, "")) is Err(NoDocument))
  show("https://a.example/", page, 1)
  assert_true(
    page.evaluate("x".repeat(1048577), note(log, "")) is Err(TooLarge),
  )
  for _ in 0..<64 {
    assert_true(page.evaluate("", _ => ()) is Ok(_))
  }
  assert_true(page.evaluate("", note(log, "")) is Err(Busy))
  page.answer(sent[0].0, "t", text_only)
  assert_true(page.evaluate("x".repeat(1048576), note(log, "")) is Ok(_))
  let (off, none, _) = asking(sc, scripts=false)
  show("https://a.example/", off, 1)
  assert_true(off.evaluate("", note(log, "")) is Err(Unsupported))
  let (old, _, _) = asking(sc, accepts=cmd => !(cmd is Evaluate(_)))
  show("https://a.example/", old, 1)
  assert_true(old.evaluate("", note(log, "")) is Err(Unsupported))
  show("https://a.example/", old, 2)
  assert_eq(none.length(), 0)
  assert_eq(log.length(), 0)
}
