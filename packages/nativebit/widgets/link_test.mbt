///|
test "link opens on Space, Return and click and becomes inert when disabled" {
  let f = fx()
  let enabled = f.scope.signal(true)
  let mut opens = 0
  let link = f.ui.link(
    f.scope,
    f.root,
    10UL,
    () => "Guide",
    () => opens = opens + 1,
    enabled=() => enabled.get(),
  )
  let next = f.ui.button(f.scope, f.root, 11UL, () => "Next", () => ())
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(link))
  f.step_key(@engine.vk_space)
  assert_eq(opens, 1)
  f.step_key(@engine.vk_return)
  assert_eq(opens, 2)
  f.click(link)
  assert_eq(opens, 3)
  f.frame()
  let ax = ax_view(f.driver.encode_ax_packet_v6(1U).unwrap())
  assert_eq(ax.filter(r => r.role == 25U).map(r => r.label), ["Guide"])
  enabled.set(false)
  assert_false(
    has_any(f.ax_of(link).flags, ax_enabled | ax_press | ax_focusable),
  )
  f.click(link)
  assert_false(f.driver.push_ax_action(1, link.key()))
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(next))
  assert_eq(opens, 3)
}

///|
test "link and underline follow text width inside a stretching column" {
  let f = fx()
  let column = f.ui.surface(f.scope, f.root, key=10UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(400.0)),
    direction: Column,
    align_items: Stretch,
  })
  let label = f.scope.signal("Docs")
  f.ui.link(f.scope, column, 11UL, () => label.get(), () => ()) |> ignore
  let mut previous : Float = 0.0
  for text in ["Docs", "Documentation"] {
    label.set(text)
    f.frame()
    let width = f.key_rect(11UL).w
    assert_true(width > previous && width < f.key_rect(10UL).w)
    assert_eq(f.key_rect(part_key_of(11UL, 0x4C41424CUL)).w, width)
    assert_eq(f.key_rect(part_key_of(11UL, 0x4C494E45UL)).w, width)
    previous = width
  }
}
