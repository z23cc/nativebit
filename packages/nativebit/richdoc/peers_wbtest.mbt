///|
/// The document as `draw` has it, without the selection.
fn Editor::lines(self : Editor) -> String {
  self
  .draw()
  .replace_all(old="|", new="")
  .replace_all(old="‹", new="")
  .replace_all(old="›", new="")
}

///|
/// Two editors that send all they do to each other. They have done nothing so far.
priv struct Pair {
  a : Editor
  b : Editor
}

///|
fn Pair::Pair(keys : String) -> Pair {
  let document = played(keys).document()
  let a = Editor::new(document, site=1U)
  a.pick((a.count() - 1, 9), (a.count() - 1, 9))
  { a, b: Editor::new(document, site=2U), }
}

///|
/// Does something in one and gives what comes of it to the other.
fn Pair::go(self : Pair, by_a : Bool, f : (Editor) -> Update?) -> Update? raise {
  let (from, to) = if by_a { (self.a, self.b) } else { (self.b, self.a) }
  guard f(from) is Some(update) else { return None }
  let got = if update.edits.is_empty() {
    None
  } else {
    guard to.apply_remote(read_edits(write_edits(update.edits))) is Some(got) else {
      fail("refused: \{write_edits(update.edits)}")
    }
    Some(got)
  }
  assert_eq(self.a.document(), self.b.document())
  got
}

///|
fn Pair::run(self : Pair, by_a : Bool, command : Command) -> Unit raise {
  clock.val += 1000UL
  ignore(self.go(by_a, editor => editor.run(command, at_ms=clock.val)))
}

///|
fn Pair::typed(self : Pair, by_a : Bool, text : String) -> Unit raise {
  clock.val += 1000UL
  ignore(self.go(by_a, editor => editor.insert(text, at_ms=clock.val)))
}

///|
fn Pair::undo(self : Pair) -> Unit raise {
  ignore(self.go(true, editor => editor.undo()))
}

///|
test "undo leaves what a peer wrote in the text of the step" {
  let pair = Pair("")
  pair.typed(true, "ab")
  pair.b.pick((0, 1), (0, 1))
  pair.typed(false, "X")
  pair.undo()
  assert_eq(pair.b.lines(), "X")
  ignore(pair.go(true, editor => editor.redo()))
  assert_eq(pair.b.lines(), "aXb")
  // And in blocks that the step moved.
  let pair = Pair("A⏎B")
  pair.run(true, MoveUp)
  pair.b.pick((0, 1), (0, 1))
  pair.typed(false, "X")
  pair.undo()
  assert_eq(pair.b.lines(), "A\nBX")
  // And in a block that the step made: it goes on where the break was.
  for one in [("A⏎B", 1, 1, "AX\nB"), ("hi", 0, 0, "Xhi")] {
    let (keys, at, row, want) = one
    let pair = Pair(keys)
    pair.a.pick((0, at), (0, at))
    pair.run(true, Enter)
    pair.b.pick((row, 0), (row, 0))
    pair.typed(false, "X")
    pair.undo()
    assert_eq(pair.b.lines(), want)
  }
}

///|
test "undo brings back nothing that a peer took away" {
  let pair = Pair("A⏎B")
  pair.run(true, MoveUp)
  pair.b.pick((0, 1), (1, 1))
  pair.run(false, Delete)
  pair.undo()
  assert_eq(pair.b.lines(), "B")
  let pair = Pair("abc")
  pair.a.pick((0, 0), (0, 3))
  pair.run(true, Delete)
  pair.undo()
  pair.b.pick((0, 1), (0, 2))
  pair.run(false, Delete)
  ignore(pair.go(true, editor => editor.redo()))
  pair.undo()
  assert_eq(pair.b.lines(), "ac")
}

///|
test "where a peer changed the style that a step gave, it stays" {
  let pair = Pair("hello")
  pair.a.pick((0, 0), (0, 5))
  pair.run(true, Toggle(Bold))
  pair.b.pick((0, 0), (0, 2))
  pair.run(false, Toggle(Italic))
  pair.undo()
  assert_eq(pair.b.lines(), "{bi:he}llo")
}

///|
test "a caret in code keeps its text when a peer joins that to a paragraph" {
  let pair = Pair("abc⏎code")
  pair.a.pick((1, 0), (1, 0))
  pair.run(true, SetKind(Code("")))
  pair.a.pick((1, 2), (1, 2))
  ignore(pair.go(true, editor => editor.compose("ni", caret=(2, 2), at_ms=0UL)))
  pair.b.pick((0, 3), (0, 3))
  pair.run(false, Delete)
  assert_eq(pair.a.lines(), "abcconide")
  assert_true(pair.a.is_composing())
  assert_eq(pair.a.draw(), "abcconi|de")
  ignore(pair.go(false, editor => editor.undo()))
  assert_true(pair.a.is_composing())
  assert_eq(pair.a.draw(), "abc\n`` coni|de")
}

