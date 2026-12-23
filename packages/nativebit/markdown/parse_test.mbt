///|
test "a table takes only the preceding line and keeps alignment and ragged rows" {
  let source = "intro\n| L | C | R | N |\n| :-- | :-: | --: | - |\n" +
    "| a\\|b | `x\\|y` | **bold** | z | extra |\n| only | two |\n| `a|b` |\n"
  guard @markdown.parse(source).blocks is [Paragraph(lead), Table(table)] else {
    fail("expected an introductory paragraph and a table")
  }
  assert_eq(@markdown.plain_text(lead), "intro")
  assert_true(table.align == [Left, Center, Right, Natural])
  assert_eq(table.header.map(@markdown.plain_text), ["L", "C", "R", "N"])
  assert_eq(table.rows.map(row => row.map(@markdown.plain_text)), [
    ["a|b", "x|y", "bold", "z"],
    ["only", "two"],
    ["`a", "b`"],
  ])
  assert_true(table.rows[0][1] is [Text({ code: true, .. })])
  assert_true(table.rows[0][2] is [Text({ strong: true, .. })])
}

///|
test "table delimiters need a matching header with at most 128 columns" {
  for (headers, columns) in [(1, 2), (3, 2), (128, 128), (129, 129)] {
    let header = "| h ".repeat(headers) + "|"
    let line = "| - ".repeat(columns) + "|"
    let blocks = @markdown.parse(header + "\n" + line).blocks
    if headers == 128 {
      guard blocks is [Table(table)] else { fail("128 columns are allowed") }
      assert_eq(table.header.length(), 128)
      assert_eq(table.align.length(), 128)
    } else {
      guard blocks is [Paragraph(runs)] else { fail("expected plain lines") }
      assert_eq(@markdown.plain_text(runs), header + " " + line)
    }
  }
}

///|
test "task boxes need a following blank and only double tildes strike text" {
  for
    (source, expected) in [
      (
        "- [ ] todo\n- [x] done\n- [X] **yes**\n- [x]no\n- [y] no", "ul[li[[false]{:todo}]li[[true]{:done}]li[[true]{s:yes}]li[{:[x]no}]li[{:[y] no}]]",
      ),
      ("2. [x] done\n3. normal", "ol2[li[[true]{:done}]li[{:normal}]]"),
      ("1~5 ~plain~ ~~a **b**~~", "p[{:1~5 ~plain~ }{k:a }{ks:b}]"),
    ] {
    assert_eq(dump(@markdown.parse(source).blocks), expected, msg=source)
  }
}

///|
test "bare addresses keep balanced parentheses and stop before prose" {
  for
    (source, target, address, rest) in [
      ("https://a.io/a(b)).", "https://a.io/a(b)", "https://a.io/a(b)", ")."),
      ("http://a.io/p?!", "http://a.io/p", "http://a.io/p", "?!"),
      ("www.example.com,", "http://www.example.com", "www.example.com", ","),
      ("a+b@host.io!", "mailto:a+b@host.io", "a+b@host.io", "!"),
      ("https://a.io/路径", "https://a.io/", "https://a.io/", "路径"),
      ("www.a.io。続き", "http://www.a.io", "www.a.io", "。続き"),
    ] {
    guard @markdown.parse(source).blocks
      is [Paragraph([Text(span), Text(after)])] else {
      fail(source)
    }
    assert_true(
      span == @markdown.Span::new(address, link={ url: target, title: "", }),
      msg=source,
    )
    assert_true(after == @markdown.Span::new(rest), msg=source)
  }
  assert_eq(
    dump(@markdown.parse("[https://inner.io](/outer)").blocks),
    "p[{|/outer|:https://inner.io}]",
  )
}

///|
test "CJK emphasis handles adjacent words, quotes and full-width punctuation" {
  for
    (source, expected) in [
      ("**涨幅：**5%", "p[{s:涨幅：}{:5%}]"),
      ("这是**“重点”**内容", "p[{:这是}{s:“重点”}{:内容}]"),
      ("前*（注）*后", "p[{:前}{e:（注）}{:后}]"),
      (
        "これは**「重要」**です", "p[{:これは}{s:「重要」}{:です}]",
      ),
      ("한글**“강조”**문장", "p[{:한글}{s:“강조”}{:문장}]"),
      ("中\n文\nかな\n한글\nabc\n文", "p[{:中文かな한글 abc 文}]"),
      ("中  \n文", "p[{:中\n文}]"),
    ] {
    assert_eq(dump(@markdown.parse(source).blocks), expected, msg=source)
  }
}

///|
test "HTML tags stay text, named entities are limited and labels fold only ASCII" {
  for
    (source, expected) in [
      ("<div>ok</div>", "p[{:<div>ok</div>}]"),
      ("x <i title=\"hi\">y</i>", "p[{:x <i title=\"hi\">y</i>}]"),
      ("&amp; &copy; &NotEqualTilde;", "p[{:& © &NotEqualTilde;}]"),
      ("[ΑΓΩ]: /url\n\n[αγω] [ΑΓΩ]", "p[{:[αγω] }{|/url|:ΑΓΩ}]"),
    ] {
    assert_eq(dump(@markdown.parse(source).blocks), expected, msg=source)
  }
}

///|
test "a reference label accepts up to 999 characters between brackets" {
  for n in [998, 999, 1000] {
    let label = "[" + "x".repeat(n) + "]"
    let source = label + ": /u\n\n" + label
    let blocks = @markdown.parse(source).blocks
    if n <= 999 {
      assert_true(
        blocks is [Paragraph([Text({ link: Some({ url: "/u", .. }), .. })])],
      )
    } else {
      assert_true(blocks is [Paragraph(_), Paragraph(_)])
    }
  }
}
