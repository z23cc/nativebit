///|
test "text input publishes its label and clears the error and the invalid mark together" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  let error = f.scope.signal("")
  let field = f.ui.text_input(f.scope, f.root, 5UL, buf, label="Display name", error=() => {
    error.get()
  })
  f.frame()
  let rec = f.ax_of(field)
  assert_eq(rec.role, 3U)
  assert_eq(rec.label, "Display name")
  assert_eq(rec.value, "Ada")
  assert_true(has(rec.flags, ax_enabled | ax_settable))
  assert_false(has(rec.flags, ax_invalid))
  assert_eq(f.ax().filter(r => r.role == 24U).length(), 0)
  error.set("Name is required")
  let bad = f.ax_of(field)
  assert_true(has(bad.flags, ax_invalid))
  let recs = f.ax()
  let msg = recs.filter(r => r.role == 24U)
  assert_eq(msg.length(), 1)
  assert_eq(msg[0].label, "Name is required")
  assert_eq(recs[msg[0].row_index].packed, bad.packed)
  error.set("")
  assert_false(has(f.ax_of(field).flags, ax_invalid))
  assert_eq(f.ax().filter(r => r.role == 24U).length(), 0)
}

///|
test "text input edits through the driver and submits on Return" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  let mut submitted = ""
  let field = f.ui.text_input(f.scope, f.root, 5UL, buf, label="Display name", on_submit=text => {
    submitted = text
  })
  f.frame()
  f.click(field)
  assert_true(f.is_focused(field))
  assert_eq(f.driver.push_key(@signal.KeyInput::text("!")), L1)
  // Rule L3: the harness click lands near the field's left edge, where
  // the accepted glyphs put the caret at offset 0, so "!" goes first.
  assert_eq(buf.text(), "!Ada")
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq(submitted, "!Ada")
}

///|
test "marked text blocks Return and the submit" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope)
  let mut submits = 0
  let field = f.ui.text_input(f.scope, f.root, 5UL, buf, label="Name", on_submit=_ => {
    submits = submits + 1
  })
  f.frame()
  f.click(field)
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  assert_true(buf.is_composing())
  assert_eq(f.press(@engine.vk_return), L1)
  assert_eq(submits, 0)
  assert_true(buf.is_composing())
}

///|
test "a disabled text input rejects pointer, Tab and AX editing, and disabling releases the IME" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  let enabled = f.scope.signal(true)
  let field = f.ui.text_input(f.scope, f.root, 5UL, buf, label="Name", enabled=() => {
    enabled.get()
  })
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  f.click(field)
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  assert_true(buf.is_composing())
  enabled.set(false)
  f.frame()
  assert_false(f.ax_of(field).flags.has_bit(ax_enabled))
  assert_false(f.ax_of(field).flags.has_bit(ax_settable))
  assert_false(f.is_focused(field))
  assert_false(buf.is_composing())
  assert_true(f.driver.ime_model() is None)
  f.click(field)
  assert_false(f.is_focused(field))
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(after))
  assert_false(f.driver.push_ax_action(3, field.key(), value="x"))
  assert_eq(buf.text(), "Ada")
}

///|
test "the clear button empties the field and does nothing mid-composition" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  f.ui.text_input(f.scope, f.root, 5UL, buf, label="Name", show_clear=true)
  |> ignore
  f.frame()
  let clear_key = @widgets.part_key(5UL, 0x434C4541UL)
  let field = f.scene().find_unique_by_key(5UL)
  f.driver.push_pointer(5.0, 5.0, Down)
  f.driver.push_pointer(5.0, 5.0, Up)
  assert_true(f.scene().is_valid(f.scene().find_unique_by_key(clear_key)))
  assert_true(f.scene().is_valid(field))
  f.click_key(5UL)
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  f.click_key(clear_key)
  assert_true(buf.is_composing())
  assert_eq(buf.text(), "Ada")
  // N5: the click right after the unmark sees the commit settled, with no frame between.
  assert_true(f.driver.push_ime_unmark(session=f.driver.ime_session()))
  f.click_key(clear_key)
  assert_eq(buf.text(), "")
  f.frame()
  assert_false(f.scene().is_valid(f.scene().find_unique_by_key(clear_key)))
}

///|
test "a multiline buffer is published as a text area, a single line as a text field" {
  let f = fx()
  let one = @signal.TextBuffer::new(f.scope, initial="a")
  let many = @signal.TextBuffer::new(f.scope, initial="a\nb", multiline=true)
  let a = f.ui.text_input(f.scope, f.root, 5UL, one, label="One")
  let b = f.ui.text_input(f.scope, f.root, 6UL, many, label="Many")
  f.frame()
  assert_eq(f.ax_of(a).role, 3U)
  assert_eq(f.ax_of(b).role, 4U)
}

///|
test "the clear button tells the truth about being pressable during composition" {
  let f = fx()
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  f.ui.text_input(f.scope, f.root, 5UL, buf, label="Name", show_clear=true)
  |> ignore
  f.frame()
  let clear_key = @widgets.part_key(5UL, 0x434C4541UL)
  assert_true(has(f.ax_by_key(clear_key).flags, ax_enabled | ax_press))
  f.click_key(5UL)
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  f.frame()
  assert_false(has_any(f.ax_by_key(clear_key).flags, ax_enabled | ax_press))
  assert_true(f.driver.push_ime_unmark(session=f.driver.ime_session()))
  f.frame()
  assert_true(has(f.ax_by_key(clear_key).flags, ax_enabled | ax_press))
}
