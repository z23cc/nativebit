///|
fn mock_page(
  sc : Scope,
  allow~ : (String, WebNavigation) -> Bool = (_, _) => true,
  messages~ : Bool = false,
) -> WebPage {
  let port : WebPort = {
    capabilities: WebCapabilities::desktop(),
    origin: "",
    factory: {
      create: _ => Ready(true),
      destroy: _ => (),
      suspend: (_, _) => (),
      enter: (_, _) => (),
      give_up: _ => (),
    },
    mount: (_, _) => true,
    // No file of a mock is ever in its place.
    command: cmd => !(cmd is Drop(_)),
    close: () => (),
  }
  let p = WebPage::new(sc, port, allow~, messages~).unwrap()
  p.live = true
  p
}

///|
test "web grant is an exact normalized URL and never implicit" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let a = "https://a.example/"
  let p = mock_page(sc, allow=(url, _) => url == a)
  assert_true(p.load("HTTPS://A.Example:443"))
  assert_eq(p.state().url, "")
  for
    raw in [
      "http://a.example", "https://a.example@b", "https://a.example:8080", "https://a.example\\b",
      "https://sub.a.example", "https://a.example/other", "https://a.example/#x",
      "https://a.example/%2E/", "https://a.example\n", "https://127.1", "https://0177.0.0.1",
      "file:///a",
    ] {
    assert_false(p.load(raw))
  }
  for kind in [WebNavigation::Link, Redirect, History, Reload] {
    assert_true(p.decide(kind, "https://b.example/") is Err(Denied))
  }
  let q = WebPage::new(sc, p.port).unwrap()
  q.live = true
  assert_false(q.load(a))
  let port = {
    ..p.port,
    capabilities: WebCapabilities::browser(),
    origin: "https://a.example",
  }
  assert_true(WebPage::new(sc, port, messages=true) is Err(Unsupported))
  assert_true(WebPage::new(sc, port, private_mode=true) is Err(Unsupported))
  let b = WebPage::new(sc, port, allow=(_, _) => true).unwrap()
  b.live = true
  assert_false(b.load("HTTPS://A.EXAMPLE:443/"))
  assert_true(b.load("https://other.example/"))
  assert_false(b.back())
}

///|
test "scripts and swipes are off where nothing can carry them" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let port = mock_page(sc).port
  assert_eq(WebPage::new(sc, port).unwrap().switches(), 0)
  let page = WebPage::new(
    sc,
    port,
    private_mode=true,
    scripts=false,
    swipe=true,
  ).unwrap()
  assert_eq(page.switches(), 2 | 4 | 8)
  assert_true(
    WebPage::new(sc, port, messages=true, scripts=false) is Err(Unsupported),
  )
  let web = { ..port, capabilities: WebCapabilities::browser(), }
  assert_true(WebPage::new(sc, web, scripts=false) is Ok(_))
  assert_true(WebPage::new(sc, web, swipe=true) is Err(Unsupported))
  let old = {
    ..port,
    capabilities: { ..WebCapabilities::desktop(), scripts_off: false, },
  }
  assert_true(WebPage::new(sc, old, scripts=false) is Err(Unsupported))
}

///|
test "web stale decisions, reentrance and queued messages are generation scoped" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let a = "https://a.example/"
  let owner : Ref[WebPage?] = Ref(None)
  let p = mock_page(sc, messages=true, allow=(url, _) => {
    if url == a + "old" {
      owner.val.unwrap().load(a) |> ignore
    }
    true
  })
  owner.val = Some(p)
  assert_false(p.load(a + "old"))
  assert_eq(p.state().url, "")
  let n = 8
  assert_false(p.send("pending"))
  assert_false(p.receive(n, "https://a.example", true, "pending"))
  p.publish(n, a, "A", None, None, false, false)
  assert_true(p.send("ok"))
  assert_false(p.receive(n, "https://a.example", false, "no"))
  assert_false(p.receive(n, "https://b.example", true, "no"))
  assert_false(p.receive(n, "https://a.example", true, "x".repeat(16385)))
  for _ in 0..<32 {
    assert_true(p.receive(n, "https://a.example", true, "ok"))
  }
  assert_false(p.receive(n, "https://a.example", true, "overflow"))
  assert_true(p.load(a))
  p.publish(n, a, "A", Some(a + "next"), None, false, false)
  assert_eq(p.state().url, a)
  assert_true(p.take_message() is Some("ok"))
  p.publish(n, a, "A", None, Some(Denied), false, false)
  assert_true(p.send("still here"))
  p.publish(9, a, "B", None, None, true, false)
  assert_true(p.take_message() is None)
  assert_false(p.receive(n, "https://a.example", true, "late"))
  assert_true(p.inline_html("<h1>Hello</h1>"))
  p.publish(10, "", "", None, None, false, false)
  assert_false(p.send("inline"))
  assert_false(p.receive(10, "", true, "inline"))
  p.publish(11, a, "A", None, None, false, false)
  assert_true(p.receive(11, "https://a.example", true, "ok"))
  p.terminate()
  assert_true(p.take_message() is None)
  assert_false(p.load(a))
  assert_true(p.state().error is Some(ProcessEnded))
}

///|
test "web closing during a decision cancels its continuation" {
  let sc = Scope::root(Graph::new())
  let p = mock_page(sc, allow=(_, _) => {
    sc.dispose()
    true
  })
  assert_false(p.load("https://a.example"))
  assert_true(p.decide(Link, "https://a.example/") is Err(Cancelled))
  assert_false(p.send("no"))
}

