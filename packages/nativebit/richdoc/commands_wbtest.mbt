///|
/// Plays each first text and compares what comes of it.
fn check_plays(cases : Array[(String, String)]) -> Unit raise {
  for case in cases {
    let (keys, drawn) = case
    assert_eq((keys, played(keys).draw()), (keys, drawn))
  }
}

///|
test "Enter" {
  check_plays([
    ("ab⏎c", "ab\nc|"),
    ("ab←⏎", "a\n|b"),
    // The text keeps its block at the start.
    ("ab←←⏎", "\n|ab"),
    ("# ab⏎c", "# ab\nc|"),
    ("# ab←⏎", "# a\n# |b"),
    ("- a⏎b", "- a\n- b|"),
    ("- ab←←⏎", "- \n- |ab"),
    ("[x] a⏎b", "[x] a\n[ ] b|"),
    ("1. a⏎b⏎c", "1. a\n2. b\n3. c|"),
    // An empty item leaves the list, one level at a time.
    ("- a⏎⏎b", "- a\nb|"),
    ("- a⏎⇥b⏎⏎", "- a\n  - b\n- |"),
    ("- a⏎⇥b⏎⏎⏎", "- a\n  - b\n|"),
    ("> a⏎b⏎⏎c", "> a\n> b\nc|"),
    ("a↵b", "a↵b|"),
    ("```mbt⏎a⏎b", "`mbt` a↵b|"),
    ("``` a⏎⏎⏎b", "`` a\nb|"),
  ])
  // What is in the item stays in it, after the new one.
  let editor = played("- a⏎⇥b↑⏎")
  assert_eq(editor.draw(), "- \n- |a\n  - b")
  editor.play("→⏎")
  assert_eq(editor.draw(), "- \n- a\n- |\n  - b")
}

///|
test "Backspace and Delete" {
  check_plays([
    ("ab⌫", "a|"),
    ("e\u{301}⌫", "|"),
    ("👍←←⌦", "|"),
    ("⌫", "|"),
    ("ab⏎cd←←⌫", "ab|cd"),
    ("⏎a←⌫", "|a"),
    ("⏎# a←⌫", "# |a"),
    ("- a←⌫", "|a"),
    ("- a⏎b←⌫", "- a\n|b"),
    ("- a⏎b←⌫⌫", "- a|b"),
    ("- a⏎⇥b←⌫", "- a\n- |b"),
    ("> a←⌫", "|a"),
    ("# ⌫", "# |"),
    ("# a⌫⌫", "|"),
    ("a⏎# b←⌫", "a|b"),
    ("``` a←⌫", "|a"),
    ("ab⏎cd↑→→⌦", "ab|cd"),
    ("ab⏎---c←⌫", "ab\n‹---›\nc"),
    ("ab⏎---c←⌫⌫", "ab|\nc"),
    ("ab⏎---c⌫⌫", "ab\n‹---›"),
    ("ab⏎---c⌫⌫x", "ab\nx|"),
    ("ab⏎---c⌫⌫⏎x", "ab\n---\nx|"),
  ])
}

///|
test "an item takes the place of the one it was in when that loses its head" {
  let editor = played("x⏎- a⏎⇥b⏎c")
  assert_eq(editor.draw(), "x\n- a\n  - b\n  - c|")
  editor.pick((0, 1), (1, 1))
  assert_true(editor.now(Backspace))
  assert_eq(editor.draw(), "x|\n- b\n- c")
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "x‹\n- a›\n  - b\n  - c")
}

///|
test "Markdown that is typed" {
  check_plays([
    ("### a", "### a|"),
    ("####### a", "####### a|"),
    ("* a", "- a|"),
    ("3) a⏎b", "3. a\n4. b|"),
    ("1. a⏎⏎2. b", "1. a\n2. b|"),
    ("- [ ] a", "[ ] a|"),
    ("- 1. a", "- 1. a|"),
    ("> - a", "> - a|"),
    ("--- ", "---\n |"),
    ("a**b**c", "a**b**c|"),
    ("a **b**c", "a {b:b}c|"),
    ("中**文**字", "中{b:文}字|"),
    ("__b__ _i_ *i* ~~s~~ `c` ==h==", "{b:b} {i:i} {i:i} {s:s} {c:c} {h:h}|"),
    ("snake_case_ ", "snake_case_ |"),
    ("2 * 3 * 4", "2 * 3 * 4|"),
    ("**a", "**a|"),
    ("****", "****|"),
    ("[a](https://b.c)d", "{l=https://b.c:a}d|"),
    ("[a](javascript:b)", "[a](javascript:b)|"),
    ("![a](https://b.c)d", "[a]d|"),
    ("``` **b**", "`` **b**|"),
  ])
  // Backspace gives back what was typed, and undo does too.
  let editor = played("**b**")
  editor.play("⌫")
  assert_eq(editor.draw(), "**b**|")
  editor.play("⌫")
  assert_eq(editor.draw(), "**b*|")
  let editor = played("# ")
  ignore(editor.undo())
  assert_eq(editor.draw(), "# |")
  editor.play("a")
  assert_eq(editor.draw(), "# a|")
  assert_true(editor.block(0) is Some({ body: Paragraph(_), .. }))
  let editor = played("```a⏎⌫")
  assert_eq(editor.draw(), "```a|")
}

