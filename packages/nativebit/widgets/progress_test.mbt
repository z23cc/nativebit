///|
test "progress clamps its ratio and exposes one passive progress bar with a whole percent" {
  let f = fx()
  let v = f.scope.signal((0.426 : Float))
  let bar = f.ui.progress(f.scope, f.root, 2UL, "Upload", () => v.get())
  let fill = f.scene().find_unique_by_key(@widgets.part_key(2UL, 0x46494C4CUL))
  f.frame()
  let rec = f.ax_of(bar)
  assert_eq((rec.role, rec.row_index), (29U, 4260))
  assert_eq((rec.label, rec.value), ("Upload", "43%"))
  assert_eq(rec.flags, ax_enabled | 16U)
  assert_eq(f.ax().length(), 2)
  let full = f.scene().abs_rect(bar.id()).unwrap().w
  let w = f.scene().abs_rect(fill).unwrap().w
  assert_true((w - full * 0.426).abs() < 0.5)
  v.set(2.0)
  f.frame()
  assert_eq(f.ax_of(bar).value, "100%")
  v.set(-1.0)
  f.frame()
  assert_eq(f.ax_of(bar).value, "0%")
  v.set((0.0 : Float) / (0.0 : Float))
  f.frame()
  assert_eq(f.ax_of(bar).value, "0%")
}

///|
test "bar and circle clear stale percentages and stop moving when known" {
  let f = fx()
  let motion = @signal.WorkbenchExt::new(f.driver, host_caps=24U)
  assert_true(motion.install())
  let unknown = f.scope.signal(true)
  let indeterminate = () => unknown.get()
  let v = f.scope.signal((0.426 : Float))
  f.ui.progress(
    f.scope,
    f.root,
    2UL,
    "Upload",
    () => v.get(),
    indeterminate~,
    motion~,
  )
  |> ignore
  f.ui.progress_circle(
    f.scope,
    f.root,
    3UL,
    "Download",
    () => v.get(),
    indeterminate~,
    motion~,
    text=() => "…",
  )
  |> ignore
  for i in 0..<3 {
    unknown.set(i != 1)
    assert_true(skeleton_frame(f, caps=24U).length() > 0)
    assert_eq(f.driver.ext_needs_frame(), i != 1)
    let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
    for rec in [ax[1], ax[2]] {
      assert_eq(rec.role, 29U)
      assert_eq(rec.row_index, if i == 1 { 4260 } else { -1 })
      assert_eq(rec.value, if i == 1 { "43%" } else { "" })
    }
    assert_eq(ax.length(), 3)
  }
  motion.set_reduced_motion(true)
  skeleton_frame(f, caps=24U) |> ignore
  assert_false(f.driver.ext_needs_frame())
  unknown.set(false)
  v.set((1 : Float) / 0)
  skeleton_frame(f, caps=24U) |> ignore
  assert_eq(ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())[2].value, "100%")
  v.set((0 : Float) / 0)
  skeleton_frame(f, caps=24U) |> ignore
  assert_eq(ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())[2].value, "0%")
}

///|
test "a static spinner has a visible border, safe size and optional name" {
  let f = fx()
  assert_true(@signal.WorkbenchExt::new(f.driver, host_caps=24U).install())
  let named = f.ui.spinner(
    f.scope,
    f.root,
    key=2UL,
    label="Loading",
    size_pt=32,
  )
  for size in [(0 : Float) / 0, (1 : Float) / 0, -1] {
    f.ui.spinner(f.scope, f.root, size_pt=size) |> ignore
  }
  let entries = skeleton_frame(f, caps=24U)
  assert_eq(entries.length(), 4)
  assert_true(entries[0] is FillBorder(_, _, _))
  assert_false(f.driver.ext_needs_frame())
  assert_eq(f.scene().abs_rect(named.id()).unwrap().w, 32)
  let ax = ax_view(f.driver.encode_ax_packet_v7(1U).unwrap())
  assert_eq(ax.length(), 2)
  let rec = ax[1]
  assert_eq((rec.role, rec.label, rec.row_index), (29U, "Loading", -1))
}

///|
test "busy action stays focused at the same width and rejects all presses" {
  let f = fx()
  let active = f.scope.signal(false)
  let enabled = f.scope.signal(true)
  let mut n = 0
  let row = f.ui.row(f.scope, f.root)
  let b = f.ui.busy_button(
    f.scope,
    row,
    2UL,
    () => "Save",
    () => active.get(),
    () => {
      n += 1
      active.set(true)
    },
    enabled=() => enabled.get(),
    busy_text="Saving",
  )
  f.frame()
  let width = f.scene().abs_rect(b.id()).unwrap().w
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_return) |> ignore
  f.frame()
  assert_true(f.is_focused(b))
  assert_eq(f.scene().abs_rect(b.id()).unwrap().w, width)
  assert_eq(f.ax_of(b).label, "Save, Saving")
  f.press(@engine.vk_space) |> ignore
  f.press(@engine.vk_return) |> ignore
  f.click(b)
  f.driver.push_ax_action(1, b.key()) |> ignore
  assert_eq(n, 1)
  active.set(false)
  f.frame()
  assert_eq(f.ax_of(b).label, "Save")
  enabled.set(false)
  f.frame()
  assert_false(has(f.ax_of(b).flags, ax_press))
  f.click(b)
  assert_eq(n, 1)
}

///|
test "a progress bar spans a fixed-width row" {
  let f = fx()
  let row = f.ui.surface(f.scope, f.root, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(180)),
    direction: Row,
  })
  let bar = f.ui.progress(f.scope, row, 2UL, "Upload", () => 0.5)
  f.frame()
  assert_eq(f.scene().abs_rect(bar.id()).unwrap().w, 180)
}

///|
test "progress stretches to an auto-sized card's inner width" {
  let f = fx()
  let card = f.ui.card(f.scope, f.root, body => {
    f.ui.progress(f.scope, body, 2UL, "Upload", () => 0.5, layout=s => {
      s.with_w(Auto)
    })
    |> ignore
  })
  f.frame()
  let width = f.scene().abs_rect(card.id()).unwrap().w
  let inner = width - 2 * (1 + f.ui.metrics.get().space(Lg))
  let bar = f.scene().find_unique_by_key(2UL)
  assert_true(inner > 0)
  assert_eq(f.scene().abs_rect(bar).unwrap().w, inner)
}

///|
test "busy spinner uses the solid button label color, including danger and disabled" {
  for palette in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    for tone in [@widgets.Tone::Accent, Danger] {
      let f = fx()
      assert_true(@signal.WorkbenchExt::new(f.driver, host_caps=24U).install())
      f.ui.set_palette(palette)
      let enabled = f.scope.signal(true)
      let b = f.ui.busy_button(
        f.scope,
        f.root,
        2UL,
        () => "Save",
        () => true,
        () => (),
        enabled=() => enabled.get(),
        variant=Solid,
        tone~,
        focusable=false,
        layout=s => s.with_w(Pt(160)),
      )
      for disabled in [false, true] {
        enabled.set(!disabled)
        guard skeleton_frame(f, caps=24U) is [FillBorder(_, _, stops)] else {
          fail("expected a spinner border")
        }
        let style = palette.control_style(Solid, disabled~, tone~)
        assert_eq(stops[2].1, style.foreground)
        assert_true(stops[0].1 != style.foreground)
        assert_true(Some(stops[0].1) != style.background)
        assert_eq(f.scene().abs_rect(b.id()).unwrap().w, 160)
      }
    }
  }
}
