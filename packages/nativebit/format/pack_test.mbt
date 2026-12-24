///|
test "imported calendars and editable field values use one locale" {
  for
    (l, n, d, next_n, next_d) in [
      (@es.locale, "12.345,5", "24/12/2026", "-23.456,75", "21/03/2027"),
      (
        @ar.locale, "١٢٬٣٤٥٫٥", "٢٤/١٢/٢٠٢٦", "\u061c-٢٣٬٤٥٦٫٧٥",
        "٢١/٠٣/٢٠٢٧",
      ),
    ] {
    let driver = @signal.SceneDriver::new(@signal.Graph::new())
    let root = driver
      .mount_root(
        1UL,
        layout=@engine.LayoutStyle::default()
          .with_w(Pt(480.0))
          .with_h(Pt(640.0)),
      )
      .unwrap()
    let scope = root.scope()
    fn frame() -> Unit {
      driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    }
    fn shown(text : String) -> Bool {
      driver.scene().collect_ax_scene_nodes().any(node => node.text == text)
    }
    let ui = @widgets.Ui::new(driver, scope).with_locale(() => l)
    let amount = scope.signal(12345.5)
    let date = scope.signal(@widgets.CalendarDate::new(2026, 12, 24).unwrap())
    let number = ui.number_input(
      scope,
      root,
      50UL,
      "Amount",
      () => amount.get(),
      v => amount.set(v),
    )
    let field = ui.date_input(scope, root, 51UL, "Date", () => date.get(), v => {
      date.set(v)
    })
    ui.calendar(scope, root, 52UL, "Day", () => Some(date.get()), _ => ())
    |> ignore
    frame()
    if l.language == "es" {
      assert_true(shown("diciembre de 2026"))
    }
    assert_true(shown(n))
    assert_true(shown(d))
    for (node, text) in [(number, next_n), (field, next_d)] {
      assert_true(driver.focus_id(node.id()))
      frame()
      driver.push_key(@signal.KeyInput::chord(driver.primary_mod(), 'a'))
      |> ignore
      driver.push_key(@signal.KeyInput::text(text)) |> ignore
      frame()
      driver.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
      frame()
    }
    assert_eq(amount.get(), -23456.75)
    assert_eq(date.get().iso(), "2027-03-21")
    assert_true(shown(next_d))
  }
}