///|
test "styles" {
  let editor = played("abcd")
  editor.pick((0, 1), (0, 3))
  assert_true(editor.now(Toggle(Bold)))
  assert_eq(editor.draw(), "a{b:‹bc}›d")
  assert_true(editor.style().bold)
  editor.pick((0, 0), (0, 3))
  assert_true(!editor.style().bold)
  // All of it, when a part has it already.
  assert_true(editor.now(Toggle(Bold)))
  assert_eq(editor.draw(), "{b:‹abc}›d")
  assert_true(editor.now(Toggle(Bold)))
  assert_eq(editor.draw(), "‹abc›d")
  assert_true(editor.now(SetColor(Some(Tone(Red)))))
  assert_true(!editor.now(SetColor(Some(Tone(Red)))))
  assert_eq(editor.style().color, Some(Tone(Red)))
  // Nothing in code can have one.
  let editor = played("``` ab")
  assert_true(!editor.can(Toggle(Bold)))
  editor.pick((0, 0), (0, 2))
  assert_true(!editor.now(Toggle(Bold)))
}

///|
test "a style asked for at the caret is for the next text" {
  let editor = played("a")
  assert_true(editor.now(Toggle(Bold)))
  assert_true(editor.style().bold)
  editor.play("bc")
  assert_eq(editor.draw(), "a{b:bc}|")
  assert_true(editor.now(Toggle(Bold)))
  editor.play("d")
  assert_eq(editor.draw(), "a{b:bc}d|")
  // It goes on in the next block, and is off when the caret goes elsewhere.
  assert_true(editor.now(Toggle(Italic)))
  editor.play("⏎e")
  assert_eq(editor.draw(), "a{b:bc}d\n{i:e}|")
  assert_true(editor.now(Toggle(Italic)))
  editor.play("←→f")
  assert_eq(editor.draw(), "a{b:bc}d\n{i:ef}|")
}

///|
test "links" {
  let link = Link::new("https://b.c", title="")
  let editor = played("abcd")
  assert_true(!editor.now(SetLink(link)))
  editor.pick((0, 1), (0, 3))
  assert_true(editor.now(SetLink(link)))
  // Text at its end is not in it, text inside is.
  editor.pick((0, 3), (0, 3))
  assert_eq(editor.style().link, link)
  editor.play("x")
  assert_eq(editor.draw(), "a{l=https://b.c:bc}x|d")
  editor.pick((0, 2), (0, 2))
  editor.play("y")
  assert_eq(editor.draw(), "a{l=https://b.c:by|c}xd")
  editor.pick((0, 1), (0, 1))
  editor.play("z")
  assert_eq(editor.draw(), "az{l=https://b.c:|byc}xd")
  // At a caret it is for all of the link.
  editor.pick((0, 3), (0, 3))
  assert_true(editor.now(SetLink(Link::new("/e", title=""))))
  assert_eq(editor.draw(), "az{l=/e:b|yc}xd")
  assert_true(editor.now(SetLink(None)))
  assert_eq(editor.draw(), "azb|ycxd")
}

