///|
/// A document without its ids: what each block is, and its levels as a reader sees them.
fn seen(document : Document) -> Array[(Array[(String, Bool)], Body)] {
  let blocks = Blocks(document)
  let outline = blocks.outline(0, blocks.list.length())
  blocks.list.mapi((i, block) => {
    let levels = outline[i].map(one => {
      let name = match one.level {
        Quote(_) => "quote"
        Item(_, Bullet) => "bullet"
        Item(_, Ordered(_)) => "\{one.number}"
        Item(_, Task(done)) => "task \{done}"
      }
      (name, one.first)
    })
    (levels, block.body)
  })
}

///|
test "JSON has all of a document" {
  for seed in 0..<200 {
    let dice = Dice(seed.to_uint64())
    let document = dice.document(1 + dice.below(12))
    assert_eq(read_json(write_json(document)), document)
  }
  let document = Document::new([
    Block::new(
      Paragraph(
        Inlines::new("a", style={
          ..plain_style,
          link: Link::new("/b", title="t"),
          color: Some(Tone(Pink)),
          highlight: Some(rgb(1, 171, 255)),
        }),
      ),
      levels=[Item(18446744073709551615UL, Ordered(999999999))],
    ),
  ])
  assert_eq(
    write_json(document),
    (
      #|{"version":1,"blocks":[{"id":"1","levels":[{"ordered":"18446744073709551615","start":999999999}],"kind":"paragraph","text":[{"text":"a","link":{"url":"/b","title":"t"},"color":"pink","highlight":"#01abff"}]}]}
    ),
  )
  assert_eq(read_json(write_json(document)), document)
}

///|
test "JSON that is no document is an error" {
  let blocks = (blocks : String) => "{\"version\":1,\"blocks\":[\{blocks}]}"
  let good = "{\"id\":\"1\",\"kind\":\"divider\"}"
  assert_eq(read_json(blocks(good)).blocks.length(), 1)
  let bad = [
    "",
    "nul",
    "[]",
    "1",
    "{}",
    "{\"version\":1}",
    "{\"version\":2,\"blocks\":[]}",
    "{\"version\":\"1\",\"blocks\":[]}",
    "{\"version\":1.5,\"blocks\":[]}",
    blocks(""),
    blocks("1"),
    blocks("{}"),
    blocks("\{good},\{good}"),
    blocks("{\"id\":1,\"kind\":\"divider\"}"),
    blocks("{\"id\":\"0\",\"kind\":\"divider\"}"),
    blocks("{\"id\":\"-1\",\"kind\":\"divider\"}"),
    blocks("{\"id\":\"18446744073709551616\",\"kind\":\"divider\"}"),
    blocks("{\"id\":\"99999999999999999999\",\"kind\":\"divider\"}"),
    blocks("{\"id\":\"1\",\"kind\":\"video\"}"),
    blocks("{\"id\":\"1\",\"kind\":\"paragraph\"}"),
    blocks("{\"id\":\"1\",\"kind\":\"paragraph\",\"text\":\"a\"}"),
    blocks("{\"id\":\"1\",\"kind\":\"paragraph\",\"text\":[{\"text\":1}]}"),
    blocks(
      "{\"id\":\"1\",\"kind\":\"paragraph\",\"text\":[{\"text\":\"a\",\"bold\":1}]}",
    ),
    blocks(
      "{\"id\":\"1\",\"kind\":\"paragraph\",\"text\":[{\"text\":\"a\",\"color\":\"mud\"}]}",
    ),
    blocks(
      "{\"id\":\"1\",\"kind\":\"paragraph\",\"text\":[{\"text\":\"a\",\"color\":\"#12345g\"}]}",
    ),
    blocks("{\"id\":\"1\",\"kind\":\"heading\",\"level\":7,\"text\":[]}"),
    blocks("{\"id\":\"1\",\"kind\":\"heading\",\"level\":1e99,\"text\":[]}"),
    blocks("{\"id\":\"1\",\"kind\":\"divider\",\"levels\":[{\"box\":\"2\"}]}"),
    blocks(
      "{\"id\":\"1\",\"kind\":\"divider\",\"levels\":[{\"ordered\":\"2\",\"start\":-1}]}",
    ),
    blocks(
      "{\"id\":\"1\",\"kind\":\"picture\",\"picture\":{\"url\":\"a\",\"width\":0}}",
    ),
    blocks(
      "{\"id\":\"1\",\"kind\":\"divider\",\"levels\":[" +
      "{\"quote\":\"2\"},".repeat(32) +
      "{\"quote\":\"2\"}]}",
    ),
    "[".repeat(100000),
    "{\"a\":".repeat(100000),
  ]
  for text in bad {
    let error : FormatError? = try read_json(text) catch {
      error => Some(error)
    } noraise {
      _ => None
    }
    guard error is Some(Invalid(why)) && !why.is_empty() else {
      fail("read: \{text[:200]}")
    }
  }
  // A target that is not safe is left out, and so is what no text can have.
  let document = read_json(
    blocks(
      "{\"id\":\"1\",\"kind\":\"paragraph\",\"text\":[{\"text\":\"a\\u0000\\ufffc\",\"link\":{\"url\":\"javascript:b\"}}]}",
    ),
  )
  assert_eq(document.blocks[0].body, Paragraph(Inlines::new("a")))
  let large = blocks(
    Array::makei(30, i => "{\"id\":\"\{i + 1}\",\"kind\":\"divider\"}").join(
      ",",
    ),
  )
  assert_eq(read_json(large).blocks.length(), 30)
  let too_large = (f : () -> Document raise FormatError) => {
    try f() catch {
      TooLarge => true
      _ => false
    } noraise {
      _ => false
    }
  }
  assert_true(too_large(() => read_json(large, max_blocks=29)))
  assert_true(too_large(() => read_json(large, max_units=100)))
}

