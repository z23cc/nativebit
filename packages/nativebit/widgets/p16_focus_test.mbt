///|
test "a default popover inside a dialog takes Tab focus and restores its opener on Escape" {
  let f = layered_fx()
  let dialog_open = f.scope.signal(true)
  let open = f.scope.signal(false)
  assert_true(
    f.ui.dialog(
      f.scope,
      10UL,
      () => dialog_open.get(),
      "Actions",
      (s, panel) => {
        let opener = f.ui.button(s, panel, 11UL, () => "Open", () => {
          open.set(true)
        })
        f.ui.button(s, panel, 12UL, () => "Other", () => ()) |> ignore
        f.ui.popover(
          s,
          20UL,
          opener,
          () => open.get(),
          (sc, popup) => {
            f.ui.button(sc, popup, 21UL, () => "First", () => ()) |> ignore
            f.ui.button(sc, popup, 22UL, () => "Second", () => ()) |> ignore
          },
          _ => open.set(false),
        )
        |> ignore
      },
      _ => dialog_open.set(false),
    ),
  )
  f.frame()
  assert_true(f.on(11UL))
  f.step_key(@engine.vk_return)
  assert_true(f.scene().find_unique_by_key(21UL).is_present())
  assert_true(f.on(21UL), msg="Return did not focus the first popover action")
  f.step_key(@engine.vk_tab)
  assert_true(f.on(22UL))
  f.step_key(@engine.vk_escape)
  assert_false(open.peek())
  assert_true(dialog_open.peek() && f.on(11UL))
}

///|
test "an open combo refits its last active option on viewport shrink and expansion without input" {
  let f = layered_fx()
  let options = Array::makei(8, i => {
    @widgets.SelectOption::new(i.to_uint64() + 1UL, "Fruit \{i}")
  })
  let t = make_combo(f, options~, rows=8)
  fn resize(height : Float) -> Unit raise {
    assert_true(
      f.driver.frame(
        @engine.DeterministicMetricsShaper::new(),
        viewport_w=480.0,
        viewport_h=height,
      )
      is Staged(Accepted),
    )
    let m = t.model.peek()
    assert_true(m.open && f.on(combo_field))
    assert_eq(m.active, 7)
    assert_eq(t.labels(flags=ax_active), ["Fruit 7"])
    let row = f.key_rect(combo_slot(m.active - m.top))
    assert_true(
      row.h > 0.0 && row.y >= 0.0 && row.y + row.h <= height,
      msg="active row y=\{row.y}, h=\{row.h} outside viewport height \{height}",
    )
  }
  fn has_next() -> Bool raise {
    f.ax().any(n => n.role == 2U && n.label == "Next options")
  }
  t.open()
  for _ in 0..<7 {
    f.step_key(@engine.vk_down)
  }
  t.check_active(7, 0, "Fruit 7")
  assert_eq(t.labels().length(), 8)
  assert_false(has_next())
  resize(240.0)
  assert_true(has_next())
  assert_true(t.labels().length() < 8)
  assert_false(f.scene().find_unique_by_key(combo_slot(7)).is_present())
  resize(640.0)
  assert_eq(t.labels().length(), 8)
  assert_true(f.scene().find_unique_by_key(combo_slot(7)).is_present())
  assert_false(has_next())
}