///|
test "lists" {
  let editor = played("a⏎b⏎c")
  editor.pick((0, 0), (2, 1))
  assert_true(editor.now(ToggleList(Ordered)))
  assert_eq(editor.draw(), "1. ‹a\n2. b\n3. c›")
  assert_true(editor.now(ToggleList(Task)))
  assert_eq(editor.draw(), "[ ] ‹a\n[ ] b\n[ ] c›")
  assert_true(editor.now(ToggleList(Task)))
  assert_eq(editor.draw(), "‹a\nb\nc›")
  assert_true(editor.now(ToggleList(Bullet)))
  editor.pick((1, 0), (2, 0))
  assert_true(editor.now(Indent))
  assert_eq(editor.draw(), "- a\n  - ‹b\n  - ›c")
  // The second goes out with what follows it in it.
  let editor = played("- a⏎⇥b⏎c↑⇤")
  assert_eq(editor.draw(), "- a\n- |b\n  - c")
  // Several go out beside each other, and what follows the last goes into it.
  let editor = played("- a⏎⇥b⏎c⏎d")
  editor.pick((1, 0), (2, 1))
  assert_true(editor.now(Outdent))
  assert_eq(editor.draw(), "- a\n- ‹b\n- c›\n  - d")
  let editor = played("- a⏎⇥b⏎⏎⇤c")
  assert_eq(editor.draw(), "- a\n  - b\nc|")
  // A paragraph goes into the item before it, and Enter there is an item.
  let editor = played("- a⏎⏎b⇥")
  assert_eq(editor.draw(), "- a\n  b|")
  editor.play("⏎")
  assert_eq(editor.draw(), "- a\n  b\n- |")
  assert_true(!played("- a").can(Indent))
  assert_true(!played("a").can(Outdent))
}

///|
test "quotes" {
  let editor = played("a⏎b⏎c")
  editor.pick((0, 0), (1, 1))
  assert_true(editor.now(ToggleQuote))
  assert_eq(editor.draw(), "> ‹a\n> b›\nc")
  editor.pick((2, 0), (2, 0))
  assert_true(editor.now(ToggleQuote))
  // It is the same quote.
  assert_eq(shared(editor.blocks.list[1], editor.blocks.list[2]), 1)
  editor.pick((1, 0), (1, 0))
  assert_true(editor.now(ToggleQuote))
  assert_eq(editor.draw(), "> a\n|b\n> c")
  // Around the whole of a list when a part of two items is selected.
  let editor = played("- a⏎⇥b⏎⇤c")
  editor.pick((1, 0), (2, 0))
  assert_true(editor.now(ToggleQuote))
  assert_eq(editor.draw(), "> - a\n>   - ‹b\n> - ›c")
  assert_true(editor.now(ToggleQuote))
  assert_eq(editor.draw(), "- a\n  - ‹b\n- ›c")
}

///|
test "details keep their summary and their blocks together" {
  let editor = played("a⏎b⏎c")
  editor.pick((0, 0), (1, 1))
  assert_true(editor.now(ToggleDetails))
  assert_eq(editor.draw(), "▾ ‹a\n  b›\nc")
  // Those beside them are others.
  editor.pick((2, 0), (2, 0))
  assert_true(editor.now(ToggleDetails))
  assert_eq(editor.draw(), "▾ a\n  b\n▾ |c")
  // From a block in them all of them come apart, and only the innermost.
  editor.pick((0, 0), (2, 0))
  assert_true(editor.now(ToggleDetails))
  assert_eq(editor.draw(), "▾ ▾ ‹a\n    b\n  ▾ ›c")
  editor.pick((1, 0), (1, 0))
  assert_true(editor.now(ToggleDetails))
  assert_eq(editor.draw(), "▾ a\n  |b\n  ▾ c")
  // Enter in the summary goes on in them, with text in it or not.
  let editor = played("a⏎b⏎c")
  editor.pick((0, 0), (2, 1))
  assert_true(editor.now(ToggleDetails))
  editor.pick((0, 1), (0, 1))
  editor.play("⏎")
  assert_eq(editor.draw(), "▾ a\n  |\n  b\n  c")
  // An empty line leaves them only at the end.
  editor.play("⏎")
  assert_eq(editor.draw(), "▾ a\n  \n  |\n  b\n  c")
  editor.pick((4, 1), (4, 1))
  editor.play("⏎⏎")
  assert_eq(editor.draw(), "▾ a\n  \n  \n  b\n  c\n|")
  // At the start of the summary Backspace takes them apart.
  editor.pick((0, 0), (0, 0))
  assert_true(editor.now(Backspace))
  assert_eq(editor.draw(), "|a\n\n\nb\nc\n")
  let editor = played("a")
  editor.pick((0, 0), (0, 1))
  assert_true(editor.now(ToggleDetails))
  assert_true(editor.now(Backspace))
  editor.play("⏎x")
  assert_eq(editor.draw(), "▾ \n  x|")
  editor.pick((0, 0), (0, 0))
  assert_true(editor.now(Backspace))
  assert_eq(editor.draw(), "|\nx")
}