///|
test "edits go to a peer as JSON" {
  let (a, b) = peers("one⏎- two⏎three")
  let dice = Dice(5UL)
  for _ in 0..<300 {
    random_select(dice, a)
    let update = if dice.below(3) == 0 {
      a.insert(dice.word(), at_ms=0UL)
    } else {
      a.run(random_command(dice, a), at_ms=0UL)
    }
    if update is Some({ edits, .. }) && !edits.is_empty() {
      guard b.apply_remote(read_edits(write_edits(edits))) is Some(_) else {
        fail("refused")
      }
    }
    assert_eq(b.blocks.list, a.blocks.list)
    if a.count() > 60 {
      break
    }
  }
  for
    text in [
      "{\"version\":1}", "{\"version\":1,\"edits\":[{}]}", "{\"version\":1,\"edits\":[{\"from\":\"start\",\"to\":\"end\",\"text\":[],\"blocks\":[]}]}",
    ] {
    let refused = try read_edits(text) catch {
      _ => true
    } noraise {
      _ => false
    }
    assert_true(refused)
  }
}

///|
test "plain text" {
  let editor = played("1. a⏎⇥b⏎⏎⏎# c⏎> d⏎⏎---e")
  assert_eq(
    write_text(editor.document().to_slice()),
    "1. a\n  1. b\nc\n> d\n---\ne",
  )
  let read = read_text("a\r\n\nb")
  assert_eq(seen(read.document).map(b => b.1), [
    Paragraph(Inlines::new("a")),
    Paragraph(no_inlines),
    Paragraph(Inlines::new("b")),
  ])
  assert_true(!read.cut)
  assert_true(read_text("a\nb", max_blocks=1).cut)
  assert_true(read_text("a\nb", max_units=2).cut)
  // One line is text to paste, not a block.
  assert_eq(read_text("a").document.to_slice(), Slice::text(Inlines::new("a")))
}

///|
fn markdown_of(document : Document) -> String {
  write_markdown(document.to_slice())
}

