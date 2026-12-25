///|
fn smart_editor() -> Editor {
  Editor::new(Document::new([]), smart_quotes=@graphemes.SmartQuotes::english())
}

///|
test "rich smart punctuation converts and undoes the replacement first" {
  let editor = smart_editor()
  editor.play("say \"hi\" -- wait... done ")
  editor.play(" ")
  assert_eq(editor.draw(), "say “hi” – wait… done. |")
  // One undo takes back only the replacement (the ". ").
  ignore(editor.undo())
  assert_eq(editor.draw(), "say “hi” – wait… done  |")
  ignore(editor.redo())
  assert_eq(editor.draw(), "say “hi” – wait… done. |")
}

///|
test "rich smart punctuation leaves code and dividers alone" {
  let editor = smart_editor()
  editor.play("---")
  assert_eq(editor.draw(), "---\n|")
  let code = smart_editor()
  code.play("``` ")
  code.play("a--")
  assert_true(code.draw().contains("a--"))
  let inline = smart_editor()
  inline.play("`a--")
  assert_true(inline.draw().contains("`a--"))
}