///|
test "details move by their summary, and nothing comes before it" {
  let editor = played("a⏎b⏎c⏎d")
  editor.pick((1, 0), (2, 1))
  assert_true(editor.now(ToggleDetails))
  editor.pick((2, 0), (2, 0))
  assert_true(!editor.can(MoveUp))
  editor.pick((1, 0), (1, 0))
  assert_true(editor.now(MoveUp))
  assert_eq(editor.draw(), "▾ |b\n  c\na\nd")
  // A part without the summary is only its blocks.
  editor.play("⏎e")
  editor.pick((1, 0), (3, 1))
  let blocks = editor.copy().blocks
  assert_true(blocks.iter().all(block => block.levels.is_empty()))
  editor.pick((0, 0), (3, 1))
  let blocks = editor.copy().blocks
  assert_true(blocks[0].levels is [Fold(_)] && blocks[2].levels.length() == 1)
}

///|
test "a tick writes one marker into all blocks of the item" {
  // As two peers leave it: one ticked it, the other parted its paragraph.
  let editor = Editor::new(
    Document::new([
      paragraph(1UL, "a", levels=[Item(20UL, Task(true))]),
      paragraph(2UL, "b", levels=[Item(20UL, Task(false))]),
      paragraph(3UL, "c", levels=[Item(20UL, Task(true)), Item(21UL, Bullet)]),
    ]),
  )
  assert_eq(editor.draw(), "[x] |a\n  b\n  - c")
  clock.val += 1000UL
  let update = editor.run(SetChecked(2UL, 20UL, false), at_ms=clock.val)
  assert_true(update is Some({ changed: [1UL, 3UL], .. }))
  assert_eq(editor.draw(), "[ ] |a\n  b\n  - c")
  for block in editor.blocks.list {
    assert_eq(block.levels[0], Item(20UL, Task(false)))
  }
  assert_true(!editor.can(SetChecked(2UL, 20UL, false)))
  assert_true(!editor.can(SetChecked(9UL, 20UL, true)))
  // An item that is no task, and one that the block is not in.
  assert_true(!editor.can(SetChecked(3UL, 21UL, true)))
  assert_true(!editor.can(SetChecked(2UL, 21UL, true)))
}

///|
test "kinds" {
  let editor = played("a⏎b⏎c")
  editor.pick((0, 0), (1, 0))
  assert_true(editor.now(SetKind(Heading(H2))))
  assert_eq(editor.draw(), "## ‹a\n## ›b\nc")
  // Lines become one piece of code, which can be parted no more.
  assert_true(editor.now(SetKind(Code("js"))))
  assert_eq(editor.draw(), "`js` ‹a↵b›\nc")
  assert_true(editor.now(SetKind(Paragraph)))
  assert_eq(editor.draw(), "‹a↵b›\nc")
  // An atom in it shows its label then, and a place behind it stays with its text.
  let editor = played("a")
  assert_true(
    editor.now(InsertAtom(Mention({ kind: "user", id: "1", label: "@ann", }))),
  )
  editor.play("b")
  assert_eq(editor.draw(), "a[@ann]b|")
  assert_true(editor.now(SetKind(Code(""))))
  assert_eq(editor.draw(), "`` a@annb|")
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "a[@ann]b|")
}

///|
test "moves" {
  let editor = played("a⏎b⏎c")
  assert_true(editor.now(MoveUp))
  assert_eq(editor.draw(), "a\nc|\nb")
  assert_true(editor.now(MoveUp))
  assert_true(!editor.now(MoveUp))
  assert_true(editor.now(MoveDown))
  assert_eq(editor.draw(), "a\nc|\nb")
  // An item goes with what is in it, over all of its neighbor.
  let editor = played("- a⏎⇥b⏎⇤c⏎⇥d↑")
  assert_eq(editor.draw(), "- a\n  - b\n- |c\n  - d")
  assert_true(editor.now(MoveUp))
  assert_eq(editor.draw(), "- |c\n  - d\n- a\n  - b")
  // In an item it stays there.
  editor.pick((1, 0), (1, 0))
  assert_true(!editor.now(MoveUp))
  assert_true(!editor.now(MoveDown))
}

