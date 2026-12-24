///|
test "rich text uses the same visual stops, selection anchor and range edges" {
  let page = RichPage("File 42 שלום\n\nFile 42 مرحبا")
  let d = page.driver
  d.bind_direction(page.field.scope(), () => Ltr)
  page.frame()
  page.click((0, 1))
  page.keys([@engine.sel_move_to_end_of_line])
  assert_eq(page.editor.ends().1.offset, 8)
  page.keys([@engine.sel_move_left_and_modify_selection])
  let (a, b) = page.editor.ends()
  assert_eq((a.offset, b.offset), (8, 9))
  page.keys([@engine.sel_move_to_beginning_of_line, @engine.sel_move_word_right])
  assert_eq(page.editor.ends().1.offset, 4)
  page.now_ns += 10000000000UL
  page.pointer((0, 5), Down)
  page.pointer((0, 9), Move)
  page.pointer((0, 9), Up)
  page.frame()
  let (a, b) = page.editor.ends()
  assert_eq((a.offset, b.offset), (5, 9))
  page.keys([@engine.sel_move_down])
  assert_eq(page.editor.ends().1.offset, 10)
}

///|
test "the visual edge of a rich block can be inside its source" {
  let page = RichPage("File 42 שלום\n\nFile 42 مرحبا")
  page.driver.bind_direction(page.field.scope(), () => Ltr)
  page.frame()
  page.click((0, 1))
  page.keys([@engine.sel_move_to_end_of_line, @engine.sel_move_right])
  assert_eq(page.editor.draw(), "File 42 שלום⏎|File 42 مرحبا")
  page.keys([@engine.sel_move_left])
  assert_eq(page.editor.draw(), "File 42 |שלום⏎File 42 مرحبا")
}
