///|
let sizes : Array[Int32] = [50_000, 200_000]

///|
test "unpaired delimiters and failed address, entity and tag scans preserve literal text" {
  for n in sizes {
    for
      pattern in [
        "[", "![", "](", "[a](", "[a](<b", "[a](b 'c ", "*a ", "a* ", "_a", "~~a ",
        "~x~ ", "<a b=\"", "<ab:", "&unknown;", "&#", "a.b.", "a@b", "|-:",
      ] {
      let source = pattern.repeat(n / pattern.length()) + "z"
      guard @markdown.parse(source).blocks is [Paragraph([Text(span)])] else {
        fail("unexpected block or style in \{pattern}")
      }
      assert_true(span == @markdown.Span::new(source), msg=pattern)
    }
  }
}

///|
test "unmatched backtick runs of increasing lengths never close each other" {
  for n in sizes {
    let source = StringBuilder()
    let mut width = 1
    let mut length = 0
    while length < n {
      source.write_char('a')
      source.write_string("`".repeat(width))
      length += width + 1
      width += 1
    }
    let text = source.to_string()
    guard @markdown.parse(text).blocks is [Paragraph([Text(span)])] else {
      fail("unmatched runs must stay literal")
    }
    assert_true(span == @markdown.Span::new(text))
  }
}

///|
test "a long address suffix stays outside the link" {
  for n in sizes {
    let tail = ")".repeat(n)
    let url = "https://a.io/(b)"
    guard @markdown.parse(url + tail).blocks
      is [Paragraph([Text(link), Text(rest)])] else {
      fail("expected a link and its trailing punctuation")
    }
    assert_true(link.link is Some(target) && target.url == url)
    assert_true(rest == @markdown.Span::new(tail))
  }
}

///|
test "many short lines keep list items, code lines, definitions and table cells separate" {
  for n in sizes {
    let count = n / 4
    guard @markdown.parse("- a\n".repeat(count)).blocks is [List(list)] else {
      fail("expected a single list")
    }
    assert_true(list.tight)
    assert_eq(list.items.length(), count)
    guard @markdown.parse("    a\n".repeat(n / 6)).blocks is [Code(code)] else {
      fail("expected one indented block")
    }
    assert_eq(code.code.length(), n / 6 * 2 - 1)
    let defs = "[a]: /u\n".repeat(n / 8)
    assert_eq(dump(@markdown.parse(defs + "\n[a]").blocks), "p[{|/u|:a}]")
    let header = "h|".repeat(128) + "\n" + "-|".repeat(128) + "\n"
    guard @markdown.parse(header + "x\n".repeat(n / 2)).blocks is [Table(table)] else {
      fail("expected a wide table")
    }
    assert_eq(table.header.length(), 128)
    assert_eq(table.rows.length(), n / 2)
    assert_true(table.rows.all(row => row.length() == 1))
  }
}

///|
test "quote and list nesting stop at 32 and preserve all deeper markers" {
  for depth in [10_000, 40_000] {
    for marker in ["> ", "- "] {
      let mut blocks = @markdown.parse(marker.repeat(depth) + "x").blocks
      for _ in 0..<32 {
        blocks = match blocks {
          [Quote(children)] if marker == "> " => children
          [List({ items: [item], .. })] if marker == "- " => item.blocks
          _ => fail("missing level of \{marker}")
        }
      }
      guard blocks is [Paragraph(runs)] else {
        fail("expected literal markers")
      }
      assert_true(@markdown.plain_text(runs) == marker.repeat(depth - 32) + "x")
    }
  }
}

///|
test "definitions do not change deep unmatched brackets or links inside nested image descriptions" {
  for n in [10_000, 40_000] {
    let brackets = "[".repeat(n) + "z" + "]".repeat(n) + "."
    let images = "![".repeat(n) + "[a](b)".repeat(n) + "](p)".repeat(n)
    for prefix in ["", "[ref]: /url\n\n"] {
      for growing in [true, false] {
        let stream = @markdown.Stream::new()
        stream.update(prefix + brackets, growing~)
        guard stream.blocks() is [Paragraph([Text(span)])] else {
          fail("expected literal brackets")
        }
        assert_true(span.text == brackets)
        stream.update(prefix + images, growing~)
        guard stream.blocks() is [Paragraph([Image(image)])] else {
          fail("expected one outer image")
        }
        assert_eq(image.url, "p")
        assert_true(image.alt == "a".repeat(n))
      }
    }
  }
}

///|
test "deep emphasis stacks flatten without losing the innermost text" {
  for n in [10_000, 40_000] {
    let emphasis = "*a ".repeat(n) + "b" + " a*".repeat(n)
    guard @markdown.parse(emphasis).blocks is [Paragraph([Text(piece)])] else {
      fail("expected one run of emphasis")
    }
    assert_true(piece.emphasis && !piece.strong)
    assert_true(piece.text == "a ".repeat(n) + "b" + " a".repeat(n))
  }
}

///|
test "inline tags that nothing opened cost no more than their text" {
  for n in sizes {
    let count = n / 11
    let source = "<sub>".repeat(count) + "z" + "</kbd>".repeat(count) + "y"
    guard @markdown.parse(source).blocks is [Paragraph([Text(span)])] else {
      fail("expected one piece of text")
    }
    assert_true(span == @markdown.Span::new("zy", tag=Subscript))
  }
}

///|
test "many tags of details on one line cost no more than their text" {
  for n in sizes {
    for
      tags in [
        ("<summary></summary>", ""),
        ("<details>", ""),
        ("", "</details>"),
        ("<details>", "</details>"),
        ("<details><summary>", ""),
      ] {
      let count = n / (tags.0.length() + tags.1.length())
      let line = "<details>\{tags.0.repeat(count)}z\{tags.1.repeat(count)}"
      let blocks = @markdown.parse("\{line}</details>\n\nAfter").blocks
      assert_true(blocks[0] is Details(_, _, _), msg=tags.0)
      ignore(@markdown.parse("<details>\n\{tags.1.repeat(count)}Tail"))
    }
  }
}

///|
test "a definition used many times has its hover address worked out once" {
  let host = "https://ex\u{0430}mple.org/"
  for n in sizes {
    let url = host + "x".repeat(n)
    let text = "[a]: \{url}\n\n" + "[a] **[a]** ".repeat(n / 12)
    guard @markdown.parse(text).blocks is [Paragraph(runs)] else {
      fail("expected one paragraph")
    }
    let links = runs.filter_map(run => {
      if run is Text({ link: Some(link), .. }) {
        Some(link)
      } else {
        None
      }
    })
    assert_eq(links.length(), n / 12 * 2)
    assert_eq(links[1].number, 2)
    assert_true(links[1].title.has_suffix(" (xn--exmple-4nf.org)"))
  }
  // The encoding is quadratic, so a host longer than any name keeps its address.
  let long = "https://a" + "\u{0430}\u{0431}".repeat(100000) + ".org"
  assert_eq(@markdown.idn_hover(long), None)
}

///|
test "a picture keeps its own title and never gets a hover address" {
  let url = "https://ex\u{0430}mple.org/a.png"
  for source in ["![a](\{url})", "![a]\n\n[a]: \{url}"] {
    guard @markdown.parse(source).blocks is [Paragraph([Image(image)])] else {
      fail("expected a picture")
    }
    assert_eq((image.url, image.title), (url, ""))
  }
}
