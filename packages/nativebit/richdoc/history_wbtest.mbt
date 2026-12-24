///|
fn typed(editor : Editor, text : String, at_ms : UInt64) -> Unit {
  for i, key in text.iter2() {
    ignore(editor.insert(key.to_string(), at_ms=at_ms + i.to_uint64() * 10UL))
  }
}

///|
test "typing without a pause is one step" {
  let editor = Editor::new(Document::new([]))
  typed(editor, "one", 0UL)
  typed(editor, " two", 400UL)
  typed(editor, " three", 1000UL)
  assert_eq(editor.undos.length(), 2)
  // A step has one edit, however long it is.
  assert_eq(editor.undos[0].steps.length(), 1)
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "one two|")
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "|")
  assert_true(editor.undo() is None)
  assert_true(editor.redo() is Some(_))
  assert_true(editor.redo() is Some(_))
  assert_eq(editor.draw(), "one two three|")
  // Deleting is a step of its own, in both directions.
  for i in 0..<3 {
    ignore(editor.run(Backspace, at_ms=2000UL + i.to_uint64()))
  }
  editor.pick((0, 3), (0, 3))
  for i in 0..<4 {
    ignore(editor.run(Delete, at_ms=2010UL + i.to_uint64()))
  }
  assert_eq(editor.draw(), "one| th")
  assert_eq(editor.undos.length(), 4)
  assert_eq(editor.undos[2].steps.length(), 1)
  assert_eq(editor.undos[3].steps.length(), 1)
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "one| two th")
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "one two three|")
}

///|
test "a caret that went elsewhere starts a step" {
  let editor = Editor::new(Document::new([]))
  typed(editor, "ab", 0UL)
  editor.pick((0, 1), (0, 1))
  typed(editor, "c", 30UL)
  assert_eq(editor.undos.length(), 2)
  // And so does something selected, which the step that replaces it brings back.
  editor.pick((0, 0), (0, 2))
  typed(editor, "xy", 60UL)
  assert_eq(editor.draw(), "xy|b")
  assert_eq(editor.undos.length(), 3)
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "‹ac›b")
}

///|
test "the history keeps 200 steps" {
  let editor = Editor::new(Document::new([]))
  for i in 0..<250 {
    typed(editor, "a", i.to_uint64() * 1000UL)
  }
  let mut n = 0
  while editor.undo() is Some(_) {
    n += 1
  }
  assert_eq(n, 200)
  assert_eq(editor.draw(), "a".repeat(50) + "|")
}

///|
test "a composition is one step" {
  let editor = played("ab")
  editor.pick((0, 1), (0, 2))
  let compose = (text : String) => {
    editor.compose(text, caret=(text.length(), text.length()), at_ms=0UL)
  }
  assert_true(compose("n") is Some(_))
  assert_true(compose("ni") is Some({ splices: [], context: None, .. }))
  assert_true(editor.is_composing())
  assert_eq(editor.draw(), "ani|")
  let id = editor.blocks.list[0].id
  assert_eq(
    editor.composition(),
    Some(({ text: id, offset: 1, }, { text: id, offset: 3, })),
  )
  assert_true(editor.commit(Some("你"), at_ms=0UL) is Some(_))
  assert_true(!editor.is_composing())
  assert_eq(editor.draw(), "a你|")
  assert_true(editor.undo() is Some(_))
  assert_eq(editor.draw(), "a‹b›")
  assert_true(editor.redo() is Some(_))
  assert_eq(editor.draw(), "a你|")
}

///|
test "a composition that is taken back leaves nothing" {
  let editor = played("ab")
  editor.pick((0, 1), (0, 2))
  let steps = editor.undos.length()
  for
    end in (
      [editor => editor.cancel(), editor => editor.undo()] :
      Array[(Editor) -> Update?]) {
    ignore(editor.compose("ni", caret=(2, 2), at_ms=0UL))
    ignore(editor.compose("nih", caret=(1, 1), at_ms=0UL))
    assert_eq(editor.draw(), "an|ih")
    assert_true(end(editor) is Some(_))
    assert_eq(editor.draw(), "a‹b›")
    assert_eq(editor.undos.length(), steps)
    assert_true(!editor.can_redo())
    assert_true(!editor.is_composing())
  }
  // At a caret, with the text deleted again, nothing has happened.
  editor.pick((0, 1), (0, 1))
  ignore(editor.compose("n", caret=(1, 1), at_ms=0UL))
  assert_true(editor.compose("", caret=(0, 0), at_ms=0UL) is Some(_))
  assert_true(!editor.is_composing())
  assert_eq(editor.undos.length(), steps)
  // The style asked for is there again.
  assert_true(editor.now(Toggle(Bold)))
  ignore(editor.compose("n", caret=(1, 1), at_ms=0UL))
  assert_eq(editor.draw(), "a{b:n}|b")
  ignore(editor.cancel())
  assert_true(editor.style().bold)
}

