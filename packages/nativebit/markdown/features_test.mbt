///|
fn spans_of(doc : @markdown.Document) -> Array[@markdown.Span] {
  let out : Array[@markdown.Span] = []
  collect_spans(doc.blocks, out)
  out
}

///|
fn collect_spans(
  blocks : Array[@markdown.Block],
  out : Array[@markdown.Span],
) -> Unit {
  for block in blocks {
    match block {
      Paragraph(inlines) | Heading(_, inlines) =>
        for inline in inlines {
          if inline is Text(span) {
            out.push(span)
          }
        }
      Quote(children) => collect_spans(children, out)
      List(data) =>
        for item in data.items {
          collect_spans(item.blocks, out)
        }
      Details(_, summary, children) => {
        for inline in summary {
          if inline is Text(span) {
            out.push(span)
          }
        }
        collect_spans(children, out)
      }
      _ => ()
    }
  }
}

///|
test "footnote references number in first-use order and link both ways" {
  let doc = @markdown.parse(
    "First[^b] and second[^a].\n\n[^a]: Alpha note.\n\n[^b]: Beta note with a [link](https://example.org).\n",
  )
  let spans = spans_of(doc)
  let refs = spans.filter(s => s.tag is Footnote)
  assert_eq(refs.map(s => s.text), ["1", "2"])
  assert_eq(refs[0].link.unwrap().url, "#fn-b")
  assert_eq(refs[1].link.unwrap().url, "#fn-a")
  // The definitions stand at the end, opening with a link back.
  let last = doc.blocks[doc.blocks.length() - 1]
  let prev = doc.blocks[doc.blocks.length() - 2]
  guard prev is Paragraph(a) && last is Paragraph(b) else {
    fail("definitions at the end")
  }
  assert_eq(
    a[0],
    Text(@markdown.Span::new("1. ", link=@markdown.Link::new("#fnref-b"))),
  )
  assert_eq(
    b[0],
    Text(@markdown.Span::new("2. ", link=@markdown.Link::new("#fnref-a"))),
  )
}

///|
test "an unknown footnote and an unreferenced definition stay out" {
  let doc = @markdown.parse("Text[^nope] here.\n\n[^other]: Never used.\n")
  let spans = spans_of(doc)
  assert_true(spans.any(s => s.text.contains("[^nope]")))
  assert_true(!spans.any(s => s.text.contains("Never used")))
}

///|
test "inline tags style their text and unknown tags stay text" {
  let doc = @markdown.parse(
    "Press <kbd>Ctrl</kbd> and <mark>this</mark>, H<sub>2</sub>O, x<sup>2</sup>, <u>under</u>, a<br>b, <blink>no</blink>.",
  )
  let spans = spans_of(doc)
  let tagged = spans.filter(s => !(s.tag is Plain))
  let kinds = tagged.map(s => (s.text, s.tag))
  assert_true(kinds.contains(("Ctrl", Keyboard)))
  assert_true(kinds.contains(("this", Marked)))
  assert_true(kinds.contains(("2", Subscript)))
  assert_true(kinds.contains(("2", Superscript)))
  assert_true(kinds.contains(("under", Underlined)))
  assert_true(spans.any(s => s.text.contains("\n")))
  assert_true(spans.any(s => s.text.contains("<blink>")))
}

///|
test "details carry their summary and open state" {
  let doc = @markdown.parse(
    "<details>\n<summary>More</summary>\n\nHidden body.\n\n</details>\n",
  )
  guard doc.blocks[0] is Details(open, summary, children) else {
    fail("details block")
  }
  assert_eq(open, false)
  assert_eq(@markdown.plain_text(summary), "More")
  assert_eq(children.length(), 1)
  let open_doc = @markdown.parse(
    "<details open>\n<summary>Shown</summary>\n\nBody.\n\n</details>\n",
  )
  guard open_doc.blocks[0] is Details(starts_open, _, _) else {
    fail("open details")
  }
  assert_eq(starts_open, true)
}

///|
test "an internationalized mixed-script host hovers with punycode" {
  // Latin + Cyrillic look-alike host.
  let hover = @markdown.idn_hover("https://exаmple.org/path")
  assert_true(hover is Some(_))
  assert_true(hover.unwrap().contains("xn--"))
  assert_eq(@markdown.idn_hover("https://example.org/path"), None)
  assert_eq(@markdown.idn_hover("https://例子.中国/path"), None)
}