///|
test "Markdown out" {
  let cases = [
    ("a⏎b", "a\n\nb\n"),
    ("# a⏎b", "# a\n\nb\n"),
    ("- a⏎b⏎⇥c⏎⏎⏎d", "- a\n- b\n  - c\n\nd\n"),
    ("1. a⏎b⏎⏎c", "1. a\n2. b\n\nc\n"),
    ("[x] a⏎b", "- [x] a\n- [ ] b\n"),
    ("> a⏎b⏎⏎c", "> a\n>\n> b\n\nc\n"),
    ("> - a⏎⏎b", "> - a\n>\n> b\n"),
    ("```mbt⏎let a⏎⏎b", "```mbt\nlet a\n\nb\n```\n"),
    ("a↵b", "a\\\nb\n"),
    ("a ---", "a ---\n"),
    ("a **b *c* d** e", "a **b *c* d** e\n"),
    ("**b**c", "**b**c\n"),
    ("a [b](https://c.d) e", "a [b](https://c.d) e\n"),
    ("a_b 2*3 <c> #d", "a_b 2\\*3 \\<c> #d\n"),
    ("---a", "---\n\na\n"),
  ]
  for case in cases {
    let (keys, markdown) = case
    assert_eq((keys, markdown_of(played(keys).document())), (keys, markdown))
  }
}

///|
/// The same without what Markdown has not.
fn as_markdown(document : Document) -> Document {
  let style_of = (style : Style) => {
    ..style,
    underline: false,
    color: None,
    highlight: None,
  }
  let blocks = document.blocks
    .iter()
    .map(block => {
      let body : Body = match block.body {
        Paragraph(text) | Heading(_, text) as body => {
          let out = InlinesBuilder()
          for run in text.runs {
            match run.atom {
              Some(Mention(mention)) =>
                out.add_text(mention.label, style_of(run.style))
              Some(Picture(picture)) =>
                out.add_atom(
                  Picture({ ..picture, width: None, height: None, }),
                  { ..plain_style, link: run.style.link, },
                )
              None =>
                out.add_text(
                  text.text[run.start:run.end].to_owned(),
                  style_of(run.style),
                )
            }
          }
          body.with_inlines(out.done())
        }
        Picture(picture) => Picture({ ..picture, width: None, height: None, })
        Custom(custom) => Paragraph(Inlines::new(custom.text))
        body => body
      }
      { ..block, body, }
    })
    .collect()
  { blocks: ReadOnlyArray::from_array(blocks), }
}

///|
/// The same with no bold, italic or struck spaces. Markdown keeps those only within a style.
fn quiet(document : Document) -> Document {
  let blocks = document.blocks
    .iter()
    .map(block => {
      guard block.body is (Paragraph(text) | Heading(_, text)) else {
        return block
      }
      let out = InlinesBuilder()
      for run in text.runs {
        for i in run.start..<run.end {
          let style = if is_space(text.text.code_unit_at(i).to_int()) &&
            !run.style.code {
            { ..run.style, bold: false, italic: false, strike: false, }
          } else {
            run.style
          }
          out.text.write_view(text.text.unsafe_substring(start=i, end=i + 1))
          out.push(1, style, run.atom)
        }
      }
      { ..block, body: block.body.with_inlines(out.done()), }
    })
    .collect()
  { blocks: ReadOnlyArray::from_array(blocks), }
}

///|
fn check_markdown(document : Document) -> Unit raise {
  let markdown = markdown_of(document)
  let back = read_markdown(markdown)
  assert_true(!back.cut)
  if seen(quiet(back.document)) != seen(quiet(as_markdown(document))) {
    let draw = (document : Document) => Editor::new(document).draw()
    fail(
      "\n\{markdown}is\n\{draw(back.document)}\nand not\n\{draw(as_markdown(document))}",
    )
  }
}

///|
test "any text comes back from Markdown" {
  let dice = Dice(77UL)
  let parts = [
    "a", "b", "word", "1", "12", " ", "  ", "\t", "\n", "*", "**", "_", "__", "`",
    "```", "~", "~~", "~~~", "#", "##", "-", "---", "+", "=", "===", ">", "<", "<b>",
    "</b>", "&", "&amp;", "&#32;", "\\", "|", "[", "]", "(", ")", "[a](b)", "![",
    "!", "[x]", "[ ]", "[a]: b", ":", ":--", "://", "http", "https://a.b", "www.a.b",
    "a@b.c", ".", "1.", "2)", "中", "。", "👍", "e\u{301}", "\"", "'", "/", "{",
    "}", "\u{A0}", "\u{3000}",
  ]
  for _ in 0..<20000 {
    let text = StringBuilder()
    for _ in 0..<(1 + dice.below(8)) {
      text.write_string(dice.pick(parts))
    }
    // Line breaks at the ends are none.
    let text = "x\{text}x"[1:].to_owned()
    let text = text[:text.length() - 1]
      .trim_start(chars="\n")
      .trim_end(chars="\n")
    guard !is_blank(text.to_owned()) else { continue }
    let body : Body = match dice.below(4) {
      0 => Heading(H2, Inlines::new(text.to_owned()))
      _ => Paragraph(Inlines::new(text.to_owned()))
    }
    let levels : Array[Level] = match dice.below(5) {
      0 => [Item(50UL, Bullet)]
      1 => [Quote(50UL)]
      _ => []
    }
    // An item with nothing but a box is a task.
    guard !(text is ("[ ]" | "[x]")) else { continue }
    check_markdown(Document::new([Block::new(body, levels~)]))
  }
}

