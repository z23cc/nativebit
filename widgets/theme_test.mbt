///|
test "a hot swap repaints every control without a layout pass, a rebuilt node, or a lost IME or scroll" {
  let f = fx(h=900.0)
  let checked = f.scope.signal(true)
  let selected = f.scope.signal(102UL)
  let radio = f.scope.signal(23UL)
  let value = f.scope.signal((0.4 : Float))
  let active = f.scope.signal(0)
  let chosen = f.scope.signal(0)
  let zone = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let buf = @signal.TextBuffer::new(f.scope, initial="Ada")
  f.ui.button(f.scope, f.root, 2UL, () => "Add", () => (), primary=true)
  |> ignore
  f.ui.checkbox(f.scope, f.root, 3UL, "Email", () => checked.get(), () => ())
  |> ignore
  f.ui.toggle_switch(f.scope, f.root, 4UL, "Alerts", () => checked.get(), () => {
    ()
  })
  |> ignore
  f.ui.radio_group(
    f.scope,
    f.root,
    20UL,
    "Delivery",
    [@widgets.Choice::new(22UL, "Hourly"), @widgets.Choice::new(23UL, "Daily")],
    () => radio.get(),
    _ => (),
  )
  |> ignore
  f.ui.tabs(
    f.scope,
    f.root,
    10UL,
    "Sections",
    [
      @widgets.Choice::new(101UL, "Basics"),
      @widgets.Choice::new(102UL, "Choices"),
    ],
    () => selected.get(),
    _ => (),
  )
  |> ignore
  f.ui.progress(f.scope, f.root, 6UL, "Upload", () => value.get()) |> ignore
  f.ui.select(
    f.scope,
    f.root,
    30UL,
    "Time zone",
    zones,
    () => zone.get(),
    _ => (),
    model,
  )
  |> ignore
  let field = f.ui.text_input(f.scope, f.root, 5UL, buf, label="Name")
  let list = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => 400,
    viewport_h=120.0,
    active~,
    selected=chosen,
    (_, _, _, _) => (),
  )
  f.frame()
  assert_true(list.reveal_row(300))
  f.frame()
  f.click(field)
  assert_true(f.driver.push_ime_marked("ni", session=f.driver.ime_session()))
  f.frame()
  let nodes = f.scene().live_node_count()
  let layouts = f.driver.layout_runs()
  let session = f.driver.ime_session()
  let styles = f.scene().style_table_live_count()
  let subs = f.scope.graph().live_subscriptions()
  let scopes = f.scope.graph().live_scopes()
  let scroll = f.scene().scroll_offset_d(list.id())
  let focus = f.focused()
  let light_digest = f.driver.staged_packet_digest()
  assert_true(scroll is Some((_, y)) && y > 0.0)
  f.driver.take_actions() |> ignore
  for i in 0..<100 {
    f.ui.set_palette(
      if i % 2 == 0 {
        @widgets.Palette::dark()
      } else {
        @widgets.Palette::light()
      },
    )
    f.frame()
  }
  f.ui.set_palette(@widgets.Palette::dark())
  f.frame()
  assert_true(f.driver.staged_packet_digest() != light_digest)
  assert_eq(f.driver.layout_runs(), layouts)
  assert_eq(f.scene().live_node_count(), nodes)
  assert_eq(f.scene().style_table_live_count(), styles)
  assert_eq(f.scope.graph().live_subscriptions(), subs)
  assert_eq(f.scope.graph().live_scopes(), scopes)
  assert_eq(f.driver.ime_session(), session)
  assert_true(buf.is_composing())
  assert_eq(buf.discard_requests(), 0)
  assert_eq(f.driver.take_actions(), [])
  assert_eq(f.scene().scroll_offset_d(list.id()), scroll)
  assert_eq(f.focused(), focus)
}

///|
test "a metrics change is a layout change and the palette is not" {
  let f = fx()
  f.ui.button(f.scope, f.root, 2UL, () => "Add", () => ()) |> ignore
  f.frame()
  let layouts = f.driver.layout_runs()
  f.ui.set_palette(@widgets.Palette::dark())
  f.frame()
  assert_eq(f.driver.layout_runs(), layouts)
  f.ui.set_metrics(@widgets.Metrics::compact())
  f.frame()
  assert_true(f.driver.layout_runs() > layouts)
}