///|
test "inline page allows static tags, no inherited base, active markup or sources" {
  let html = web_static_html(
    "<base href='x'><img src=x><script>x</script><p onclick='a'>a<b>ok</b><iframe></iframe>",
  )
  assert_true(html.contains("default-src 'none'"))
  assert_true(html.contains("<b>ok</b>"))
  for tag in ["<base", "<img src", "<script", "<iframe", "<p "] {
    assert_false(html.contains(tag))
  }
}

///|
test "static report keeps styles, tables and embedded images" {
  let html = web_static_html(
    "<style>p {color: red}</style><table class='a'><tr><td colspan=2 style='color: red' onclick='x'>Hi</td></tr></table><img src='data:image/png;base64,abc' alt='picture'><img src=https://bad><a href='other'>text</a>",
  )
  for
    part in [
      "<style>", "class=\"a\"", "colspan=\"2\"", "style=\"color: red\"", "src=\"data:image/png;base64,abc\"",
      "alt=\"picture\"", "img-src data:", "text",
    ] {
    assert_true(html.contains(part))
  }
  for bad in ["onclick", "https://", "href"] {
    assert_false(html.contains(bad))
  }
}

///|
test "report tokenizer distinguishes less-than signs, quotes and hidden content" {
  let raw = "水位 < 2.5 m，风速 <5 kn<!-- <b>old</b> --><TITLE>old</TITLE><script>old</script><p hidden title='a > b' class='x'>text</p>"
  let html = web_static_html(raw)
  assert_true(html.contains("水位 &lt; 2.5 m，风速 &lt;5 kn"))
  assert_true(html.has_suffix("<p class=\"x\">text</p>"))
  assert_false(html.contains("old"))
  assert_true(web_address("https://a.example/x?a=/../%2e") is Some(_))
}

///|
fn inline_body(raw : String) -> String {
  let html = web_static_html(raw)
  html[web_static_html("").length():].to_owned()
}

///|
test "inline style is raw text and no attribute value holds an angle bracket" {
  let evil = "<meta http-equiv=refresh content=0;url=https://a.example>"
  for
    (raw, want) in [
      ("<style><!-- p > a {} --></style>x", "<style><!-- p > a {} --></style>x"),
      (
        "<STYLE>@media (width < 600px) {}</Style >x", "<style>@media (width < 600px) {}</style>x",
      ),
      // The first real end tag ends it, whatever looks like a tag or a comment before.
      ("<style><p class='</style>" + evil + "'>", "<style><p class='</style>'>"),
      ("<style><!--</style>" + evil, "<style><!--</style>"),
      (
        "<style></styles></style\u{b}></style/>x", "<style></styles></style\u{b}></style>x",
      ),
      ("<style/>a<b></style>b", "<style>a<b></style>b"),
      ("<style>a<b></style", "<style>a<b></style"),
      ("<style media='>'>a</style x='>'>b", "<style>a</style>b"),
      ("<title><style></title>x", "x"),
      ("<script><style></script>x", "x"),
      (
        "<p class='</style>" + evil + "'>x",
        "<p class=\"&lt;/style&gt;&lt;meta http-equiv=refresh content=0;url=https://a.example&gt;\">x",
      ),
      (
        "<img src='data:image/svg+xml,<svg/>'>", "<img src=\"data:image/svg+xml,&lt;svg/&gt;\">",
      ),
    ] {
    assert_eq(inline_body(raw), want)
  }
}

///|
test "inline tags, quotes and comments end where the HTML standard ends them" {
  for
    (raw, want) in [
      (
        "<td align=center\">12.5</td><td align=\"right\">99", "<td>12.5</td><td align=\"right\">99",
      ),
      ("<p title=Bob's>one</p>two", "<p>one</p>two"),
      ("<p \" class=x>one</p \">two", "<p class=\"x\">one</p>two"),
      (
        "<p class = 'x > y'/align=left>a", "<p class=\"x &gt; y\" align=\"left\">a",
      ),
      ("<p class=>a", "<p>a"),
      ("<p =class=x class=/y/>a", "<p class=\"/y/\">a"),
      ("<p class\u{b}=x>a", "<p>a"),
      ("<p\u{0}class=x>a<pre>b", "a<pre>b"),
      ("<br/>a", "<br>a"),
      ("<!-->a<!--->b<!---->c", "abc"),
      ("<!-- > -- > - --!>a", "a"),
      ("<!--!>a-->b<!---!>a-->c", "bc"),
      ("<!-- \u{1f30d} <!-- --->a", "a"),
      ("<!don't>a</ don't>b<?don't>c</>d<!>e", "abcde"),
      ("<!DOCTYPE html PUBLIC \"a>b", "b"),
      ("a</", "a"),
      ("a<", "a&lt;"),
      ("a<!-- b", "a"),
      ("a<p class='x>b", "a"),
      ("</titl\u{1f30d}>a<title></titl\u{1f30d}</title>b", "ab"),
    ] {
    assert_eq(inline_body(raw), want)
  }
}

///|
test "the largest inline text takes one pass" {
  for part in ["<style></styl", "<!--->", "<p a='"] {
    let raw = part.repeat(524288 / part.length())
    assert_true(web_static_html(raw).length() <= 4 * raw.length())
  }
}

///|
test "a refusal revokes the canonical address even when it has an earlier grant" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let seen = []
  let port = {
    ..mock_page(sc).port,
    command: command => {
      if command is Refused(reason, url) {
        seen.push((reason, url))
      }
      true
    },
  }
  let allowed = Ref(true)
  let page = WebPage::new(sc, port, allow=(_, _) => allowed.val).unwrap()
  page.live = true
  assert_true(page.load("https://a.example/"))
  allowed.val = false
  assert_false(page.load("HTTPS://A.EXAMPLE:443"))
  assert_eq(seen, [(WebError::Denied, "https://a.example/")])
}