///|
test "many footnotes stay fast and numbered" {
  let mut text = ""
  for i in 0..<10000 {
    text = text + "Ref[^n\{i}] "
  }
  text = text + "\n"
  for i in 0..<10000 {
    text = text + "\n[^n\{i}]: Note \{i}."
  }
  let doc = @markdown.parse(text)
  let spans = spans_of(doc)
  let refs = spans.filter(s => s.tag is Footnote)
  assert_eq(refs.length(), 10000)
  assert_eq(refs[9999].text, "10000")
}

///|
test "a footnote that refers to itself does not loop" {
  let doc = @markdown.parse("See[^a].\n\n[^a]: Itself[^a] again.\n")
  let spans = spans_of(doc)
  assert_true(spans.any(s => s.text == "Itself"))
}

///|
test "details nested far past the cap degrade to text" {
  let mut text = ""
  for _ in 0..<1000 {
    text = text + "<details>\n"
  }
  text = text + "core"
  for _ in 0..<1000 {
    text = text + "\n</details>"
  }
  let doc = @markdown.parse(text)
  assert_true(doc.blocks[0] is Details(_, _, _))
}

///|
test "every prefix of a mixed sample stands" {
  let sample = "Text[^a] and <kbd>K</kbd>.\n\n<details>\n<summary>More</summary>\n\nBody[^a].\n\n</details>\n\n[^a]: The note.\n"
  for i in 0..<=sample.length() {
    let _ = @markdown.parse(sample[:i].to_owned())
  }
  let stream = @markdown.Stream::new()
  for i in 0..<=sample.length() {
    stream.update(sample[:i].to_owned(), growing=i < sample.length())
  }
  let done = @markdown.parse(sample)
  assert_true(done.blocks[0] is Paragraph(_))
}

///|
test "a megabyte of details openings stands" {
  let text = StringBuilder()
  while text.to_string().length() < 1_000_000 {
    text.write_string("<details>\n")
  }
  let doc = @markdown.parse(text.to_string())
  assert_true(doc.blocks[0] is Details(_, _, _))
}

///|
test "a details without an end and a lone closing tag stand" {
  let open = @markdown.parse("<details>\n<summary>S</summary>\n\nBody.\n")
  assert_true(open.blocks[0] is Details(_, _, _))
  let lone = @markdown.parse("</details>\n\nText.\n")
  assert_true(lone.blocks.length() >= 1)
}

///|
test "a closing tag after a paragraph or a list ends the fold" {
  let after_para = @markdown.parse(
    "<details>\n<summary>S</summary>\n\ntext\n</details>\n\nafter",
  )
  guard after_para.blocks[0] is Details(_, _, children) else {
    fail("details first")
  }
  assert_eq(children.length(), 1)
  assert_true(after_para.blocks[1] is Paragraph(_))
  let after_list = @markdown.parse(
    "<details>\n<summary>S</summary>\n\n- item\n\n</details>\n\nafter",
  )
  guard after_list.blocks[0] is Details(_, _, list_children) else {
    fail("details first")
  }
  assert_eq(list_children.length(), 1)
  assert_true(after_list.blocks[1] is Paragraph(_))
}

///|
test "text on the line of the tags is kept" {
  let doc = @markdown.parse(
    "<details><summary>S</summary>\n\nbody\n\n</details>\n\nafter",
  )
  guard doc.blocks[0] is Details(_, summary, children) else { fail("details") }
  assert_eq(@markdown.plain_text(summary), "S")
  assert_eq(children.length(), 1)
  let one_line = @markdown.parse(
    "<details><summary>S</summary>body</details>\n\nafter",
  )
  guard one_line.blocks[0] is Details(_, _, one_children) else {
    fail("details")
  }
  let body_text = match one_children[0] {
    Paragraph(a) => @markdown.plain_text(a)
    _ => ""
  }
  assert_true(body_text.contains("body"))
}

