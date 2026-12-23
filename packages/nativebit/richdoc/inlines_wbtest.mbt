///|
test "a text has one form" {
  let bold = { ..plain_style, bold: true, }
  let a = Inlines::new("ab", style=bold)
  assert_eq(
    Inlines::concat([a, Inlines::new(""), Inlines::new("cd", style=bold)]),
    Inlines::new("abcd", style=bold),
  )
  let mixed = Inlines::concat([a, Inlines::new("👍c")])
  check_inlines(mixed)
  // Inside the pair.
  assert_eq(mixed.slice(0, 3), a)
  assert_eq(mixed.slice(3, 5).text(), "👍c")
  assert_eq(Inlines::concat([mixed.slice(0, 1), mixed.slice(1, 99)]), mixed)
}

///|
test "text from outside is cleaned" {
  let lone = "x👍y".unsafe_substring(start=0, end=2)
  assert_eq(Inlines::new(lone).text(), "x\u{FFFD}")
  assert_eq(
    Inlines::new("a\r\nb\rc\u{2028}d\u{0}e\u{FFFC}f\tg👍").text(),
    "a\nb\nc\ndef\tg👍",
  )
  let bodies : Array[Body] = [Code("m\nbt", "a\r\nb"), Paragraph(no_inlines)]
  assert_eq(Block::new(bodies[0]).body, Code("m bt", "a\nb"))
}

///|
test "a link leads to a web page, a mail address or a relative place" {
  let ok = [
    "https://example.com/a?b#c", "HTTP://EXAMPLE.COM", "mailto:a@example.com", "/a:b",
    "a/b", "#top", "?q=a:b", "//example.com",
  ]
  for url in ok {
    assert_true(Link::new(url, title="") is Some(_))
  }
  let bad = [
    "", " ", "javascript:alert(1)", "JaVaScRiPt:alert(1)", "java\nscript:alert(1)",
    "\u{1}javascript:alert(1)", "data:text/html,x", "file:///etc/passwd", "vbscript:x",
    "https:\\example.com", "a b", "x:y", "\u{A0}javascript:x",
  ]
  for url in bad {
    assert_true(Link::new(url, title="") is None)
  }
}