///|
test "a peer in the text of a composition ends it" {
  for
    one in (
      [
        ((0, 1), (0, 1), "nXi", "X"),
        ((0, 1), (0, 2), "nX", "X"),
        ((0, 0), (0, 2), "X", "X"),
      ] : Array[((Int32, Int32), (Int32, Int32), String, String)]) {
    let (from, to, text, undone) = one
    let pair = Pair("")
    ignore(
      pair.go(true, editor => editor.compose("ni", caret=(2, 2), at_ms=0UL)),
    )
    pair.b.pick(from, to)
    let got = pair.go(false, editor => editor.insert("X", at_ms=0UL))
    assert_true(got is Some({ composition_ended: true, .. }))
    assert_true(!pair.a.is_composing())
    assert_eq(pair.a.lines(), text)
    // The step of the composition is one of typing now.
    pair.undo()
    assert_eq(pair.a.lines(), undone)
  }
  // Beside it the composition goes on.
  let pair = Pair("")
  ignore(pair.go(true, editor => editor.compose("ni", caret=(2, 2), at_ms=0UL)))
  for at in [0, 3] {
    pair.b.pick((0, at), (0, at))
    let got = pair.go(false, editor => editor.insert("X", at_ms=0UL))
    assert_true(got is Some({ composition_ended: false, .. }))
  }
  ignore(pair.go(true, editor => editor.commit(Some("你"), at_ms=0UL)))
  assert_eq(pair.a.lines(), "X你X")
  pair.undo()
  assert_eq(pair.a.lines(), "XX")
  // The caret stays in it, also at its start.
  let pair = Pair("ab")
  pair.a.pick((0, 1), (0, 1))
  ignore(pair.go(true, editor => editor.compose("ni", caret=(0, 0), at_ms=0UL)))
  pair.b.pick((0, 1), (0, 1))
  pair.typed(false, "X")
  assert_eq(pair.a.draw(), "aX|nib")
  pair.run(false, Enter)
  assert_eq(pair.a.draw(), "aX\n|nib")
}

///|
test "a composition owns its step" {
  // One that changes nothing so far, and then a peer writes.
  for cancels in [true, false] {
    let pair = Pair("z")
    pair.a.pick((0, 0), (0, 1))
    ignore(
      pair.go(true, editor => editor.compose("z", caret=(1, 1), at_ms=0UL)),
    )
    pair.b.pick((0, 1), (0, 1))
    pair.typed(false, "X")
    if cancels {
      ignore(pair.go(true, editor => editor.cancel()))
    } else {
      ignore(pair.go(true, editor => editor.commit(Some("字"), at_ms=1UL)))
      assert_eq(pair.a.lines(), "字X")
      pair.undo()
    }
    assert_eq(pair.a.lines(), "zX")
  }
  // One that is taken back leaves the steps that can be made again.
  let editor = played("abc")
  ignore(editor.undo())
  ignore(editor.compose("x", caret=(1, 1), at_ms=0UL))
  assert_true(!editor.can_redo() && editor.redo() is None)
  ignore(editor.cancel())
  assert_true(editor.can_redo())
  ignore(editor.redo())
  assert_eq(editor.lines(), "abc")
  let editor = played("")
  for i in 0..<250 {
    let at_ms = i.to_uint64()
    ignore(editor.compose("n", caret=(1, 1), at_ms~))
    ignore(editor.commit(Some("你"), at_ms~))
  }
  assert_eq(editor.undos.length(), 200)
}

///|
test "an edit for another document is refused" {
  let (a, b) = peers("abc")
  b.pick((0, 1), (0, 2))
  let edits = read_edits(write_edits(b.play_edits("⌫")))
  a.pick((0, 1), (0, 2))
  a.play("X")
  let was = state_of(a)
  assert_true(a.apply_remote(edits) is None)
  assert_eq(state_of(a), was)
  // A place within a character of two units, or behind the text.
  let (a, b) = peers("🌈")
  let edit = b.play_edits("x")[0]
  for offset in [1, 3] {
    let at = At({ text: a.blocks.list[0].id, offset, })
    assert_true(a.apply_remote([{ ..edit, from: at, to: at, }]) is None)
  }
  assert_eq(a.lines(), "🌈")
}

