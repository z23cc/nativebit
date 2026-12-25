///|
test "compare helpers clamp, mirror and step" {
  assert_eq(@widgets.compare_clamp(0.25), 0.25)
  assert_eq(@widgets.compare_clamp(-1.0), 0.0)
  assert_eq(@widgets.compare_clamp(2.0), 1.0)
  assert_eq(@widgets.compare_clamp(0.0 / 0.0), 0.5)
  assert_eq(@widgets.compare_divider_x(0.25, 200.0, rtl=false), 50.0)
  assert_eq(@widgets.compare_divider_x(0.25, 200.0, rtl=true), 150.0)
  assert_eq(@widgets.compare_position_at(50.0, 200.0, rtl=false), 0.25)
  assert_eq(@widgets.compare_position_at(50.0, 200.0, rtl=true), 0.75)
  assert_eq(@widgets.compare_position_at(50.0, 0.0, rtl=false), 0.5)
  assert_eq(@widgets.compare_step(0.5, 1), 0.51)
  assert_eq(@widgets.compare_step(0.5, -1, page=true), 0.4)
  assert_eq(@widgets.compare_step(0.99, 5), 1.0)
}

///|
test "compare view divider steps by keyboard and reports a slider" {
  let f = fx()
  let pos = f.scope.signal(0.5)
  let view = f.ui.compare_view(
    f.scope,
    f.root,
    78001UL,
    (s, n) => {
      f.ui.surface(
        s,
        n,
        layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
        paint=p => { ..@engine.PaintStyle::default(), bg: p.accent, },
      )
      |> ignore
    },
    (s, n) => {
      f.ui.surface(
        s,
        n,
        layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
        paint=p => { ..@engine.PaintStyle::default(), bg: p.text_muted, },
      )
      |> ignore
    },
    () => pos.get(),
    v => pos.set(v),
    label="Before and after",
    layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(80.0)),
  )
  f.frame()
  let handle_key = @widgets.part_key(78001UL, 0x48444C45UL)
  let ax = f.ax_by_key(handle_key)
  assert_eq(ax.label, "Before and after")
  assert_eq(ax.value, "50%")
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(handle_key)))
  f.frame()
  f.frame()
  f.step_key(@engine.vk_right)
  assert_eq(pos.get(), 0.51)
  f.step_key(@engine.vk_page_down)
  assert_eq(pos.get(), 0.41)
  ignore(view)
}
