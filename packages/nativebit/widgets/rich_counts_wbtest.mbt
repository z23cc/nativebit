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
