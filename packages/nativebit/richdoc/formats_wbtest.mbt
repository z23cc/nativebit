///|
/// A document without its ids: what each block is, and its levels as a reader sees them.
fn seen(document : Document) -> Array[(Array[(String, Bool)], Body)] {
  let blocks = Blocks(document)
  let outline = blocks.outline(0, blocks.list.length())
  blocks.list.mapi((i, block) => {
    let levels = outline[i].map(one => {
      let name = match one.level {
        Quote(_) => "quote"
        Fold(_) => "details"
        Item(_, Bullet) => "bullet"
        Item(_, Ordered(_)) => "\{one.number}"
        Item(_, Task(done)) => "task \{done}"
      }
      (name, one.first)
    })
    let body : Body = match block.body {
      Table({ columns, rows, header, }) =>
        Table({
          columns: ReadOnlyArray::from_iter(
            columns.iter().map(column => { ..column, id: 0UL, }),
          ),
          rows: ReadOnlyArray::from_iter(
            rows.iter().map(row => { ..row, id: 0UL, }),
          ),
          header,
        })
      body => body
    }
    (levels, body)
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
/// Text that no one types, as an app may hand it over.
fn Dice::odd_text(self : Dice) -> String {
  let out = StringBuilder()
  for _ in 0..<self.below(6) {
    out.write_string(
      self.pick([
        "a", " ", "\n", "\r\n", "\r", "\t", "\u{0}", "\u{1B}", "\u{7F}", "\u{85}",
        "\u{2028}", "\u{A0}", "\u{3000}", "\u{FEFF}", "\u{FFFC}", "\u{FFFF}", "👍",
        "\"", "\\", "\\u0041", "</script>", "https://", "javascript:", "/",
      ]),
    )
  }
  let text = out.to_string()
  // Sometimes half a surrogate pair at an end.
  if self.below(4) == 0 {
    "👍\{text}👍".unsafe_substring(start=1, end=text.length() + 3)
  } else {
    text
  }
}

///|
fn Dice::odd_number(self : Dice) -> Int32 {
  self.pick([-2147483648, -1, 0, 1, 7, 999999999, 1000000000, 2147483647])
}

///|
/// A block of anything that the types allow.
fn Dice::odd_block(self : Dice) -> Block {
  let id = () => {
    self.pick([
      0UL, 1UL, 2UL, 3UL, 4294967295UL, 4294967296UL, 18446744073709551615UL,
    ])
  }
  let picture = () => Picture::{
    url: self.odd_text(),
    alt: self.odd_text(),
    title: self.odd_text(),
    width: self.pick([None, Some(self.odd_number())]),
    height: self.pick([None, Some(self.odd_number())]),
  }
  let style = () => {
    ..self.style(),
    link: Link::new(self.odd_text(), title=self.odd_text()),
  }
  let text = () => {
    Inlines::concat(
      Array::makei(self.below(5), _ => {
        match self.below(4) {
          0 =>
            Inlines::atom(
              Mention({
                kind: self.odd_text(),
                id: self.odd_text(),
                label: self.odd_text(),
              }),
              style=style(),
            )
          1 => Inlines::atom(Picture(picture()), style=style())
          _ => Inlines::new(self.odd_text(), style=style())
        }
      }),
    )
  }
  let body : Body = match self.below(7) {
    0 => Heading(HeadingLevel::of(self.odd_number()), text())
    1 => Code(self.odd_text(), self.odd_text())
    2 => Divider
    3 => Picture(picture())
    4 =>
      Custom({
        kind: self.odd_text(),
        data: self.odd_text(),
        text: self.odd_text(),
      })
    _ => Paragraph(text())
  }
  let levels = Array::makei(self.below(40), _ => {
    match self.below(5) {
      0 => Level::Quote(id())
      4 => Fold(id())
      1 => Item(id(), Bullet)
      2 => Item(id(), Ordered(self.odd_number()))
      _ => Item(id(), Task(self.below(2) == 0))
    }
  })
  Block::new(body, levels~, id=id())
}

///|
test "what is written as JSON is read back, whatever it is" {
  let dice = Dice(6UL)
  for _ in 0..<3000 {
    let blocks = Array::makei(dice.below(6), _ => dice.odd_block())
    let document = Document::new(blocks)
    let back = read_json(write_json(document)) catch {
      Invalid(why) => fail("\{why}: \{write_json(document)}")
      TooLarge => fail("too large")
    }
    assert_eq(back, document)
    // And what commands make of it.
    let editor = Editor::new(document)
    let peer = Editor::new(document)
    random_select(dice, editor)
    let update = match dice.below(4) {
      0 => editor.run(InsertBlock(dice.odd_block().body), at_ms=0UL)
      1 => editor.insert(dice.odd_text(), at_ms=0UL)
      2 => editor.run(SetKind(Code(dice.odd_text())), at_ms=0UL)
      _ => {
        let blocks = Array::makei(dice.below(3), _ => dice.odd_block())
        editor.run(
          Paste({ ..no_slice, blocks: ReadOnlyArray::from_array(blocks), }),
          at_ms=0UL,
        )
      }
    }
    let made = editor.document()
    assert_eq(read_json(write_json(made)), made)
    if update is Some({ edits, .. }) && !edits.is_empty() {
      ignore(peer.apply_remote(read_edits(write_edits(edits))))
      assert_eq(peer.document(), made)
    }
    // Ids stay apart also behind the last one, which a file can have.
    for _ in 0..<4 {
      ignore(editor.now(random_command(dice, editor)))
    }
    check_blocks(editor.blocks)
    while editor.can_undo() {
      ignore(editor.undo())
      check_blocks(editor.blocks)
    }
    assert_eq(editor.document(), document)
  }
}

///|
test "JSON of our own has no limit" {
  let text = Inlines::new("word ".repeat(30))
  let blocks = Array::makei(25000, _ => Block::new(Paragraph(text)))
  let document = Document::new(blocks)
  let json = write_json(document)
  assert_true(json.length() > 2 * max_units && blocks.length() > max_blocks)
  assert_eq(read_json(json), document)
  let editor = Editor::new(Document::new([]))
  let peer = Editor::new(Document::new([]))
  let slice = { ..no_slice, blocks: document.blocks, }
  guard editor.run(Paste(slice), at_ms=0UL) is Some({ edits, .. }) else {
    fail("no paste")
  }
  assert_true(peer.apply_remote(read_edits(write_edits(edits))) is Some(_))
  assert_eq(peer.document(), editor.document())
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
  let text_of = (text : Inlines, is_html : Bool) => {
    let out = InlinesBuilder()
    for run in text.runs {
      let style = if is_html { run.style } else { style_of(run.style) }
      match run.atom {
        Some(Mention(mention)) => out.add_text(mention.label, style)
        Some(Picture(_) as picture) if is_html => out.add_atom(picture, style)
        Some(Picture(picture)) =>
          out.add_atom(Picture({ ..picture, width: None, height: None, }), {
            ..plain_style,
            link: run.style.link,
          })
        None => out.add_text(text.text[run.start:run.end].to_owned(), style)
      }
    }
    out.done()
  }
  let blocks = document.blocks
    .iter()
    .map(block => {
      let body : Body = match block.body {
        Paragraph(text) | Heading(_, text) as body =>
          body.with_inlines(text_of(text, false))
        Table(table) => {
          let is_html = markdown_lines(block).length() == 1
          let table = each_text(table, text => text_of(text, is_html))
          let columns = table.columns
            .iter()
            .map(column => {
              ..column,
              width: if is_html {
                column.width
              } else {
                None
              },
            })
          Table({ ..table, columns: ReadOnlyArray::from_iter(columns), })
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
fn each_text(table : Table, f : (Inlines) -> Inlines) -> Table {
  let rows = table.rows
    .iter()
    .map(row => {
      ..row,
      texts: ReadOnlyArray::from_iter(row.texts.iter().map(f)),
    })
  { ..table, rows: ReadOnlyArray::from_iter(rows), }
}

///|
/// The same with no bold, italic or struck spaces. Markdown keeps those only within a style.
fn quiet(document : Document) -> Document {
  let text_of = (text : Inlines) => {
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
    out.done()
  }
  let blocks = document.blocks
    .iter()
    .map(block => {
      let body : Body = match block.body {
        Paragraph(text) | Heading(_, text) as body =>
          body.with_inlines(text_of(text))
        Table(table) => Table(each_text(table, text_of))
        body => body
      }
      { ..block, body, }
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
    let levels : Array[Level] = match dice.below(6) {
      0 => [Item(50UL, Bullet)]
      1 => [Quote(50UL)]
      2 => [Fold(50UL)]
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
/// Bold, italic and struck text in letters: "b", "i" and "s" before each part.
fn styled(parts : ArrayView[(String, String)]) -> Inlines {
  Inlines::concat(
    parts
    .iter()
    .map(part => {
      Inlines::new(part.1, style={
        ..plain_style,
        bold: part.0.contains_char('b'),
        italic: part.0.contains_char('i'),
        strike: part.0.contains_char('s'),
      })
    })
    .collect(),
  )
}

///|
test "styles that overlap within a word leave the text as it is" {
  for
    one in (
      [
        ([("b", "ab"), ("bi", "cd"), ("i", "ef")], "**ab*cd***_ef_"),
        ([("i", "ab"), ("bi", "cd"), ("b", "ef")], "*ab**cd***__ef__"),
        ([("b", "ab"), ("i", "cd"), ("b", "ef")], "**ab***cd***ef**"),
      ] : Array[(Array[(String, String)], String)]) {
    let text = styled(one.0)
    assert_eq(markdown_inlines(text, one_line=false), one.1)
    check_markdown(Document::new([Block::new(Paragraph(text))]))
  }
  // Markdown cannot say these, so a word has what all of it has.
  for
    one in (
      [
        ([("b", "ab"), ("bi", "cd"), ("i", "ef"), ("", "gh i")], "abcdefgh i"),
        ([("b", "a b"), ("bis", "c"), ("b", "d")], "**a bcd**"),
        ([("", "x"), ("b", "*"), ("", "y")], "x\\*y"),
      ] : Array[(Array[(String, String)], String)]) {
    assert_eq(markdown_inlines(styled(one.0), one_line=false), one.1)
  }
  let dice = Dice(80UL)
  for _ in 0..<20000 {
    let parts = Array::makei(1 + dice.below(7), _ => {
      let style = StringBuilder()
      for mark in ["b", "i", "s"] {
        if dice.below(2) == 0 {
          style.write_string(mark)
        }
      }
      (
        style.to_string(),
        dice.pick(["a", "bc", "d e", "中", "*", "(f", "_g."]),
      )
    })
    let text = styled(parts)
    let markdown = markdown_inlines(text, one_line=false)
    let read = read_markdown(markdown).document.blocks[0].body
    guard read is Paragraph(again) && again.text == text.text else {
      fail("\{markdown} of \{@debug.to_string(parts)}")
    }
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
              dice.pick([
                "", "a", "a\n\n  b  ", "```", "\n", " a\n~~~~`", "> a", "a\n\n <table>\n   <tr>\n </table>\n",
              ]),
            )
          Table(table) if markdown_lines(block).length() > 1 =>
            Table(
              each_text(table, _ => {
                let text = dice.pick([
                  "", "one", "two  three", "|", " - ", "\\", "a\\|b",
                ])
                let style = { ..plain_style, code: dice.below(3) == 0, }
                Inlines::new(text, style~)
              }),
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
  assert_eq(
    Editor::new(document).draw(),
    "|x\n(a:b|c/d:e|f/g:)\n- y\n  (a:b|c/d:e|f/g:)",
  )
  let again = markdown_of(document)
  assert_true(again.contains(table.replace_all(old="| g | |", new="| g |  |")))
  assert_eq(seen(read_markdown(again).document), seen(document))
  // A bar in what a cell leads to does not end it.
  for
    cell in [
      "[a](b\\|c)", "[a](b \"c\\|d\")", "![a](b\\|c)", "![a\\|b](c \"d\\|e\")",
    ] {
    let document = read_markdown("| h | j |\n|---|---|\n| \{cell} | 2 |\n").document
    let again = markdown_of(document)
    assert_eq(again, "| h | j |\n| --- | --- |\n| \{cell} | 2 |\n")
    assert_eq(seen(read_markdown(again).document), seen(document))
  }
  // Nor does one in code change how the rest of the cell is read.
  let header = "| `a\\|b` **A**B |\n| --- |\n"
  assert_eq(markdown_of(read_markdown(header).document), header)
}

///|
test "details from elsewhere" {
  let drawn = (document : Document) => Editor::new(document).draw()
  let html = "<details open><summary>S <b>t</b></summary>a<ul><li>b</ul><details><summary></summary><p>c</details></details>d"
  assert_eq(
    drawn(read_html(html).document),
    "▾ |S {b:t}\n  a\n  - b\n  ▾ \n    c\nd",
  )
  // The first block is the summary of those that have none.
  assert_eq(
    drawn(
      read_html("<details><h2>a</h2>b</details><details></details>").document,
    ),
    "▾ ## |a\n  b\n▾ ",
  )
  // What is in them is Markdown, with empty lines or without.
  let markdown = "x\n\n- <details open>\n  <summary>S *t*</summary>\n  a *b*\n  </details>\n- c\n"
  let there = "|x\n- ▾ S {i:t}\n    a {i:b}\n- c"
  assert_eq(drawn(read_markdown(markdown).document), there)
  let apart = markdown.replace_all(old="</summary>", new="</summary>\n")
  assert_eq(drawn(read_markdown(apart).document), there)
  let table = "<details>\n\n# h\n\n<table><tr><td>a<br>b</table>\n\n</details>\n"
  assert_eq(drawn(read_markdown(table).document), "▾ # |h\n  (a\nb)")
}

///|
test "details in Markdown are as on a page of GitHub" {
  let within = (body : Body, levels : Array[Level]) => Block::new(body, levels~)
  let words = (text : String) => Body::Paragraph(Inlines::new(text))
  let document = Document::new([
    within(words("s"), [Fold(7UL)]),
    within(words("a"), [Fold(7UL), Item(8UL, Bullet)]),
    within(words("b"), [Fold(7UL), Item(9UL, Bullet)]),
    within(Heading(H2, Inlines::new("c")), [
      Fold(7UL),
      Item(9UL, Bullet),
      Fold(10UL),
    ]),
    within(Code("", "a\n\n</details>\nb"), [
      Fold(7UL),
      Item(9UL, Bullet),
      Fold(10UL),
    ]),
    within(words("t"), []),
  ])
  let markdown = markdown_of(document)
  assert_eq(
    markdown,
    (
      #|<details>
      #|<summary>s</summary>
      #|
      #|- a
      #|- b
      #|
      #|  <details>
      #|
      #|  ## c
      #|
      #|  ```
      #|  a
      #|
      #|  </details>
      #|  b
      #|  ```
      #|
      #|  </details>
      #|
      #|</details>
      #|
      #|t
      #|
    ),
  )
  assert_eq(seen(read_markdown(markdown).document), seen(document))
  assert_eq(
    write_text(document.to_slice()),
    "s\n- a\n- b\n  c\n  a\n\n</details>\nb\nt",
  )
  // Whatever the summary is, it is still the first block and the next one is not.
  let code = Inlines::new("</summary>", style={ ..plain_style, code: true, })
  let bodies : Array[Body] = [
    words(""),
    words("a\nb"),
    words("</summary>"),
    words("<summary>a</summary>"),
    words("</details>"),
    words("</details>Tail"),
    words("a\n</details> b\nc</details>"),
    words("<details>"),
    words("<details>a</details>"),
    Paragraph(code),
    Divider,
    Code("", ""),
    Picture(Picture::new("https://a.b/c.png")),
    Paragraph(Inlines::atom(Picture(Picture::new("https://a.b/c.png")))),
  ]
  for first in bodies {
    for
      levels in (
        [[Fold(7UL)], [Item(8UL, Task(true)), Fold(7UL)]] : Array[Array[Level]]) {
      for
        rest in (
          [[], [words("x")], [Divider, words("</details>")]] :
          Array[Array[Body]]) {
        let blocks = [first, ..rest].map(body => within(body, levels))
        check_markdown(Document::new([..blocks, within(words("y"), [])]))
      }
    }
  }
}
