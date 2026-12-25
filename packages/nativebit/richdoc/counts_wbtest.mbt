///|
/// The counts from the start.
fn counted(document : Document) -> Counts {
  let mut all = no_counts
  let add = (text : Inlines) => {
    let one = Counts::of(text.text)
    all = {
      characters: all.characters + one.characters,
      units: all.units + one.units,
      words: all.words + one.words,
    }
  }
  for block in document.blocks {
    if block.body is Table(table) {
      for row in table.rows {
        for text in row.texts {
          add(text)
        }
      }
    } else if block.body.inlines() is Some(text) {
      add(text)
    }
  }
  all
}

///|
test "words" {
  for
    case in [
      ("", 0),
      ("one two  three", 3),
      ("don't, can’t; 'quoted' l'été", 4),
      ("3.14 1,000,000 12:30 v1.2", 5),
      ("foo_bar foo__bar _x_ __", 3),
      ("well-known a/b", 4),
      ("e\u{301}te\u{301} nai\u{308}ve", 2),
      ("end.Next 3.a a.3", 5),
      ("...  — !? 👍🏽 👩‍👩‍👧 \u{FFFC} ©", 0),
      ("中文字", 3),
      ("我用NativeBit写2个。", 6),
      ("カタカナ・テスト々", 8),
      ("한국어 문장", 2),
      ("Привет мир", 2),
      ("a\nb", 2),
    ] {
    let (text, words) = case
    assert_eq((text, count_words(text)), (text, words))
  }
}

///|
test "characters are those that are seen, and nothing is between two blocks" {
  let html = "<p>e\u{301}👩‍👩‍👧<br>x</p><p></p><hr><table><tr><td>ab</td><td>中</td></tr></table>"
  let editor = Editor::new(read_html(html).document)
  let { characters, units, words, } = editor.counts()
  assert_eq((characters, units, words), (7, 15, 4))
}

///|
test "a step that would go over the limit does nothing" {
  let editor = played("ab👩‍👩‍👧d")
  editor.limit(Some(5))
  let mention = Atom::Mention({ kind: "user", id: "1", label: "@ann", })
  editor.play("e")
  let was = editor.document()
  editor.play("f↵")
  assert_true(!editor.now(InsertAtom(mention)))
  assert_eq(
    (editor.document(), editor.draw()),
    (was, "ab👩‍👩‍👧de|"),
  )
  // What goes makes room for what comes, and what is refused stays selected.
  editor.pick((0, 0), (0, 2))
  editor.play_edits("") |> ignore
  assert_true(editor.insert("xyz", at_ms=0UL) is None)
  assert_eq(editor.draw(), "‹ab›👩‍👩‍👧de")
  assert_true(editor.insert("xy", at_ms=0UL) is Some(_))
  // A block is no character, but text that comes of an atom is.
  editor.play("⌫⏎")
  assert_true(editor.now(InsertAtom(mention)))
  assert_eq(editor.counts().characters, 5)
  assert_true(!editor.now(SetKind(Code(""))))
  let id = editor.blocks.list[0].id
  assert_true(!editor.now(SetBody(id, Paragraph(Inlines::new("abc")))))
  assert_true(editor.now(SetBody(id, Paragraph(Inlines::new("a")))))
  editor.limit(None)
  editor.play("fgh")
  assert_eq(editor.counts().characters, 8)
}

///|
test "all of the places are replaced or none" {
  let editor = played("a b⏎a")
  let replace = (first : String, last : String) => {
    let place = (i : Int32, text : String) => {
      let from : Pos = { text: editor.blocks.list[i].id, offset: 0, }
      (from, { ..from, offset: 1, }, text)
    }
    editor.replace_each([place(0, first), place(1, last)], at_ms=0UL) is Some(_)
  }
  editor.limit(Some(5))
  assert_true(!replace("xyz", "xyz"))
  assert_eq(editor.draw(), "a b\na|")
  // On the way it is over the limit.
  editor.limit(Some(4))
  assert_true(replace("", "xy"))
}

