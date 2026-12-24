///|
test "a still press in a field selects nothing when the zoom changes under it" {
  for code in [false, true] {
    let f = zoom_fx(() => (2.0, 10.0, 20.0))
    let buffer = @signal.TextBuffer::new(
      f.scope,
      initial="hello world",
      multiline=code,
    )
    if code {
      let layout = zoom_box(150.0, 40.0)
      f.driver.mount_code_field(f.scope, f.page, 20UL, buffer, layout~)
      |> ignore
    } else {
      f.driver.mount_text_field(f.scope, f.page, 20UL, buffer) |> ignore
    }
    let (x, y) : (Float, Float) = (110.0, 54.0)
    f.frame()
    f.driver.push_pointer(x, y, Down)
    let at = buffer.state().selection_range()
    assert_eq(at.0, at.1)
    f.driver.scene().set_node_zoom(f.page.id(), 1.0, 10.0, 20.0) |> ignore
    f.frame()
    f.driver.push_pointer(x, y, Move)
    f.driver.push_pointer(x, y, Up)
    assert_eq(buffer.state().selection_range(), at, msg="code \{code}")
    f.driver.push_key(@signal.KeyInput::text("X")) |> ignore
    assert_eq(buffer.state().text, "hellXo world", msg="code \{code}")
  }
}

///|
test "a press in a code field goes on in the text the wheel brings under it" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let lines = Array::makei(40, i => "line \{i}").join("\n")
  let buffer = @signal.TextBuffer::new(f.scope, initial=lines, multiline=true)
  f.driver.mount_code_field(
    f.scope,
    f.page,
    20UL,
    buffer,
    layout=zoom_box(150.0, 80.0),
  )
  |> ignore
  f.frame()
  f.driver.push_pointer(45.0, 40.0, Down)
  f.driver.push_pointer(45.0, 60.0, Move)
  let near = buffer.state().selection_range().1
  f.frame()
  f.driver.push_scroll(45.0, 60.0, 0.0, 200.0) |> ignore
  f.frame()
  f.driver.push_pointer(45.0, 60.0, Move)
  assert_true(buffer.state().selection_range().1 > near + 40)
}
