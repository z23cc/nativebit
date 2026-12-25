///|
test "the counts follow every change of the document" {
  let page = RichPage("one two\n\n中文")
  let editor = page.editor
  let seen = []
  editor.driver
  .root_scope()
  .effect(() => {
    seen.push(
      (editor.characters(), editor.characters(utf16=true), editor.words()),
    )
  })
  page.click((0, 7))
  assert_true(editor.change(doc => doc.insert(" 👍🏽", at_ms=0UL)))
  editor.host([SetMarkedText(-1, 0, 1, 0, "가", [])])
  editor.peer((1, 0), peer => peer.insert("a ", at_ms=0UL))
  page.frame()
  assert_eq(seen.last(), Some((14, 17, 6)))
  assert_true(editor.undo())
  assert_true(editor.undo())
  page.frame()
  assert_eq(seen.last(), Some((11, 11, 5)))
}

///|
/// An editor with a peer that gets all it does.
fn limited(
  markdown : String,
  most : Int32,
) -> (RichEditor, @richdoc.Editor) raise {
  let editor = rich(markdown)
  let peer = @richdoc.Editor::new(editor.document(), site=9U)
  editor.limit(Some(most))
  editor.on_edits(edits => ignore(peer.apply_remote(edits)))
  (editor, peer)
}

///|
test "a host goes on with what is there after an edit that the limit refused" {
  let (editor, peer) = limited("abc", 5)
  editor.pick((0, 1), (0, 1))
  let host = LateHost(editor)
  host.put(-1, 0, "1234")
  assert_eq(editor.draw(), "a|bc")
  assert_eq(editor.driver.ime_model().unwrap().text, "abc")
  // It does not know that yet, and corrects what is behind it in its own text.
  host.put(5, 2, "BC")
  assert_eq(editor.draw(), "aBC|")
  editor.host([InsertText(-1, 0, "12")], ime=false)
  assert_eq(editor.draw(), "aBC12|")
  ignore(editor.driver.push_paste("zz"))
  assert_eq(editor.draw(), "aBC12|")
  assert_eq(peer.document(), editor.document())
}

///|
test "a composition over the limit is cut whatever ends it, and the host goes on" {
  let ends : Array[(String, (RichEditor) -> Unit raise, String)] = [
    ("text", ed => ed.host([InsertText(-1, 0, "中文")]), "a中|b"),
    ("nothing", ed => ed.host([UnmarkText]), "az|b"),
    ("a click before", ed => ed.pick((0, 1), (0, 1)), "a|zb"),
    ("a click behind", ed => ed.pick((0, 7), (0, 7)), "azb|"),
    ("a command", ed => assert_true(ed.run(Enter)), "az⏎|b"),
    ("a refused command", ed => assert_true(ed.run(HardBreak)), "az|b"),
  ]
  for case in ends {
    let (what, end, after) = case
    let (editor, peer) = limited("ab", 3)
    editor.pick((0, 1), (0, 1))
    editor.host([SetMarkedText(-1, 0, 5, 0, "zhong", [])])
    assert_eq((what, editor.draw()), (what, "a[zhong|]b"))
    end(editor)
    assert_eq((what, editor.draw()), (what, after))
    assert_eq(peer.document(), editor.document())
    let model = editor.driver.ime_model().unwrap()
    assert_eq((what, model.marked_start), (what, -1))
    // The next key, without room and with some.
    editor.host([InsertText(-1, 0, "c")], ime=false)
    assert_eq((what, editor.draw()), (what, after))
    editor.limit(Some(4))
    editor.host([InsertText(-1, 0, "c")], ime=false)
    assert_eq((what, editor.draw()), (what, after.replace(old="|", new="c|")))
    assert_eq(peer.document(), editor.document())
  }
  // A syllable that finds no room is taken back, and the next one starts.
  let (editor, peer) = limited("ab", 2)
  editor.host([SetMarkedText(-1, 0, 1, 0, "가", [])])
  editor.host([InsertText(-1, 0, "가"), SetMarkedText(-1, 0, 1, 0, "ㄴ", [])])
  assert_eq(editor.draw(), "[ㄴ|]ab")
  editor.host([UnmarkText])
  assert_eq(editor.draw(), "|ab")
  assert_eq(peer.document(), editor.document())
}

///|
test "the host knows what of its composed text is there" {
  let (editor, peer) = limited("abc", 4)
  editor.pick((0, 1), (0, 1))
  editor.host([SetMarkedText(-1, 0, 5, 0, "zhong", [])])
  let host = LateHost(editor)
  host.put(-1, 0, "中文字")
  assert_eq(editor.draw(), "a中|bc")
  // In its own text "bc" is behind three characters.
  host.put(4, 2, "BC")
  assert_eq(editor.draw(), "a中BC|")
  host.put(1, 1, "国")
  assert_eq(editor.draw(), "a国|BC")
  assert_eq(peer.document(), editor.document())
}

///|
test "in Chinese and Japanese a word is a step of the caret" {
  for
    text in [
      "中文字", "ひらがな", "カタカナ", "我𠀀字", "漢字とかな",
    ] {
    let mut steps = 0
    for at = 0; at < text.length(); {
      steps += 1
      continue @engine.next_word_boundary(text, at)
    }
    assert_eq((text, rich(text).words()), (text, steps))
  }
}
