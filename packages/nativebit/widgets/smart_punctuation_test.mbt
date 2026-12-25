///|
test "smart text input converts typed quotes in the ui locale" {
  let f = fx()
  let buffer = @signal.TextBuffer::new(f.scope)
  f.ui.enable_smart_punctuation(buffer)
  f.ui.text_input(f.scope, f.root, 79501UL, buffer, label="Quote")
  |> ignore
  f.frame()
  buffer.insert_text("\"") |> ignore
  assert_eq(buffer.text(), "“")
  buffer.insert_text("x") |> ignore
  buffer.insert_text("\"") |> ignore
  assert_eq(buffer.text(), "“x”")
}
