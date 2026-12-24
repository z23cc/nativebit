///|
test "macOS replacement lookup is opt in, word bounded and one reversible edit" {
  let sc = @signal.Scope::root(@signal.Graph::new())
  defer sc.dispose()
  let field = @signal.TextBuffer::new(sc, initial="omw")
  field.insert_text(" ") |> ignore
  assert_eq(field.text(), "omw ")
  let words = { "omw": "On my way!" }
  @mac.text_replacements(field, lookup=w => words.get(w))
  field.set_text("xomw") |> ignore
  field.insert_text(" ") |> ignore
  assert_eq(field.text(), "xomw ")
  field.set_text("😀 omw") |> ignore
  field.commit(" ") |> ignore
  assert_eq(field.text(), "😀 On my way! ")
  assert_true(field.undo())
  assert_eq(field.text(), "😀 omw")
  field.set_marked(" ") |> ignore
  field.commit(" ") |> ignore
  assert_eq(field.text(), "😀 omw ")
  let short = @signal.TextBuffer::new(sc, initial="omw", filter={
    ..@signal.InputFilterSpec::default(),
    max_utf16_len: 5,
  })
  @mac.text_replacements(short, lookup=w => words.get(w))
  short.insert_text(".") |> ignore
  assert_eq(short.text(), "omw.")
}
