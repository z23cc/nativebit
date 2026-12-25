///|
let sample : String = "# Heading\r\n\r\n[late] with **bold** and *emphasis*  \n" +
  "![alt](image) and [a](url) ~~gone~~ `x`\n\n" +
  "> Quote\n> - inner\n\n1. one\n2. [x] two\n\n---\n\n" +
  "    indented\n\n```mbt\nlet x = 1\n```\n\n" +
  "intro\n| A | B |\n| :- | -: |\n| 1 | 2 |\n\n" +
  "标题\n====\n\n[late]: /target \"name\"\r\nend **unfinished"

///|
fn check_update(
  stream : @markdown.Stream,
  source : String,
  growing : Bool,
) -> Unit raise {
  let before = stream.blocks()
  stream.update(source, growing~)
  let after = stream.blocks()
  let kept = stream.kept()
  let expected = if growing {
    let fresh = @markdown.Stream::new()
    fresh.update(source)
    fresh.blocks()
  } else {
    @markdown.parse(source).blocks
  }
  let msg = "growing=\{growing} at \{source.length()} units"
  assert_true(after == expected, msg~)
  assert_true(
    kept >= 0 && kept <= before.length() && kept <= after.length(),
    msg~,
  )
  for i in 0..<kept {
    assert_true(physical_equal(before[i], after[i]), msg~)
  }
  assert_true(stream.blocks(start=kept) == after[kept:].to_owned(), msg~)
}

///|
test "every prefix agrees with a fresh read, including split CRLF and a late definition" {
  for growing in [false, true] {
    let stream = @markdown.Stream::new()
    let mut reused = false
    for end in 0..<(sample.length() + 1) {
      check_update(stream, sample[:end].to_owned(), growing)
      reused = reused || stream.kept() > 0
    }
    assert_true(reused)
    check_update(stream, sample, false)
  }
}

///|
test "tags of details in any order agree with a fresh read at every prefix" {
  let parts = [
    "<details>", "<details open>", "<summary>S</summary>", "</details>", "</details>",
    "text", " ", "\n", "\n\n", "\n\n", "- ", "> ", "```", "`", "\\", "# ", "    ",
  ]
  let mut seed = 7U
  for _ in 0..<60 {
    let text = StringBuilder()
    for _ in 0..<24 {
      seed = seed * 1664525U + 1013904223U
      text.write_string(
        parts[(seed / 65536U % parts.length().reinterpret_as_uint()).reinterpret_as_int()],
      )
    }
    let text = text.to_string()
    let stream = @markdown.Stream::new()
    for end in 0..<=text.length() {
      check_update(stream, text[:end].to_owned(), true)
    }
    check_update(stream, text, false)
  }
}

///|
test "variable chunks, replacement and truncation agree with fresh reads" {
  let stream = @markdown.Stream::new()
  let mut seed = 12345U
  let mut end = 0
  while end < sample.length() {
    seed = seed * 1664525U + 1013904223U
    end = (end + 1 + (seed % 19U).reinterpret_as_int()).min(sample.length())
    check_update(stream, sample[:end].to_owned(), true)
  }
  check_update(stream, sample, false)
  for
    source in ["new\n\n> changed\n\nend", "new\n\n> changed\n\nmore", "new", ""] {
    check_update(stream, source, true)
    assert_eq(stream.kept(), 0)
    check_update(stream, source, false)
  }
}

///|
test "a late definition invalidates an already retained paragraph" {
  let stream = @markdown.Stream::new()
  check_update(stream, "[a]\n\nb", true)
  check_update(stream, "[a]\n\nbc\n\n", true)
  assert_eq(stream.kept(), 1)
  assert_eq(dump(stream.blocks()), "p[{:[a]}]p[{:bc}]")
  check_update(stream, "[a]\n\nbc\n\n[a]: /url\n", true)
  assert_eq(stream.kept(), 0)
  assert_eq(dump(stream.blocks()), "p[{|/url|:a}]p[{:bc}]")
}

///|
test "unfinished markers are hidden until their content arrives" {
  for
    (source, expected) in [
      ("**", ""),
      ("**bo", "p[{s:bo}]"),
      ("[a](htt", "p[{:a}]"),
      ("![a](", "p[]"),
      ("```", ""),
      ("| a | b |\n| :- | :", "table[[{:a}{:b}]]"),
      ("- [x", ""),
    ] {
    let stream = @markdown.Stream::new()
    stream.update(source)
    assert_eq(dump(stream.blocks()), expected, msg=source)
    check_update(stream, source, false)
  }
}

///|
fn closed_code(blocks : Array[@markdown.Block]) -> Array[String] {
  let out = []
  for block in blocks {
    match block {
      Code(code) => if !code.open { out.push(code.code) }
      Quote(blocks) => out.append(closed_code(blocks))
      List(list) =>
        for item in list.items {
          out.append(closed_code(item.blocks))
        }
      _ => ()
    }
  }
  out
}

///|
test "a code block is closed only when nothing that follows can change it" {
  for
    (text, all) in [
      ("```a\nx\n```\nend\n", ["x"]),
      ("```a\r\nx\r\n```\r\nend\r\n", ["x"]),
      ("> ~~~a\n> x\n> y\n> ~~~\nend\n", ["x\ny"]),
      (" > > ~~~a\n > > x\n > > y\nend\n", ["x\ny"]),
      ("- > ```a\n  > x\n  > y\n\n  tail\n", ["x\ny"]),
      ("- ```a\n  x\n\n  y\nout\n", ["x\n\ny"]),
      ("    ab\n    cd\n\n\n    ef\n\nend\n", ["ab\ncd\n\n\nef"]),
      ("1.     a\n\n       b\n2. x\n", ["a\n\nb"]),
      ("\ta\n\tb\nend\n", ["a\nb"]),
    ] {
    for math in [None, Some(@markdown.MathSyntax::tex())] {
      let stream = @markdown.Stream::new(math?)
      let mut before = []
      for i in 1..<=text.length() {
        stream.update(text[:i].to_owned())
        let now = closed_code(stream.blocks())
        assert_true(now.length() >= before.length(), msg=text[:i].to_owned())
        assert_eq(now[:before.length()].to_owned(), before)
        before = now
      }
      assert_eq(before, all)
    }
  }
}