///|
test "the first block of an item takes it along, also from a quote in it" {
  let cases : Array[(String, Command, String)] = [
    ("- > a\n  >\n  > b\n- c", MoveTo(0UL, End), "- c\n- > |a\n  > b"),
    ("- > a\n  >\n  > b\n- c", MoveDown, "- c\n- > |a\n  > b"),
    ("> - a\n>\n>   b\n\nc", MoveTo(0UL, End), "c\n- |a\n  b"),
    ("- > - a\n  >\n  >   b\n- c", MoveTo(0UL, End), "- c\n- > - |a\n  >   b"),
  ]
  for case in cases {
    let (text, command, after) = case
    let document = read_markdown(text).document
    let editor = Editor::new(document)
    let command = if command is MoveTo(_, gap) {
      Command::MoveTo(document.blocks[0].id, gap)
    } else {
      command
    }
    assert_true(editor.now(command))
    assert_eq((text, editor.draw()), (text, after))
    ignore(editor.undo())
    assert_eq(editor.document(), document)
  }
}

///|
test "a block goes between two others" {
  // Lists and quotes that go over the gap take it in, and its own item comes along.
  let cases : Array[(String, Int32, Int32, String)] = [
    ("a⏎b⏎c", 0, 3, "b\nc|\na"),
    ("a⏎b⏎c", 2, 0, "c|\na\nb"),
    ("- a⏎⇥b⏎⇤c", 0, 3, "- c|\n- a\n  - b"),
    ("- a⏎⇥b⏎⇥c", 2, 0, "- c|\n- a\n  - b"),
    ("- a⏎⇥b⏎c", 1, 3, "- a\n  - c|\n- b"),
    ("- a⏎b⏎⏎c", 2, 1, "- a\nc|\n- b"),
    ("- a⏎⇥b⏎⇤⏎c", 2, 1, "- a\n  c|\n  - b"),
    ("> a⏎b⏎⏎c", 2, 1, "> a\n> c|\n> b"),
    ("> a⏎b⏎⏎c", 0, 3, "> b\nc|\na"),
  ]
  for case in cases {
    let (keys, from, to, after) = case
    let editor = played(keys)
    let before = editor.draw()
    let id = editor.block(from).unwrap().id
    let gap = editor.blocks.boundary(to)
    assert_true(editor.now(MoveTo(id, gap)))
    assert_eq((keys, editor.draw()), (keys, after))
    ignore(editor.undo())
    assert_eq(editor.draw(), before)
  }
  // Not where it is, not into itself, and not into a text.
  let editor = played("- a⏎⇥b⏎⇤c")
  let id = (i : Int32) => editor.block(i).unwrap().id
  assert_true(!editor.now(MoveTo(id(0), Before(id(0)))))
  assert_true(!editor.now(MoveTo(id(0), Before(id(1)))))
  assert_true(!editor.now(MoveTo(id(0), Before(id(2)))))
  assert_true(!editor.now(MoveTo(id(0), At({ text: id(2), offset: 0, }))))
  assert_true(!editor.now(MoveTo(99UL, End)))
}

///|
test "other contents for a block" {
  let editor = played("- a⏎b")
  let id = (i : Int32) => editor.block(i).unwrap().id
  let picture = Picture::new("p")
  assert_true(editor.now(SetBody(id(0), Picture(picture))))
  assert_eq(editor.draw(), "- (p)\n- b|")
  let small = { ..picture, width: Some(20), }
  assert_true(editor.now(SetBody(id(0), Picture(small))))
  assert_true(editor.block(0).unwrap().body == Picture(small))
  assert_true(!editor.now(SetBody(id(0), Picture(small))))
  assert_true(!editor.now(SetBody(99UL, Divider)))
  ignore(editor.undo())
  assert_true(editor.block(0).unwrap().body == Picture(picture))
  // The caret keeps its text.
  editor.pick((1, 1), (1, 1))
  assert_true(editor.now(SetBody(id(1), Code("c", "xb"))))
  assert_eq(editor.draw(), "- (p)\n- `c` xb|")
}

///|
test "blocks and pictures" {
  let editor = played("abcd←←")
  assert_true(editor.now(InsertBlock(Divider)))
  assert_eq(editor.draw(), "ab\n---\n|cd")
  let editor = played("ab")
  assert_true(editor.now(InsertBlock(Picture(Picture::new("p")))))
  assert_eq(editor.draw(), "ab\n(p)\n|")
  assert_true(editor.now(InsertBlock(Divider)))
  assert_eq(editor.draw(), "ab\n(p)\n---\n|")
  // Text for two atoms leaves the third alone.
  let editor = Editor::new(
    Document::new([
      Block::new(Divider),
      Block::new(Divider),
      Block::new(Picture(Picture::new("p"))),
    ]),
  )
  assert_eq(editor.draw(), "‹---›\n---\n(p)")
  editor.pick((0, 0), (1, 1))
  editor.play("x")
  assert_eq(editor.draw(), "x|\n(p)")
}