///|
test "what ends a composition keeps its text" {
  let compose = (editor : Editor) => {
    ignore(editor.compose("ni", caret=(2, 2), at_ms=0UL))
  }
  let editor = played("a")
  compose(editor)
  assert_true(editor.now(Enter))
  assert_eq(editor.draw(), "ani\n|")
  compose(editor)
  editor.pick((0, 0), (0, 0))
  assert_true(!editor.is_composing())
  assert_eq(editor.draw(), "|ani\nni")
  for one in ["ani\n|", "ani|", "a|"] {
    assert_true(editor.undo() is Some(_))
    assert_eq(editor.draw(), one)
  }
  // A command that does nothing leaves it as it is.
  compose(editor)
  assert_true(!editor.now(Outdent))
  assert_true(editor.is_composing())
  // Markdown takes effect when it ends.
  let editor = played("**")
  ignore(editor.compose("ni", caret=(2, 2), at_ms=0UL))
  ignore(editor.commit(Some("你**"), at_ms=0UL))
  assert_eq(editor.draw(), "{b:你}|")
  ignore(editor.undo())
  assert_eq(editor.draw(), "**你**|")
}

///|
test "a correction replaces a range and leaves the caret" {
  let editor = played("teh cat")
  let id = editor.blocks.list[0].id
  let range : (Pos, Pos) = ({ text: id, offset: 0, }, { text: id, offset: 3, })
  assert_true(editor.insert("the", range~, at_ms=0UL) is Some(_))
  assert_eq(editor.draw(), "the cat|")
  // An accent chosen for the letter before the caret.
  let range : (Pos, Pos) = ({ text: id, offset: 5, }, { text: id, offset: 6, })
  editor.pick((0, 6), (0, 6))
  assert_true(editor.insert("âà", range~, at_ms=0UL) is Some(_))
  assert_eq(editor.draw(), "the câà|t")
}

///|
/// Two editors of one document.
fn peers(keys : String) -> (Editor, Editor) {
  let a = played(keys)
  (a, Editor::new(a.document(), site=2U))
}

///|
fn send(edits : Array[Edit], to : Editor) -> Unit raise {
  assert_true(to.apply_remote(edits) is Some(_))
}

///|
test "undo takes back what was done here only" {
  let (a, b) = peers("one⏎two")
  a.pick((0, 3), (0, 3))
  send(a.play_edits("x"), b)
  a.pick((1, 0), (1, 3))
  guard a.run(Toggle(Bold), at_ms=0UL) is Some(update) else { fail("no bold") }
  send(update.edits, b)
  // The other one writes before both, and puts a block between.
  b.pick((0, 0), (0, 0))
  send(b.play_edits("yy→→→→⏎z"), a)
  assert_eq(a.document(), b.document())
  assert_eq(a.draw(), "yyonex\nz\n{b:‹two}›")
  assert_true(a.undo() is Some(_))
  assert_eq(a.draw(), "yyonex\nz\n‹two›")
  assert_true(a.undo() is Some(_))
  assert_eq(a.draw(), "yyone|\nz\ntwo")
  assert_true(a.redo() is Some(_))
  assert_true(a.redo() is Some(_))
  assert_eq(a.document(), b.document())
}

///|
test "a step whose place is gone is skipped" {
  let (a, b) = peers("one⏎two")
  a.pick((0, 3), (0, 3))
  send(a.play_edits("x"), b)
  a.pick((1, 3), (1, 3))
  send(a.play_edits("y"), b)
  // The block of the second step goes, and with it what was typed there before.
  b.pick((0, 4), (1, 4))
  send(b.play_edits("⌫"), a)
  assert_eq(a.document(), b.document())
  assert_eq(a.draw(), "onex|")
  assert_true(a.undo() is Some(_))
  assert_eq(a.draw(), "one|")
  assert_true(a.undo() is Some(_))
  assert_eq(a.draw(), "on|")
}

