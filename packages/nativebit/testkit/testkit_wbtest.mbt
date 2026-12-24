///|
test "a spinner that never ends does not fail the next press" {
  let cancelled = Ref(false)
  let app = open((ui, sc, root) => {
    let page = ui.surface(sc, root, layout={
      ..@engine.LayoutStyle::default().with_w(Pct(100.0)).with_h(Pct(100.0)),
      direction: Column,
      pad_t: 12.0,
      pad_l: 12.0,
    })
    ui.button(sc, page, 40UL, () => "Cancel", () => cancelled.val = true)
    |> ignore
  })
  app.ui.spinner(app.scope, app.root, key=41UL, label="Working", motion=app.ext)
  |> ignore
  app.press(Role(Button, "Cancel"))
  assert_true(cancelled.val)
  app.close()
}