///|
test "a paste is cut to what fits, at a whole character" {
  let slice = (html : String) => read_html(html).to_slice()
  let cells = "<table><tr><td>12</td><td>34</td></tr></table>"
  let family = "<p>1👩‍👩‍👧23</p>"
  for
    case in [
      (4, family, "a1👩‍👩‍👧23|b"),
      (3, family, "a1👩‍👩‍👧2|b"),
      (2, family, "a1👩‍👩‍👧|b"),
      (1, family, "a1|b"),
      (0, family, "a|b"),
      (0, "<p>1</p><p>2</p>", "a|b"),
      (3, "<p>12</p><p>34</p><p>5</p>", "a12\n3|b"),
      (2, "<p>12</p><p>34</p><p>5</p>", "a12|b"),
      // Nothing comes from behind the first thing that does not fit, also when that would.
      (4, "<p>1</p>\{cells}<p>2</p>", "a1|b"),
      (3, "\{cells}<p>2</p>", "a|b"),
    ] {
    let (room, html, after) = case
    let editor = played("ab←")
    editor.limit(Some(2 + room))
    let was = editor.document()
    let done = editor.now(Paste(slice(html)))
    assert_eq((room, html, editor.draw()), (room, html, after))
    assert_eq(done, after != "a|b")
    if done {
      let now = editor.document()
      assert_true(editor.undo() is Some(_))
      assert_eq(editor.document(), was)
      assert_true(editor.redo() is Some(_))
      assert_eq(editor.document(), now)
    }
  }
  // A table fits exactly, and with one character less it does not come.
  for room in [4, 3] {
    let editor = played("ab←")
    editor.limit(Some(2 + room))
    assert_eq(editor.now(Paste(slice(cells))), room == 4)
  }
  // In place of a selection, in code and in a cell.
  let editor = played("abcd")
  editor.limit(Some(4))
  editor.pick((0, 1), (0, 3))
  assert_true(editor.now(Paste(slice("<p>12</p><p>34</p>"))))
  assert_eq(editor.draw(), "a12|d")
  assert_true(editor.now(SetKind(Code(""))))
  editor.pick((0, 1), (0, 3))
  assert_true(editor.now(Paste(slice("<p>5</p><p>67</p>"))))
  assert_eq(editor.blocks.list[0].body, Code("", "a5\nd"))
  let editor = Editor::new(read_html(cells).document)
  editor.limit(Some(5))
  let was = editor.document()
  assert_true(
    !editor.now(
      Paste(slice("<table><tr><td>123</td><td>456</td></tr></table>")),
    ),
  )
  assert_eq(editor.document(), was)
  assert_true(editor.now(Paste(slice(cells))))
  guard editor.blocks.list[0].body is Table(table) else { fail("no table") }
  let from : Pos = { text: table.cell(0, 0), offset: 0, }
  editor.select(from, { ..from, offset: 2, })
  assert_true(editor.now(Paste(slice("<p>5</p><p>67</p>"))))
  assert_eq(editor.text(from.text).unwrap().text(), "5\n6")
}