///|
test "what is copied and pasted" {
  let paste = (from : Editor, to : Editor) => to.now(Paste(from.copy()))
  let source = played("- ab⏎⇥cd⏎⇤ef")
  // A piece of one block is text.
  source.pick((0, 1), (0, 2))
  let editor = played("# xy←")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "# xb|y")
  // From the middle of a block the first piece goes on where it is pasted.
  source.pick((0, 1), (1, 1))
  let editor = played("xy←")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "xb\n- c|y")
  // Whole items go beside the item, in place of an empty one, and take its inner items.
  source.pick((0, 0), (2, 2))
  let editor = played("1. x⏎⇥y↑→")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "1. x\n- ab\n  - cd\n- ef|\n  1. y")
  let editor = played("1. ")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "- ab\n  - cd\n- ef|")
  // Before the text at the start of a block.
  let editor = played("xy←←")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "- ab\n  - cd\n- ef|\nxy")
  // Only text goes into code.
  let editor = played("``` ")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "`` ab↵cd↵ef|")
  // A divider in the middle of a text parts it.
  let source = played("---")
  source.pick((0, 0), (0, 1))
  let editor = played("xy←")
  assert_true(paste(source, editor))
  assert_eq(editor.draw(), "x\n---\n|y")
}

///|
test "text behind whole blocks that are pasted into it stays where it was" {
  let copied = (keys : String, last : Int32, wrap : Command?) => {
    let editor = played(keys)
    editor.pick((0, 0), (last, 9))
    if wrap is Some(command) {
      assert_true(editor.now(command))
    }
    ignore(editor.now(SelectAll))
    editor.copy()
  }
  let details = copied("Title⏎Body", 1, Some(ToggleDetails))
  let quote = copied("Title⏎Body", 1, Some(ToggleQuote))
  let items = copied("- one⏎two", 1, None)
  let in_details = () => {
    let editor = played("outer⏎abcd")
    editor.pick((0, 0), (1, 4))
    assert_true(editor.now(ToggleDetails))
    editor
  }
  let cases : Array[(Slice, () -> Editor raise, Int32, String)] = [
    (details, () => played("abcd"), 0, "ab⏎▾ Title⏎  Body|⏎cd"),
    (
      details,
      () => played("- abcd"),
      0,
      "- ab⏎  ▾ Title⏎    Body|⏎  cd",
    ),
    (
      details,
      () => played("> abcd"),
      0,
      "> ab⏎> ▾ Title⏎>   Body|⏎> cd",
    ),
    (
      details, in_details, 1, "▾ outer⏎  ab⏎  ▾ Title⏎    Body|⏎  cd",
    ),
    (quote, () => played("abcd"), 0, "ab⏎> Title⏎> Body|⏎cd"),
    (items, () => played("abcd"), 0, "ab⏎- one⏎- two|⏎cd"),
    // Beside its own item it is in the last one.
    (items, () => played("- abcd"), 0, "- ab⏎- one⏎- two|⏎  cd"),
  ]
  for case in cases {
    let (slice, to, i, drawn) = case
    assert_true(slice.closed)
    for slice in [slice, read_html(write_html(slice)).to_slice()] {
      let editor = to()
      let was = editor.document()
      editor.pick((i, 2), (i, 2))
      assert_true(editor.now(Paste(slice)))
      assert_eq(editor.draw().replace_all(old="\n", new="⏎"), drawn)
      ignore(editor.undo())
      assert_eq(editor.document(), was)
    }
  }
}