///|
test "a place is between two characters" {
  let editor = played("e\u{301}x")
  editor.pick((0, 1), (0, 1))
  assert_eq(editor.draw(), "|e\u{301}x")
  editor.pick((0, 1), (0, 3))
  assert_eq(editor.draw(), "‹e\u{301}x›")
  editor.pick((0, 3), (0, 1))
  assert_eq(editor.draw(), "‹e\u{301}x›")
  let editor = played("👩👧")
  editor.pick((0, 2), (0, 2))
  editor.play("\u{200D}")
  assert_eq(editor.draw(), "👩\u{200D}👧|")
  editor.play("⌫")
  assert_eq(editor.draw(), "|")
  // Text of a peer at an end of what is selected stays outside.
  for ends in [((0, 1), (1, 1)), ((1, 1), (0, 1)), ((0, 1), (0, 3))] {
    let pair = Pair("abc⏎def")
    pair.a.pick(ends.0, ends.1)
    pair.b.pick((0, 1), (0, 1))
    pair.typed(false, "X")
    pair.run(true, Delete)
    assert_true(pair.a.lines().has_prefix("aX"))
  }
}

///|
test "the caret of a composition is in the text when an accent after it goes" {
  let pair = Pair("\u{301}")
  pair.a.pick((0, 0), (0, 0))
  let text = pair.a.block(0).unwrap().id
  let pos = (offset : Int32) => ({ text, offset, } : Pos)
  ignore(pair.go(true, e => e.compose("e", caret=(1, 1), at_ms=1UL)))
  assert_eq(pair.a.selection(), Range(pos(2), pos(2)))
  ignore(pair.go(false, e => e.insert("", range=(pos(1), pos(2)), at_ms=2UL)))
  assert_true(pair.a.is_composing())
  assert_eq(pair.a.selection(), Range(pos(1), pos(1)))
  assert_eq(pair.a.selected_in(text), Some((1, 1)))
}

///|
test "an undo takes a container away from all that a peer made of its blocks" {
  // What A wraps, where B is, what B does, and the document after the undo of A.
  let cases : Array[(Command, (Int32, Int32), Command, String)] = [
    (ToggleDetails, (1, 1), Enter, "aa⏎b⏎b⏎cc⏎dd"),
    (ToggleQuote, (1, 1), Enter, "aa⏎b⏎b⏎cc⏎dd"),
    // Before the first of them, and behind the last.
    (ToggleQuote, (0, 0), Enter, "⏎aa⏎bb⏎cc⏎dd"),
    (ToggleDetails, (2, 2), Enter, "aa⏎bb⏎cc⏎⏎dd"),
    // What B put around a block stays.
    (ToggleDetails, (1, 1), ToggleQuote, "aa⏎> bb⏎cc⏎dd"),
    (ToggleDetails, (0, 1), ToggleList(Bullet), "- aa⏎bb⏎cc⏎dd"),
    (ToggleQuote, (2, 1), ToggleDetails, "aa⏎bb⏎▾ cc⏎dd"),
    (ToggleList(Bullet), (1, 1), ToggleQuote, "aa⏎> bb⏎cc⏎dd"),
    // An item that B began is of B.
    (ToggleList(Bullet), (1, 1), Enter, "aa⏎b⏎- b⏎cc⏎dd"),
  ]
  for case in cases {
    let (wrap, at, does, left) = case
    let pair = Pair("aa⏎bb⏎cc⏎dd")
    pair.a.pick((0, 0), (2, 2))
    pair.run(true, wrap)
    pair.b.pick(at, at)
    pair.run(false, does)
    let both = pair.b.document()
    pair.undo()
    assert_eq(pair.b.lines().replace_all(old="\n", new="⏎"), left)
    ignore(pair.go(true, editor => editor.redo()))
    assert_eq(pair.b.document(), both)
    pair.undo()
    assert_eq(pair.a.lines().replace_all(old="\n", new="⏎"), left)
    // The step of B is what it was.
    ignore(pair.go(false, editor => editor.undo()))
    assert_eq(pair.a.lines(), "aa\nbb\ncc\ndd")
  }
}

///|
test "an undo of a wrap leaves all that a peer wrote, and a redo wraps it" {
  let pair = Pair("aa⏎bb⏎cc")
  pair.a.pick((0, 0), (2, 2))
  pair.run(true, ToggleDetails)
  pair.b.pick((1, 1), (1, 1))
  pair.run(false, Enter)
  pair.typed(false, "peer")
  pair.run(false, Enter)
  pair.typed(false, "more")
  let written = pair.a.document()
  pair.undo()
  assert_eq(pair.b.lines(), "aa\nb\npeer\nmoreb\ncc")
  assert_eq(pair.b.hidden(_ => true), [])
  ignore(pair.go(true, editor => editor.redo()))
  assert_eq(pair.b.document(), written)
  // Written between the undo and the redo.
  pair.undo()
  pair.b.pick((1, 1), (1, 1))
  pair.run(false, Enter)
  ignore(pair.go(true, editor => editor.redo()))
  assert_eq(pair.b.lines(), "▾ aa\n  b\n  \n  peer\n  moreb\n  cc")
  assert_eq(pair.b.hidden(_ => true), [(1, 6)])
}

