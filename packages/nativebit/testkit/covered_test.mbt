///|
test "a button under an opaque cover fails as covered" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    ui.button(sc, page, 80UL, () => "Under", () => ()) |> ignore
    ui.button(sc, page, 82UL, () => "Shield", () => (), layout=base => {
      ..base,
      margin_t: -40.0,
    })
    |> ignore
  })
  let mut message = ""
  app.press(Role(Button, "Under")) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("covered by"), msg=message)
  app.press(Role(Button, "Shield"))
  app.close()
}

///|
test "a row scrolled out of a clipping list fails the step" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    let area = ui.scroll_area(sc, page, 90UL, height=80.0)
    let list = ui.surface(sc, area.viewport, layout={
      ..@engine.LayoutStyle::default(),
      direction: Column,
    })
    for i in 0..<12 {
      ui.button(sc, list, 100UL + i.to_uint64(), () => "Row \{i}", () => ())
      |> ignore
    }
  })
  let mut message = ""
  app.press(Role(Button, "Row 11")) catch {
    e => message = "\{e}"
  }
  assert_true(
    message.contains("covered by") || message.contains("scrolled out of view"),
    msg=message,
  )
  app.press(Role(Button, "Row 0"))
  app.close()
}

///|
test "clear empties a long text and one with emoji" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
      direction: Column,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    let long = @signal.TextBuffer::new(
      sc,
      initial="aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa",
    )
    ui.text_input(sc, page, 95UL, long, label="Long", width=120.0) |> ignore
    let emoji = @signal.TextBuffer::new(sc, initial="a😀b😀c")
    ui.text_input(sc, page, 96UL, emoji, label="Emoji", width=120.0) |> ignore
  })
  app.clear(Role(TextField, "Long"))
  assert_eq(app.value_of(Role(TextField, "Long")), "")
  app.clear(Role(TextField, "Emoji"))
  assert_eq(app.value_of(Role(TextField, "Emoji")), "")
  app.close()
}

///|
test "a button under a modal dialog cannot be pressed" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      align_items: Center,
      justify_content: Center,
    })
    ui.button(sc, page, 84UL, () => "Under", () => ()) |> ignore
    ui.dialog(
      sc,
      85UL,
      () => true,
      "Confirm",
      (s, panel) => ui.button(s, panel, 86UL, () => "OK", () => ()) |> ignore,
      _ => (),
    )
    |> ignore
  })
  let mut message = ""
  app.press(Role(Button, "Under")) catch {
    e => message = "\{e}"
  }
  assert_true(!message.is_empty(), msg="pressing under a modal must fail")
  app.press(Role(Button, "OK"))
  app.close()
}

///|
test "a covered field cannot be typed into" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
      direction: Column,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    let buffer = @signal.TextBuffer::new(sc)
    ui.text_input(sc, page, 97UL, buffer, label="F") |> ignore
    ui.button(sc, page, 98UL, () => "Shield", () => (), layout=base => {
      ..base,
      margin_t: -44.0,
    })
    |> ignore
  })
  let mut message = ""
  app.type_into(Role(TextField, "F"), "x") catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("covered by"), msg=message)
  assert_eq(app.value_of(Role(TextField, "F")), "")
  app.close()
}

///|
test "a disabled field cannot be cleared" {
  let app = @testkit.open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)),
      direction: Column,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    let buffer = @signal.TextBuffer::new(sc, initial="seed")
    ui.text_input(sc, page, 99UL, buffer, label="Locked", enabled=() => false)
    |> ignore
  })
  let mut message = ""
  app.clear(Role(TextField, "Locked")) catch {
    e => message = "\{e}"
  }
  assert_true(message.contains("is disabled"), msg=message)
  assert_eq(app.value_of(Role(TextField, "Locked")), "seed")
  app.close()
}
