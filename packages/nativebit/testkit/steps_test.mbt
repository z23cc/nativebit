///|
fn steps_view(
  ui : @widgets.Ui,
  sc : @signal.Scope,
  root : @signal.NodeHandle,
) -> Unit {
  let on = sc.signal(false)
  let buffer = @signal.TextBuffer::new(sc, initial="seed")
  let page = ui.surface(sc, root, layout={
    ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
    direction: Column,
    gap: 8.0,
    pad_t: 12.0,
    pad_l: 12.0,
    pad_r: 12.0,
  })
  ui.checkbox(sc, page, 30UL, "Agree", () => on.get(), () => on.update(v => !v))
  |> ignore
  ui.text_input(sc, page, 31UL, buffer, label="Word") |> ignore
  ui.button(sc, page, 32UL, () => "Locked", () => (), enabled=() => false)
  |> ignore
  ui.text(sc, page, () => if on.get() { "On" } else { "Off" }, size=12.0, color=p => {
    p.text_muted
  })
  |> ignore
}

///|
test "checkbox, clear, keys and focus read back" {
  let app = @testkit.open(steps_view)
  assert_false(app.checked(Role(CheckBox, "Agree")))
  app.press(Role(CheckBox, "Agree"))
  assert_true(app.checked(Role(CheckBox, "Agree")))
  assert_eq(app.text_of(Text("On")), "On")
  app.clear(Role(TextField, "Word"))
  assert_eq(app.value_of(Role(TextField, "Word")), "")
  app.type_text("hi")
  assert_eq(app.value_of(Role(TextField, "Word")), "hi")
  app.key("Backspace")
  assert_eq(app.value_of(Role(TextField, "Word")), "h")
  app.focus(Role(TextField, "Word"))
  assert_true(app.focused(Role(TextField, "Word")))
  assert_true(app.enabled(Role(Button, "Locked")) == false)
  app.close()
}

///|
test "pressing a disabled control fails the step" {
  let app = @testkit.open(steps_view)
  let mut message = ""
  app.press(Role(Button, "Locked")) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("disabled"))
  app.close()
}

///|
test "hover, right press, drag, wheel, tab, resize and dark settle" {
  let app = @testkit.open(steps_view)
  app.hover(Role(Button, "Locked"))
  app.press_right(Role(CheckBox, "Agree"))
  app.drag(Role(CheckBox, "Agree"), Role(Button, "Locked"))
  app.wheel(Text("Off"), dy=40.0)
  app.tab()
  app.resize(320.0, 480.0)
  app.set_dark(true)
  let b = app.bounds(Role(Button, "Locked"))
  assert_true(b.w > 0.0 && b.h > 0.0)
  app.close()
}

///|
test "an unknown key and a dialog answer without a dialog fail" {
  let app = @testkit.open(steps_view)
  let mut key_message = ""
  app.key("Frobnicate") catch {
    e => key_message = "\{e}"
  }
  assert_true(key_message.contains("unknown key"))
  let mut dialog_message = ""
  app.answer_dialog(["/tmp/x.txt"]) catch {
    e => dialog_message = "\{e}"
  }
  assert_true(dialog_message.contains("no file dialog"))
  assert_eq(app.dialog_requests().length(), 0)
  app.drop_files(["/tmp/dropped.txt"])
  app.close()
}