///|
test "many places get their texts in one step, whatever a peer writes between them" {
  let html = "<p>on<b>e t</b>wo <a href='https://a.b'>one</a>.</p><pre>one</pre><table><tr><td><i>one</i></td><td>x</td></tr></table>"
  let document = read_html(html).document
  let pair = {
    a: Editor::new(document, site=1U),
    b: Editor::new(document, site=2U),
  }
  let (text, code) = (document.blocks[0].id, document.blocks[1].id)
  guard document.blocks[2].body is Table(table) else { fail("no table") }
  let place = (text : UInt64, from : Int32, to : Int32, word : String) => {
    let place : (Pos, Pos, String) = (
      { text, offset: from, },
      { text, offset: to, },
      word,
    )
    place
  }
  let places = [
    place(text, 0, 3, "1"),
    place(text, 8, 11, "un"),
    place(code, 0, 3, "1"),
    place(table.cell(0, 0), 0, 3, ""),
  ]
  assert_true(
    pair.go(true, editor => editor.replace_each(places, at_ms=0UL)) is Some(_),
  )
  let texts = pair.b.text(text).unwrap()
  assert_eq(texts.text(), "1 two un.")
  assert_eq([0, 1].map(i => texts.style_at(i).unwrap().bold), [false, true])
  assert_eq([5, 6, 7, 8].map(i => texts.style_at(i).unwrap().link is Some(_)), [
    false, true, true, false,
  ])
  assert_eq(pair.b.text(code).unwrap().text(), "1")
  assert_eq(pair.b.text(table.cell(0, 0)).unwrap().text(), "")
  pair.b.select({ text, offset: 3, }, { text, offset: 3, })
  pair.typed(false, "X")
  assert_eq(pair.b.text(text).unwrap().text(), "1 tXwo un.")
  let written = pair.a.document()
  pair.undo()
  assert_eq(pair.b.text(text).unwrap().text(), "one tXwo one.")
  assert_true(!pair.a.can_undo())
  ignore(pair.go(true, editor => editor.redo()))
  assert_eq(pair.b.document(), written)
  // A place that is not there any more refuses all of them.
  assert_true(
    pair.a.replace_each([place(9999UL, 0, 1, "y")], at_ms=0UL) is None,
  )
}

///|
test "no id comes twice, and there is a last one" {
  let ids = (document : Document) => document.blocks.map(block => block.id)
  let document = Document::new([
    paragraph(4294967295UL, "a"),
    paragraph(4294967296UL, "b"),
    paragraph(0UL, "c"),
    paragraph(4294967296UL, "d"),
  ])
  assert_eq(ids(document), [
    4294967295UL, 4294967296UL, 4294967297UL, 4294967298UL,
  ])
  let full = Document::new([paragraph(18446744073709551615UL, "x")])
  let editor = Editor::new(full, site=4294967295U)
  for command in ([Enter, ToggleQuote, ToggleList(Bullet)] : Array[Command]) {
    assert_true(!editor.now(command))
  }
  assert_eq(editor.document(), full)
  editor.play("y")
  assert_eq(editor.lines(), "yx")
}

///|
test "an empty first line is a break" {
  let copied = played("abc⏎def")
  copied.pick((0, 3), (1, 0))
  let slice = copied.copy()
  assert_eq(write_text(slice), "\n")
  let paste = (keys : String, slice : Slice) => {
    let editor = played(keys)
    ignore(editor.now(Paste(slice)))
    editor.draw().replace_all(old="\n", new="⏎")
  }
  for one in [("xy←←", "⏎|xy"), ("xy←", "x⏎|y"), ("", "⏎|")] {
    assert_eq(paste(one.0, slice), one.1)
    // Through the clipboard of another app as well.
    let read = read_html(write_html(slice)).to_slice()
    assert_eq(paste(one.0, read), one.1)
    assert_eq(paste(one.0, read_text("\n").to_slice()), one.1)
  }
  for one in [("\ny", "⏎y|xy"), ("x\ny", "x⏎y|xy"), ("\n\ny", "⏎⏎y|xy")] {
    assert_eq(paste("xy←←", read_text(one.0).to_slice()), one.1)
  }
  // Whole blocks stay blocks of their own.
  copied.pick((0, 0), (1, 3))
  assert_eq(paste("xy←", copied.copy()), "x⏎abc⏎def|⏎y")
}