///|
test "text behind details that are pasted into it is never in them" {
  let details = "<details><summary>T</summary><p>B</p></details>"
  let cases = [
    ("abcd", details, "ab⏎▾ T⏎  B|⏎cd"),
    ("- abcd", details, "- ab⏎  ▾ T⏎    B|⏎  cd"),
    ("> abcd", details, "> ab⏎> ▾ T⏎>   B|⏎> cd"),
    ("abcd", "<p>x</p>\{details}", "abx⏎▾ T⏎  B|⏎cd"),
    // The details are not in the item that came before them.
    (
      "- abcd",
      "<ul><li>x</li></ul>\{details}",
      "- ab⏎- x⏎▾ T⏎  B|⏎cd",
    ),
    (
      "abcd",
      "<ul><li>x\{details}</li></ul>",
      "ab⏎- x⏎  ▾ T⏎    B|⏎cd",
    ),
    // A summary shows, and so does what goes on in it. Lists and quotes hide nothing.
    (
      "abcd", "<p>x</p><details><summary>T</summary></details>", "abx⏎▾ T|cd",
    ),
    ("abcd", "<ul><li>x</li><li>y</li></ul>", "ab⏎- x⏎- y|cd"),
    ("abcd", "<blockquote><p>x</p><p>y</p></blockquote>", "ab⏎> x⏎> y|cd"),
  ]
  for case in cases {
    let (keys, html, drawn) = case
    let editor = played(keys)
    editor.pick((0, 2), (0, 2))
    assert_true(editor.now(Paste(read_html(html).to_slice())))
    assert_eq(
      (html, editor.draw().replace_all(old="\n", new="⏎")),
      (html, drawn),
    )
  }
}

///|
test "a container is lost when neither the document nor the history has it" {
  let editor = played("a⏎b")
  editor.pick((0, 0), (1, 1))
  assert_true(editor.now(ToggleDetails))
  let id = editor.block(0).unwrap().levels[0].id()
  let lost = () => editor.lost([id, 999UL].iter())
  assert_eq(lost(), [999UL])
  ignore(editor.undo())
  assert_eq(lost(), [999UL])
  // Nothing makes it again after another step.
  editor.play("x")
  assert_eq(lost(), [id, 999UL])
}

///|
/// Each character of a document with its link, and each atom.
fn contents(document : Document) -> Array[(Body?, Atom?, String, Link?)] {
  let out = []
  for block in document.blocks {
    guard block.body.inlines() is Some(text) else {
      out.push((Some(block.body), None, "", None))
      continue
    }
    for run in text.runs {
      for i in run.start..<run.end {
        let unit = text.text[i:i + 1].to_owned()
        out.push((None, run.atom, unit, run.style.link))
      }
    }
  }
  out
}

///|
test "a paste at a caret loses nothing of the document" {
  let dice = Dice(101UL)
  let check = (slice : Slice, to : Editor) => {
    // A table that is pasted into a cell takes the place of what is there.
    guard to.selection() is Range(at, _) && to.blocks.find(at.text) is Some(i) else {
      return
    }
    let was = contents(to.document())
    let blocks = to.blocks.list[:i].iter().collect()
    blocks.push(to.blocks.list[i].part(0, at.offset))
    let before = contents({ blocks: ReadOnlyArray::from_array(blocks), })
    let drawn = to.draw()
    let had = to.blocks.list[i]
    let rest = to.blocks.list[i:].to_owned()
    assert_true(to.now(Paste(slice)))
    let now = contents(to.document())
    let after = was.length() - before.length()
    // Nor does a fold that came hide the rest of the text or a block behind it.
    let k = to.count() - rest.length()
    for n, block in rest {
      if (n > 0 || at.offset < had.extent()) &&
        to.blocks.list[k + n].levels
        .iter()
        .mapi((d, level) => {
          level is Fold(_) &&
          !block.levels.iter().contains(level) &&
          (n > 0 || to.blocks.head_of(k, d) < k)
        })
        .any(hides => hides) {
        fail("\n\{write_html(slice)}\ninto\n\{drawn}\nhides\n\{to.draw()}")
      }
    }
    if now.length() < was.length() ||
      now[:before.length()].to_owned() != before ||
      now[now.length() - after:].to_owned() != was[before.length():].to_owned() {
      fail("\n\{write_html(slice)}\ninto\n\{drawn}\nis\n\{to.draw()}")
    }
  }
  let to = () => {
    let html = "<p><img src='https://a.b/a.png'>Bud<a href='https://a.b'>get</a></p>"
    let editor = Editor::new(read_html(html).document)
    editor.pick((0, 0), (0, 0))
    editor
  }
  let html = "<ul><li>x</li></ul><details><summary>S</summary><p>B</p></details>"
  for at in [(0, 3), (1, 0), (1, 1)] {
    let item = "<ul><li><p>one</p><p>two</p><p>thr</p></li></ul>"
    let editor = Editor::new(read_html(item).document)
    editor.pick(at, at)
    check(read_html(html).to_slice(), editor)
  }
  let ends = [("a⏎``` ", (1, 0)), ("a⏎``` xy", (1, 1)), ("a⏎", (1, 0))]
  for end in ends {
    let from = played(end.0)
    from.pick((0, 0), end.1)
    check(from.copy(), to())
    check(read_html(write_html(from.copy())).to_slice(), to())
  }
  for _ in 0..<3000 {
    let from = Editor::new(dice.document(1 + dice.below(4)))
    random_select(dice, from)
    let slice = from.copy()
    guard !slice.is_empty() else { continue }
    let slice = if dice.below(2) == 0 {
      slice
    } else {
      read_html(write_html(slice), allow=_ => true).to_slice()
    }
    let to = Editor::new(dice.document(1 + dice.below(3)))
    let at = dice.pos(to.blocks)
    to.select(at, at)
    check(slice, to)
  }
}