///|
/// Details in brackets with their summary, and everything else as its text.
fn folds(blocks : Array[@markdown.Block]) -> String {
  blocks
  .map(block => {
    match block {
      Details(_, summary, children) =>
        "[\{@markdown.plain_text(summary)}: \{folds(children)}]"
      Paragraph(text) => @markdown.plain_text(text)
      Heading(_, text) => "# \{@markdown.plain_text(text)}"
      Code(code) => "code(\{code.code.trim()})"
      Quote(children) => "> \{folds(children)}"
      List(list) => list.items.map(item => "- \{folds(item.blocks)}").join(" ")
      _ => "?"
    }
  })
  .join(" | ")
}

///|
test "a line that opens details reads as if each tag stood on its own line" {
  for
    case in [
      ("<details><summary>S</summary>B</details>\n\nAfter", "[S: B] | After"),
      ("<details><summary>S</summary></details>\n\nAfter", "[S: ] | After"),
      ("<details></details> \nAfter", "[: ] | After"),
      ("<details><summary>a</summary>A<details>", "[a: A<details>]"),
      (
        "<details><summary>a</summary><details><summary>b</summary>B</details> </details>\nAfter",
        "[a: [b: B]] | After",
      ),
      // No more than it opened, from the inside out.
      (
        "<details><summary>a</summary><details><summary>b</summary>B</details>\nin a",
        "[a: [b: B] | in a]",
      ),
      ("<details>B</details></details>\nAfter", "[: B</details>] | After"),
      ("B</details>\nAfter", "B</details> After"),
      // Another block than a text.
      ("<details># H</details>\nAfter", "[: # H] | After"),
      ("<details>- a</details>\nAfter", "[: - a] | After"),
      ("> <details>B</details>\n\nAfter", "> [: B] | After"),
      ("- <details>B</details>\n- b", "- [: B] - b"),
      // Escaped, or in code.
      ("<details>a\\</details>\nb", "[: a</details> b]"),
      ("<details>a\\\\</details>\nb", "[: a\\] | b"),
      ("<details>`</details>`\nb", "[: </details> b]"),
      ("<details>```x</details>\nb", "[: code(</details>\nb)]"),
      // One summary, also an empty one.
      (
        "<details><summary></summary><summary>S</summary>B</details>\nAfter", "[: <summary>S</summary>B] | After",
      ),
      // What stands behind a closing tag is there.
      ("<details>\n<summary>S</summary>\n\n</details>Tail", "[S: ] | Tail"),
      ("<details>\n\nB\n</details> Tail\nmore", "[: B] | Tail more"),
      ("<details>\n<details>\nB\n</details></details># H", "[: [: B]] | # H"),
      ("</details>Tail", "</details>Tail"),
      ("<details>\n~~~\n</details>x\n~~~", "[: code(</details>x)]"),
    ] {
    let (text, shape) = case
    assert_eq((text, folds(@markdown.parse(text).blocks)), (text, shape))
  }
}

///|
test "no letter of a tag soup is lost" {
  // A deterministic mix of tags, lists, quotes and paragraphs, each
  // with its own word; every word must survive.
  let mut seed = 12345
  let next = () => {
    seed = (seed * 1103515245 + 12345) % 1073741824
    seed
  }
  let words : Array[String] = []
  let text = StringBuilder()
  for i in 0..<60 {
    let word = "w\{i}"
    words.push(word)
    match next() % 5 {
      0 => text.write_string("<details><summary>\{word}</summary>\n\n")
      1 => text.write_string("\{word} in a paragraph.\n\n")
      2 => text.write_string("- \{word} in a list\n\n")
      3 => text.write_string("> \{word} in a quote\n\n")
      _ => text.write_string("lead \{word}\n</details>\n\n")
    }
  }
  let doc = @markdown.parse(text.to_string())
  let spans : Array[@markdown.Span] = []
  collect_spans(doc.blocks, spans)
  let all = spans.map(span => span.text).join(" ")
  for word in words {
    assert_true(all.contains(word), msg=word)
  }
}

///|
test "a link an author wrote is theirs, not a footnote" {
  let doc = @markdown.parse("<sup>[x](#fn-foo)</sup> and [^a]\n\n[^a]: note")
  let spans = spans_of(doc)
  let written = spans.filter(s => s.text == "x")
  assert_eq(written.length(), 1)
  assert_eq(written[0].link.unwrap().url, "#fn-foo")
  let refs = spans.filter(s => s.tag is Footnote)
  assert_eq(refs.map(s => s.text), ["1"])
}
