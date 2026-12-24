///|
fn make_tabs(
  f : Fx,
  selected : @signal.Signal[UInt64],
  vertical~ : Bool = false,
  enabled~ : () -> Bool = () => true,
) -> @signal.NodeHandle {
  f.ui.tabs(
    f.scope,
    f.root,
    10UL,
    "Sections",
    [
      @widgets.Choice::new(101UL, "Basics"),
      @widgets.Choice::new(102UL, "Choices"),
      @widgets.Choice::new(103UL, "History", disabled=true),
      @widgets.Choice::new(104UL, "Schedule"),
    ],
    () => selected.get(),
    k => selected.set(k),
    vertical~,
    enabled~,
  )
}

///|
test "tabs rove horizontally, select as focus moves and skip the disabled tab" {
  let f = fx()
  let selected = f.scope.signal(101UL)
  make_tabs(f, selected) |> ignore
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(101UL))
  assert_eq(f.press(@engine.vk_right), L2_5)
  assert_true(f.on(102UL))
  assert_eq(selected.get(), 102UL)
  assert_eq(f.press(@engine.vk_right), L2_5)
  assert_true(f.on(104UL))
  assert_eq(selected.get(), 104UL)
  assert_eq(f.press(@engine.vk_home), L2_5)
  assert_true(f.on(101UL))
  assert_eq(f.press(@engine.vk_end), L2_5)
  assert_true(f.on(104UL))
  // The strip is horizontal: Down does not move between tabs.
  assert_eq(f.press(@engine.vk_down), Unhandled)
  assert_true(f.on(104UL))
}

///|
test "tabs activate by pointer and reject a click on the disabled tab" {
  let f = fx()
  let selected = f.scope.signal(101UL)
  make_tabs(f, selected) |> ignore
  f.frame()
  f.click_key(104UL)
  assert_eq(selected.get(), 104UL)
  f.click_key(103UL)
  assert_eq(selected.get(), 104UL)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(104UL))
}

///|
test "disabled tabs reject focus and clicks" {
  let f = fx()
  let selected = f.scope.signal(101UL)
  let off = f.scope.signal(false)
  make_tabs(f, selected, enabled=() => off.get()) |> ignore
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  f.click_key(104UL)
  assert_eq(selected.get(), 101UL)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(after))
}

///|
test "tabs publish tab list, selected tab and the panel that points at it" {
  let f = fx()
  let selected = f.scope.signal(102UL)
  let panel = make_tabs(f, selected)
  f.frame()
  let recs = f.ax()
  let list = recs.filter(r => r.role == 15U)
  assert_eq(list.length(), 1)
  assert_eq(list[0].label, "Sections")
  let tabs = recs.filter(r => r.role == 16U)
  assert_eq(tabs.map(t => t.label), ["Basics", "Choices", "History", "Schedule"])
  assert_eq(tabs.map(t => has(t.flags, ax_selected)), [
    false, true, false, false,
  ])
  assert_true(has(tabs[1].flags, ax_enabled | ax_press | ax_focusable))
  assert_false(has_any(tabs[2].flags, ax_enabled | ax_press))
  let p = f.ax_of(panel)
  assert_eq(p.role, 17U)
  assert_eq(p.label, "Choices")
  assert_eq(recs[p.row_index].packed, tabs[1].packed)
  selected.set(0UL)
  let none = f.ax_of(panel)
  assert_eq(none.row_index, -1)
  assert_eq(none.label, "")
}

///|
test "vertical tabs skip disabled rows" {
  let f = fx()
  let selected = f.scope.signal(102UL)
  make_tabs(f, selected, vertical=true) |> ignore
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  for
    (key, value) in [
      (@engine.vk_down, 104UL),
      (@engine.vk_up, 102UL),
      (@engine.vk_home, 101UL),
      (@engine.vk_end, 104UL),
    ] {
    assert_eq(f.press(key), L2_5)
    assert_eq(selected.get(), value)
    assert_true(f.on(value))
  }
}