///|
test "styles of whole words come back from Markdown" {
  let dice = Dice(78UL)
  for _ in 0..<4000 {
    let out = InlinesBuilder()
    let count = 1 + dice.below(7)
    let mut style = plain_style
    for i in 0..<count {
      let next = if dice.below(2) == 0 { dice.style() } else { style }
      if i > 0 {
        // The space has what both sides have.
        out.add_text(" ", {
          ..plain_style,
          bold: style.bold && next.bold,
          italic: style.italic && next.italic,
          strike: style.strike && next.strike,
          link: if style.link == next.link {
            style.link
          } else {
            None
          },
        })
      }
      out.add_text(dice.pick(["one", "zwei", "三", "*4", "f_u"]), next)
      style = next
    }
    check_markdown(Document::new([Block::new(Paragraph(out.done()))]))
  }
}

///|
test "blocks come back from Markdown" {
  let dice = Dice(79UL)
  for _ in 0..<3000 {
    let document = dice.document(1 + dice.below(8))
    let blocks = document.blocks
      .iter()
      .map(block => {
        let words = Inlines::new(
          dice.pick(["one", "two three", "- 4", "1. five"]),
        )
        let body : Body = match block.body {
          Paragraph(_) => Paragraph(words)
          Heading(level, _) => Heading(level, words)
          Code(language, _) =>
            Code(
              language,
              dice.pick(["", "a", "a\n\n  b  ", "```", "\n", " a\n~~~~`", "> a"]),
            )
          body => body
        }
        { ..block, body, }
      })
      .collect()
    let blocks = Blocks({ blocks: ReadOnlyArray::from_array(blocks), })
    // Two quotes that touch are one in Markdown when a list is between their marks.
    check_markdown({ blocks: ReadOnlyArray::from_array(blocks.list), })
  }
}

///|
test "Markdown in" {
  let read = (text : String) => Editor::new(read_markdown(text).document).draw()
  assert_eq(
    read(
      (
        #|# T
        #|
        #|a **b** `c` [d](javascript:e) [f](g)
        #|
        #|1. x
        #|   y
        #|2. - [x] z
        #|   - [ ]
        #|
        #|> q
        #|
        #|![p](https://a.b/c.png)
      ),
    ),
    (
      #|# |T
      #|a {b:b} {c:c} d {l=g:f}
      #|1. x y
      #|2. [x] z
      #|  [ ] 
      #|> q
      #|(https://a.b/c.png)
    ),
  )
  assert_eq(read(""), "|")
  assert_true(read_markdown("a\n\nb", max_blocks=1).cut)
  assert_true(read_markdown("a\n\nb", max_units=2).cut)
}

///|
test "a Markdown table comes back as it was" {
  let table =
    #|| a | b\|c |
    #|| :-- | --: |
    #|| **d** | `e\|f` |
    #|| g | |
  let document = read_markdown(
      "x\n\n" +
      table +
      "\n\n- y\n\n  " +
      table.replace_all(old="\n", new="\n  ") +
      "\n",
    ).document
  guard document.blocks[1].body is Custom(custom) else { fail("no table") }
  assert_eq(custom.kind, markdown_table)
  assert_eq(custom.data, table)
  assert_eq(custom.text, "a\tb|c\nd\te|f\ng\t")
  assert_eq(document.blocks[3].body, Custom(custom))
  let again = read_markdown(markdown_of(document)).document
  assert_eq(seen(again), seen(document))
}