///|
test "a composition may run over the limit, and is cut when it ends" {
  let start = (keys : String) => {
    let editor = played("ab你好←")
    editor.limit(Some(5))
    editor.play(keys)
    editor
  }
  let compose = (editor : Editor, text : String) => {
    let end = text.length()
    assert_true(editor.compose(text, caret=(end, end), at_ms=0UL) is Some(_))
  }
  let editor = start("")
  compose(editor, "zhongwen")
  assert_eq(editor.draw(), "ab你zhongwen|好")
  assert_true(editor.commit(Some("中文"), at_ms=0UL) is Some(_))
  assert_eq(editor.draw(), "ab你中|好")
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "ab你|好")
  assert_true(editor.redo() is Some(_))
  assert_eq(editor.draw(), "ab你中|好")
  // With what it has.
  let editor = start("")
  compose(editor, "👩‍👩‍👧hong")
  assert_true(editor.commit(None, at_ms=0UL) is Some(_))
  assert_eq(editor.draw(), "ab你👩‍👩‍👧|好")
  // For a selection, and with a peer that writes meanwhile.
  let editor = start("")
  editor.pick((0, 0), (0, 2))
  compose(editor, "zhongwen")
  let peer = Editor::new(editor.document(), site=9U)
  peer.pick((0, 10), (0, 10))
  send(peer.play_edits("X"), editor)
  assert_true(editor.commit(Some("中文字"), at_ms=0UL) is Some(_))
  assert_eq(editor.draw(), "中文|你好X")
  // Nothing of it fits.
  let editor = start("x")
  let entries = editor.undos.length()
  compose(editor, "zhong")
  assert_true(
    editor.commit(Some("中"), at_ms=0UL) is Some({ took_back: true, .. }),
  )
  assert_eq(editor.draw(), "ab你x|好")
  assert_eq(editor.undos.length(), entries)
  // A command ends it first, also one that is refused then.
  for
    case in [
      (Command::Enter, "ab你z\n|好", 2),
      (Backspace, "ab你|好", 2),
      (HardBreak, "ab你z|好", 1),
    ] {
    let (command, after, steps) = case
    let editor = start("")
    let entries = editor.undos.length()
    let peer = Editor::new(editor.document(), site=9U)
    let update = editor.compose("zhong", caret=(5, 5), at_ms=0UL).unwrap()
    send(update.edits, peer)
    assert_true(editor.can(command))
    assert_true(editor.is_composing())
    guard editor.run(command, at_ms=0UL) is Some(update) else { fail(after) }
    send(update.edits, peer)
    assert_eq(editor.draw(), after)
    assert_eq(editor.undos.length(), entries + steps)
    assert_eq(peer.document(), editor.document())
  }
  // The places that come with a step are those before that.
  let editor = start("")
  compose(editor, "zhong")
  let text = editor.blocks.list[0].id
  let place : (Pos, Pos) = ({ text, offset: 8, }, { text, offset: 9, })
  assert_true(editor.replace([place], "X", at_ms=0UL) is Some(_))
  assert_eq(editor.draw(), "ab你zX|")
  let editor = start("")
  compose(editor, "zhong")
  let text = editor.blocks.list[0].id
  let at = (offset : Int32) => ({ text, offset, } : Pos)
  let places = [(at(0), at(1), "X"), (at(8), at(9), "Y")]
  assert_true(editor.replace_each(places, at_ms=0UL) is Some(_))
  assert_eq(editor.lines(), "Xb你zY")
  // They may be in another cell, for text or for another composition.
  let html = "<table><tr><td>12</td><td>34</td></tr></table>"
  for case in [(None, "12zX4"), (Some((1, 1)), "12zX4")] {
    let (caret, after) = case
    let editor = Editor::new(read_html(html).document)
    editor.limit(Some(5))
    guard editor.blocks.list[0].body is Table(table) else { fail("no table") }
    let first : Pos = { text: table.cell(0, 0), offset: 2, }
    let last : Pos = { text: table.cell(0, 1), offset: 0, }
    editor.select(first, first)
    compose(editor, "zhong")
    let place = (last, { ..last, offset: 1, })
    let update = editor.replace([place], "X", compose?=caret, at_ms=0UL)
    assert_true(update is Some(_))
    let texts = [first, last].map(at => editor.text(at.text).unwrap().text)
    assert_eq(texts.join(""), after)
    assert_eq(editor.counts().characters, 5)
    assert_eq(editor.is_composing(), caret is Some(_))
    // The text of the host is mapped by what it sent, so all of this is told.
    assert_eq(update.unwrap().edits.length(), 2)
    assert_true(editor.undo() is Some(_))
  }
  // Under the lock it stays.
  let editor = start("")
  compose(editor, "zhong")
  editor.lock(true)
  ignore(editor.commit(None, at_ms=0UL))
  assert_eq(editor.draw(), "ab你zhong|好")
}

///|
test "peers and undo go over the limit, and then nothing can be added" {
  let pair = Pair("abcdef")
  for editor in [pair.a, pair.b] {
    editor.limit(Some(8))
  }
  // Both had room for it.
  let update = pair.a.insert("12", at_ms=0UL).unwrap()
  pair.b.pick((0, 0), (0, 0))
  let other = pair.b.insert("34", at_ms=0UL).unwrap()
  send(other.edits, pair.a)
  let end = At({ text: pair.b.blocks.list[0].id, offset: 8, })
  let late = pair.b.blocks.fit(end, end, update.edits[0].inserted)
  send([late.unwrap()], pair.b)
  assert_eq(pair.a.document(), pair.b.document())
  pair.typed(true, "x")
  pair.typed(false, "x")
  assert_eq(pair.a.lines(), "34abcdef12")
  pair.a.pick((0, 0), (0, 4))
  pair.typed(true, "uvwxy")
  assert_eq(pair.a.draw(), "‹34ab›cdef12")
  pair.typed(true, "uvwx")
  assert_eq(pair.a.lines(), "uvwxcdef12")
  pair.a.pick((0, 0), (0, 4))
  pair.run(true, Paste(Slice::text(Inlines::new("yz123"))))
  assert_eq(pair.a.lines(), "yz12cdef12")
  pair.a.pick((0, 0), (0, 4))
  pair.typed(true, "")
  assert_eq(pair.a.lines(), "cdef12")
  pair.undo()
  assert_eq(pair.a.lines(), "yz12cdef12")
}
