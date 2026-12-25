///|
test "headers that belong to the browser stop a load before its request" {
  let sc = Scope::root(Graph::new())
  defer sc.dispose()
  let sent = []
  let answer = Ref(true)
  let port = {
    ..mock_page(sc).port,
    command: cmd => {
      if cmd is LoadWith(url, headers) {
        sent.push((url, headers))
      }
      sent.length() == 0 || answer.val
    },
  }
  let page = WebPage::new(sc, port, allow=(url, _) => !url.contains("no")).unwrap()
  page.live = true
  let to = "https://a.example/x"
  let long = "x".repeat(32768 - 5)
  for
    headers in [
      [("Cookie", "a=b")],
      [("HOST", "b.example")],
      [("Referer", to)],
      [("Origin", to)],
      [("Sec-Fetch-Site", "none")],
      [("proxy-authorization", "x")],
      [("Content-Length", "1")],
      [("Accept-Encoding", "gzip")],
      [("", "x")],
      [("A B", "x")],
      [("A:B", "x")],
      [("A", "x\r\nCookie: a=b")],
      [("A", "x\u{0}")],
      [("A", "\u{7f}")],
      [("A", "é")],
      [("A", "1"), ("a", "2")],
      [("A", long + "x")],
      [("A", "x".repeat(16384)), ("B", "x".repeat(16384))],
    ] {
    assert_eq(page.load_with_headers(to, headers), Err(Unsupported))
  }
  assert_eq(sent.length(), 0)
  assert_eq(page.load_with_headers("https://no.example/", []), Err(Denied))
  assert_eq(page.load_with_headers("http://a.example/", []), Err(External))
  assert_eq(sent.length(), 0)
  let good = [("Authorization", "Bearer ~ x"), ("X-A", ""), ("Accept", "a/b")]
  assert_eq(page.load_with_headers(to, good), Ok(()))
  assert_eq(page.load_with_headers(to, [("A", long)]), Ok(()))
  assert_eq(sent[0], (to, "\nAuthorization:Bearer ~ x\nX-A:\nAccept:a/b"))
  // The document moves without a request, which could not take them along.
  show(to, page, 1)
  assert_eq(page.load_with_headers(to + "#a", good), Err(Unsupported))
  assert_eq(sent.length(), 2)
  answer.val = false
  assert_eq(page.load_with_headers(to, good), Err(Unsupported))
  let web = WebPage::new(
    sc,
    { ..port, capabilities: WebCapabilities::browser(), },
    allow=(_, _) => true,
  ).unwrap()
  web.live = true
  assert_eq(web.load_with_headers(to, good), Err(Unsupported))
  assert_eq(sent.length(), 3)
}