///|
test "all of a document is closed, as it is without a copy" {
  for keys in ["a⏎b", "a⏎", "a⏎``` ", "a⏎# ", "- a⏎", "a⏎---"] {
    let editor = played(keys)
    ignore(editor.now(SelectAll))
    assert_eq((keys, editor.copy().closed), (keys, true))
  }
}

///|
test "a pasted item is not the item it was copied from" {
  let editor = played("- a⏎b")
  editor.pick((0, 0), (1, 1))
  let slice = editor.copy()
  editor.pick((1, 1), (1, 1))
  assert_true(editor.now(Paste(slice)))
  assert_eq(editor.draw(), "- a\n- b\n- a\n- b|")
  let ids = editor.blocks.list.map(b => b.levels[0].id())
  for i in 0..<4 {
    for j in 0..<i {
      assert_true(ids[i] != ids[j])
    }
  }
  // Nor when the two come together.
  editor.pick((1, 0), (1, 1))
  assert_true(editor.now(Backspace))
  assert_true(editor.now(SetChecked(0UL, ids[0], true)) is false)
  assert_eq(editor.draw(), "- a\n- |\n- a\n- b")
}

///|
test "without input rules Markdown stays text" {
  for keys in ["# a", "- a", "**a** ", "---", "```⏎a"] {
    let editor = Editor::new(Document::new([]), input_rules=false)
    editor.play(keys)
    assert_eq(editor.draw(), "\{keys.replace(old="⏎", new="\n")}|")
  }
}

///|
test "a menu takes out what was typed for it in the same step" {
  let run = (editor : Editor, command : Command) => {
    let text = editor.block(1).unwrap().id
    let range : (Pos, Pos) = ({ text, offset: 2, }, { text, offset: 5, })
    editor.run(command, range~, at_ms=0UL) is Some(_)
  }
  let cases : Array[(Command, String)] = [
    (SetKind(Heading(H1)), "a\n# b |"),
    (ToggleList(Bullet), "a\n- b |"),
    (InsertBlock(Divider), "a\nb \n---\n|"),
    // It has nothing to do, but what was typed goes.
    (SetKind(Paragraph), "a\nb |"),
  ]
  for case in cases {
    let editor = played("a⏎b /he")
    assert_true(run(editor, case.0))
    assert_eq(editor.draw(), case.1)
    ignore(editor.undo())
    assert_eq(editor.draw(), "a\nb /he|")
    ignore(editor.redo())
    assert_eq(editor.draw(), case.1)
  }
  // All of it or nothing.
  let editor = played("a⏎b /he")
  assert_true(!run(editor, MoveDown))
  assert_eq(editor.draw(), "a\nb /he|")
}

///|
test "what a view draws" {
  let editor = played("a")
  ignore(
    editor.now(InsertAtom(Mention({ kind: "user", id: "1", label: "@ann", }))),
  )
  editor.play("b")
  guard editor.shown(editor.blocks.list[0].id) is Some(shown) else {
    fail("no text")
  }
  assert_eq(shown.text, "a@annb")
  assert_eq([0, 1, 2, 3].map(at => shown.from_source(at)), [0, 1, 5, 6])
  assert_eq([0, 1, 2, 3, 4, 5, 6].map(at => shown.to_source(at)), [
    0, 1, 1, 1, 2, 2, 3,
  ])
  editor.pick((0, 1), (0, 2))
  assert_eq(editor.selected_in(editor.blocks.list[0].id), Some((1, 2)))
  assert_eq(editor.selected_in(99UL), None)
}