///|
test "the edits of a peer are made all or none" {
  let editor = played("ab⏎c")
  let was = state_of(editor)
  let id = editor.blocks.list[0].id
  let at = At({ text: id, offset: 1, })
  let good = editor.blocks.fit(at, at, Slice::text(Inlines::new("x"))).unwrap()
  let lost = Before(77UL)
  let bad : Array[Edit] = [
    { ..good, from: lost, to: lost, },
    { ..good, from: At({ text: id, offset: 9, }), },
    {
      ..good,
      from: End,
      to: End,
      inserted: { head: no_inlines, blocks: [paragraph(id, "")], },
    },
  ]
  for one in bad {
    assert_true(editor.apply_remote([good, one]) is None)
    assert_eq(state_of(editor), was)
  }
  assert_true(editor.apply_remote([good]) is Some(_))
  assert_eq(editor.draw(), "axb\nc|")
}

///|
test "a composition goes on while a peer writes" {
  let editor = played("ab⏎c")
  editor.pick((0, 1), (0, 2))
  ignore(editor.compose("ni", caret=(2, 2), at_ms=0UL))
  let id = editor.blocks.list[0].id
  let put = (offset : Int32, text : String) => {
    let at = At({ text: id, offset, })
    let edit = editor.blocks.fit(at, at, Slice::text(Inlines::new(text)))
    assert_true(editor.apply_remote([edit.unwrap()]) is Some(_))
  }
  put(0, "x")
  put(2, "y")
  put(5, "z")
  assert_true(editor.is_composing())
  assert_eq(editor.draw(), "xayni|z\nc")
  ignore(editor.compose("nih", caret=(3, 3), at_ms=0UL))
  assert_eq(editor.draw(), "xaynih|z\nc")
  ignore(editor.cancel())
  assert_eq(editor.draw(), "xay‹b›z\nc")
  // It ends when its block goes.
  ignore(editor.compose("ni", caret=(2, 2), at_ms=0UL))
  let gone = editor.blocks.fit(
    Before(id),
    Before(editor.blocks.list[1].id),
    no_slice,
  )
  assert_true(editor.apply_remote([gone.unwrap()]) is Some(_))
  assert_true(!editor.is_composing())
  assert_eq(editor.draw(), "|c")
}

///|
test "random edits of a peer between random commands" {
  let mut skipped = 0
  for seed in 0..<10 {
    let dice = Dice(seed.to_uint64() + 900UL)
    let editor = Editor::new(dice.document(4), site=3U)
    let mirror = Mirror(editor)
    for step in 0..<400 {
      let at_ms = step.to_uint64() * 1000UL
      let update = match dice.below(10) {
        0 | 1 => {
          let from = random_gap(dice, editor.blocks)
          let to = if dice.below(2) == 0 {
            from
          } else {
            random_gap(dice, editor.blocks)
          }
          let slice = random_slice(dice, editor.blocks, from)
          match editor.blocks.fit(from, to, slice) {
            Some(edit) => editor.apply_remote([edit])
            None => None
          }
        }
        2 | 3 | 4 => {
          let could = editor.can_undo()
          let update = editor.undo()
          if could && update is None {
            skipped += 1
          }
          update
        }
        5 => editor.redo()
        6 => {
          let word = dice.word()
          editor.compose(word, caret=(0, word.length()), at_ms~)
        }
        7 => {
          random_select(dice, editor)
          None
        }
        _ => editor.run(random_command(dice, editor), at_ms~)
      }
      if update is Some(update) {
        mirror.follow(editor, update)
      }
      check_blocks(editor.blocks)
      check_selection(editor)
      if editor.composition() is Some((from, to)) {
        assert_eq(from.text, to.text)
        assert_true(from.offset <= to.offset)
        assert_true(editor.blocks.find(from.text) is Some(_))
      }
      if editor.count() > 60 {
        break
      }
    }
  }
  assert_true(skipped < 40)
}
