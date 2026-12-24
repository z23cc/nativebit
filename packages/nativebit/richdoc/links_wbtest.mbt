///|
test "an address as people write it" {
  let some = [
    ("https://a.b/c?d=e#f", "https://a.b/c?d=e#f"),
    (" HTTP://A.B\n", "HTTP://A.B"),
    ("https://[::1]:80/", "https://[::1]:80/"),
    ("https://例え.jp/", "https://例え.jp/"),
    ("www.a.b", "https://www.a.b"),
    ("Ann.b+c@d-e.org", "mailto:Ann.b+c@d-e.org"),
    ("mailto:a@b.cd", "mailto:a@b.cd"),
  ]
  for one in some {
    assert_eq(
      (one.0, Link::of_address(one.0).map(link => link.url)),
      (one.0, Some(one.1)),
    )
  }
  let none = [
    "",
    "a",
    "a.b",
    "a b",
    "https://",
    "https:///a",
    "https://a b",
    "https:a",
    "/a",
    "//a.b",
    "www.",
    "www.a",
    "www..b",
    "a@b",
    "@b.cd",
    "a@.cd",
    "a@b.c",
    "a@b@c.de",
    "mailto:",
    "javascript://a.b/%0Aalert(1)",
    "data://a",
    "x://a",
    "https://a\nhttps://b",
    "https://a.b/" + "x".repeat(max_address),
  ]
  for text in none {
    assert_eq((text, Link::of_address(text)), (text, None))
  }
}

///|
test "an address that is typed becomes a link with what ends it" {
  check_plays([
    ("https://a.b ", "{l=https://a.b:https://a.b} |"),
    ("a www.a.b b", "a {l=https://www.a.b:www.a.b} b|"),
    ("# a@b.cd⏎", "# {l=mailto:a@b.cd:a@b.cd}\n|"),
    ("- https://a.b⏎c", "- {l=https://a.b:https://a.b}\n- c|"),
    ("https://a.b↵c", "{l=https://a.b:https://a.b}↵c|"),
    // The marks of a sentence are not in it, but a bracket is that it opened.
    ("(https://a.b/c). ", "({l=https://a.b/c:https://a.b/c}). |"),
    ("https://a.b/c_(d) ", "{l=https://a.b/c_(d):https://a.b/c_(d)} |"),
    ("见https://a.b/c。 ", "见{l=https://a.b/c:https://a.b/c}。 |"),
    (
      "a:https://a.b/?u=http://c.d ", "a:{l=https://a.b/?u=http://c.d:https://a.b/?u=http://c.d} |",
    ),
    ("ahttps://a.b x/www.a.b ", "ahttps://a.b x/www.a.b |"),
    // Code stays code.
    ("``` https://a.b ", "`` https://a.b |"),
    ("`https://a.b` ", "{c:https://a.b} |"),
  ])
  // It is a step of its own, which Backspace takes back as well.
  for undo in ["⌫", ""] {
    let editor = played("https://a.b ")
    if undo == "" {
      ignore(editor.undo())
    } else {
      editor.play(undo)
    }
    assert_eq(editor.draw(), "https://a.b |")
  }
  for case in [("⏎", "\n|"), ("↵", "↵|")] {
    let (key, end) = case
    let line = () => {
      let editor = played("https://a.b")
      editor.play(key)
      assert_eq(editor.draw(), "{l=https://a.b:https://a.b}\{end}")
      editor
    }
    let editor = line()
    ignore(editor.undo())
    assert_eq(editor.draw(), "https://a.b\{end}")
    let editor = line()
    editor.play("⌫")
    assert_eq(editor.draw(), "https://a.b\{end}")
  }
  // The style that goes on in the next line is still there.
  let editor = played("https://a.b")
  ignore(editor.now(SelectAll))
  ignore(editor.now(Toggle(Bold)))
  editor.pick((0, 11), (0, 11))
  editor.play("⏎c")
  assert_eq(editor.draw(), "{bl=https://a.b:https://a.b}\n{b:c}|")
  let editor = Editor::new(Document::new([]), input_rules=false)
  editor.play("https://a.b www.a.b⏎")
  assert_eq(editor.draw(), "https://a.b www.a.b\n|")
  // In a long line only what is near is looked at.
  let editor = played("x".repeat(3000))
  editor.play("https://a.b ")
  assert_true(!editor.draw().contains("{l="))
}

///|
test "a scheme of the app is one everywhere, and code never is" {
  let url = "nb-test://page/1"
  let html = "<a href=\"\{url}\">a</a>"
  assert_eq(html_drawn(html), "|a")
  for
    name in [
      "javascript", "JavaScript", "vbscript", "data", "blob", "", "1a", "a b", "a:",
      "é",
    ] {
    assert_eq((name, allow_scheme(name)), (name, false))
  }
  assert_true(allow_scheme("NB-Test"))
  assert_eq(html_drawn(html), "{l=\{url}:|a}")
  let document = read_html(html).document
  assert_eq(read_json(write_json(document)), document)
  assert_eq(read_html(html_of(document)).document, document)
  assert_eq(read_markdown(markdown_of(document)).document, document)
  assert_true(Link::new(url).unwrap().is_absolute())
  assert_eq(played("\{url} ").draw(), "{l=\{url}:\{url}} |")
  // A picture comes from the web or from the app's own place.
  assert_eq(Picture::new(url).url, "")
  ignore(schemes.remove("nb-test"))
}
