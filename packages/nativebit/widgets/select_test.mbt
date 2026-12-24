///|
let zones : Array[@widgets.SelectOption] = [
  @widgets.SelectOption::new(31UL, "London"),
  @widgets.SelectOption::new(32UL, "Paris", disabled=true),
  @widgets.SelectOption::new(33UL, "Tokyo"),
  @widgets.SelectOption::new(34UL, "Sydney"),
]

///|
fn make_select(
  f : Fx,
  selected : @signal.Signal[UInt64],
  model : @signal.Signal[@widgets.SelectModel],
  options~ : Array[@widgets.SelectOption] = zones,
  enabled~ : () -> Bool = () => true,
  rows~ : Int32 = 8,
) -> @signal.NodeHandle {
  f.ui.select(
    f.scope,
    f.root,
    30UL,
    "Time zone",
    options,
    () => selected.get(),
    k => selected.set(k),
    model,
    placeholder="Choose",
    enabled~,
    visible_rows=rows,
  )
}

///|
fn opt_key(i : UInt64) -> UInt64 {
  @widgets.part_key(30UL, i + 0x4F5054UL)
}

///|
test "select_update opens on the selection or the first enabled option and skips disabled ones" {
  let model = @widgets.SelectModel::closed()
  let (open, out) = @widgets.select_update(model, Open, zones, 33UL)
  assert_eq(out, Idle)
  assert_eq((open.open, open.active), (true, 2))
  let (first, _) = @widgets.select_update(model, Open, zones, 99UL)
  assert_eq(first.active, 0)
  let (down, _) = @widgets.select_update(first, Step(1), zones, 99UL)
  assert_eq(down.active, 2)
  let (up, _) = @widgets.select_update(down, Step(-1), zones, 99UL)
  assert_eq(up.active, 0)
  let (end, _) = @widgets.select_update(up, Edge(true), zones, 99UL)
  assert_eq(end.active, 3)
  let (picked, outcome) = @widgets.select_update(end, Confirm, zones, 99UL)
  assert_eq(outcome, Picked(34UL))
  assert_false(picked.open)
  let (same, none) = @widgets.select_update(model, Close, zones, 99UL)
  assert_eq((same, none), (model, Idle))
  let (stale, _) = @widgets.select_update(
    { open: true, active: 1, top: 0, },
    Confirm,
    zones,
    99UL,
  )
  assert_true(stale.open)
}

///|
test "select_update pages whole windows and keeps a visible active option" {
  let options = Array::makei(10, i => {
    @widgets.SelectOption::new((i + 1).to_uint64(), "Option \{i}")
  })
  let model : @widgets.SelectModel = { open: true, active: 1, top: 0, }
  let (next, _) = @widgets.select_update(
    model,
    Page(1),
    options,
    0UL,
    visible_rows=4,
  )
  assert_eq((next.top, next.active), (4, 4))
  let (last, _) = @widgets.select_update(
    next,
    Page(5),
    options,
    0UL,
    visible_rows=4,
  )
  assert_eq(last.top, 6)
  let (back, _) = @widgets.select_update(
    last,
    Page(-1),
    options,
    0UL,
    visible_rows=4,
  )
  assert_eq(back.top, 2)
}

///|
test "select toggles on trigger clicks and keeps the focus on the trigger" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  f.frame()
  f.click(trigger)
  assert_true(model.get().open)
  assert_true(f.is_focused(trigger))
  f.frame()
  assert_true(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(33UL))))
  f.click(trigger)
  assert_false(model.get().open)
  f.frame()
  assert_false(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(33UL))))
}

///|
test "select keys step, confirm and escape, and a closed select leaves Escape to its ancestor" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  let mut escapes = 0
  assert_true(
    f.driver.on_keys(f.root, () => {
      [(@engine.chord_key(0U, @engine.vk_escape), () => escapes = escapes + 1)]
    }),
  )
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(trigger))
  assert_eq(f.press(@engine.vk_escape), L3)
  assert_eq(escapes, 1)
  assert_eq(f.press(@engine.vk_down), L3)
  assert_true(model.get().open)
  assert_eq(model.get().active, 0)
  f.frame()
  assert_eq(f.press(@engine.vk_down), L3)
  assert_eq(model.get().active, 2)
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq(selected.get(), 33UL)
  assert_false(model.get().open)
  assert_eq(f.press(@engine.vk_down), L3)
  assert_true(model.get().open)
  f.frame()
  assert_eq(f.press(@engine.vk_escape), L3)
  assert_false(model.get().open)
  assert_eq(escapes, 1)
  assert_true(f.is_focused(trigger))
}

///|
test "clicking an option picks it, closes the list and leaves the focus on the trigger" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  f.frame()
  f.click(trigger)
  f.frame()
  f.click_key(opt_key(32UL))
  assert_eq(selected.get(), 31UL)
  assert_true(model.get().open)
  f.click_key(opt_key(34UL))
  assert_eq(selected.get(), 34UL)
  assert_false(model.get().open)
  assert_true(f.is_focused(trigger))
}

///|
test "a long select pages through every enabled option by pointer" {
  let f = fx()
  let options = Array::makei(7, i => {
    @widgets.SelectOption::new((i + 1).to_uint64() + 100UL, "Zone \{i}")
  })
  let selected = f.scope.signal(0UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model, options~, rows=3)
  f.frame()
  f.click(trigger)
  f.frame()
  assert_true(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(101UL))))
  assert_false(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(104UL))))
  f.click_key(@widgets.part_key(30UL, 0x5047444EUL))
  f.frame()
  assert_eq(model.get().top, 3)
  assert_false(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(101UL))))
  assert_true(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(104UL))))
  f.click_key(@widgets.part_key(30UL, 0x5047444EUL))
  f.frame()
  assert_eq(model.get().top, 4)
  f.click_key(opt_key(107UL))
  assert_eq(selected.get(), 107UL)
}

///|
test "a disabled select has no focus and no click, and shows no list" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal({ ..@widgets.SelectModel::closed(), open: true, })
  let off = f.scope.signal(false)
  let trigger = make_select(f, selected, model, enabled=() => off.get())
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  f.click(trigger)
  assert_true(model.get().open)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(after))
  assert_false(f.scene().is_valid(f.scene().find_unique_by_key(opt_key(31UL))))
  assert_false(has(f.ax_of(trigger).flags, ax_enabled))
}

///|
test "select publishes a combo box, its value, its expanded flag and a list box that points at it" {
  let f = fx()
  let selected = f.scope.signal(33UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  let closed = f.ax_of(trigger)
  assert_eq(closed.role, 18U)
  assert_eq(closed.label, "Time zone")
  assert_eq(closed.value, "Tokyo")
  assert_false(has(closed.flags, ax_expanded))
  assert_true(has(closed.flags, ax_enabled | ax_press | ax_focusable))
  assert_eq(f.ax().filter(r => r.role == 19U).length(), 0)
  f.click(trigger)
  let recs = f.ax()
  let open = recs.filter(r => r.role == 18U)[0]
  assert_true(has(open.flags, ax_expanded))
  let list = recs.filter(r => r.role == 19U)
  assert_eq(list.length(), 1)
  assert_eq(list[0].label, "Time zone")
  assert_eq(recs[list[0].row_index].packed, open.packed)
  let options = recs.filter(r => r.role == 20U)
  assert_eq(options.map(o => o.label), ["London", "Paris", "Tokyo", "Sydney"])
  assert_eq(options.map(o => has(o.flags, ax_selected)), [
    false, false, true, false,
  ])
  assert_eq(options.map(o => has(o.flags, ax_active)), [
    false, false, true, false,
  ])
  assert_false(has_any(options[1].flags, ax_enabled | ax_press))
  assert_true(has(options[0].flags, ax_enabled | ax_press))
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(1, trigger.key()))
  assert_false(model.get().open)
}

///|
test "AX expand and collapse set the state they name and repeat harmlessly" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  f.frame()
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(5, trigger.key()))
  assert_false(model.get().open)
  assert_true(f.driver.push_ax_action(4, trigger.key()))
  assert_true(model.get().open)
  f.frame()
  assert_true(f.driver.push_ax_action(4, trigger.key()))
  assert_true(model.get().open)
  f.frame()
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(5, trigger.key()))
  assert_false(model.get().open)
  f.frame()
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(5, trigger.key()))
  assert_false(model.get().open)
}

///|
test "an AX press that opens the list focuses the trigger first" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  f.frame()
  assert_false(f.is_focused(trigger))
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(1, trigger.key()))
  assert_true(model.get().open)
  assert_true(f.is_focused(trigger))
}

///|
test "Space confirms the active option of an open select" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  assert_true(f.is_focused(trigger))
  f.press(@engine.vk_down) |> ignore
  f.frame()
  f.press(@engine.vk_down) |> ignore
  assert_eq(model.get().active, 2)
  f.press(@engine.vk_space) |> ignore
  assert_eq(selected.get(), 33UL)
  assert_false(model.get().open)
  assert_true(f.is_focused(trigger))
}

///|
test "Tab, Shift+Tab and Ctrl+Tab close an open select" {
  let combos : Array[UInt32] = [0U, @engine.mod_shift, @engine.mod_ctrl]
  for mods in combos {
    let f = fx()
    let selected = f.scope.signal(31UL)
    let model = f.scope.signal(@widgets.SelectModel::closed())
    let trigger = make_select(f, selected, model)
    f.ui.button(f.scope, f.root, 77UL, () => "next", () => (), layout=l => l)
    |> ignore
    f.frame()
    f.click(trigger)
    f.frame()
    assert_true(model.get().open)
    f.press(@engine.vk_tab, mods~) |> ignore
    assert_false(model.get().open, msg="mods \{mods}")
    assert_eq(selected.get(), 31UL)
    f.frame()
    assert_false(
      f.scene().is_valid(f.scene().find_unique_by_key(opt_key(33UL))),
    )
  }
}

///|
test "a press outside closes an open select without picking" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model)
  f.frame()
  f.click(trigger)
  f.frame()
  assert_true(model.get().open)
  f.driver.push_pointer(400.0, 600.0, Down)
  f.driver.push_pointer(400.0, 600.0, Up)
  assert_false(model.get().open)
  assert_eq(selected.get(), 31UL)
}

///|
test "a list opened by AX Press or Expand closes when Tab moves focus away" {
  for kind in [1, 4] {
    let f = fx()
    let model = f.scope.signal(@widgets.SelectModel::closed())
    let trigger = make_select(f, f.scope.signal(31UL), model)
    let after = f.ui.button(f.scope, f.root, 67UL, () => "After", () => ())
    f.ax() |> ignore
    assert_true(f.driver.push_ax_action(kind, trigger.key()))
    f.frame()
    assert_true(f.is_focused(trigger) && model.peek().open)
    f.press(@engine.vk_tab) |> ignore
    f.frame()
    assert_true(f.is_focused(after))
    assert_false(model.peek().open)
  }
}

///|
test "an open list takes the outside press that closes it" {
  let f = fx()
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, f.scope.signal(31UL), model)
  let mut hits = 0
  let after = f.ui.button(f.scope, f.root, 67UL, () => "After", () => hits += 1)
  f.frame()
  f.click(trigger)
  f.frame()
  assert_true(model.peek().open)
  f.click(after)
  f.frame()
  assert_false(model.peek().open)
  assert_eq(hits, 0)
  assert_true(f.is_focused(trigger))
  // Closed, the same press reaches the button.
  f.click(after)
  assert_eq(hits, 1)
}

///|
test "Tab closes a list opened by AX when the select is the only stop" {
  for kind in [1, 4] {
    let f = fx()
    let model = f.scope.signal(@widgets.SelectModel::closed())
    let trigger = make_select(f, f.scope.signal(31UL), model)
    f.ax() |> ignore
    assert_true(f.driver.push_ax_action(kind, trigger.key()))
    f.frame()
    assert_true(f.is_focused(trigger) && model.peek().open)
    // Tab finds no other stop: focus wraps back to the trigger, which still counts as leaving.
    assert_true(f.press(@engine.vk_tab) is L4)
    f.frame()
    assert_true(f.is_focused(trigger))
    assert_false(model.peek().open)
  }
}

///|
fn select_window_cost(size : Int32) -> Int32 raise {
  let f = fx()
  let options = Array::makei(size, i => {
    @widgets.SelectOption::new(
      (i + 100).to_uint64(),
      "Zone \{i}",
      disabled=i == 4,
    )
  })
  let selected = f.scope.signal(100UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let trigger = make_select(f, selected, model, options~, rows=4)
  f.frame()
  let baseline = f.scope.graph().live_subscriptions()
  f.click(trigger)
  f.frame()
  let mounted = f.scope.graph().live_subscriptions()
  let retained = f.scene().find_unique_by_key(opt_key(103UL))
  assert_true(f.scene().is_valid(retained))
  for _ in 0..<4 {
    f.step_key(@engine.vk_down)
  }
  assert_eq((model.peek().active, model.peek().top), (5, 2))
  assert_eq(f.scene().find_unique_by_key(opt_key(103UL)), retained)
  f.step_key(@engine.vk_end)
  assert_eq(model.peek().active, size - 1)
  assert_eq(f.ax().filter(r => r.role == 20U).length(), 4)
  assert_false(f.scene().is_valid(retained))
  assert_eq(f.scope.graph().live_subscriptions(), mounted)
  f.step_key(@engine.vk_return)
  assert_eq(selected.peek(), (size + 99).to_uint64())
  assert_eq(f.scope.graph().live_subscriptions(), baseline)
  assert_true(f.is_focused(trigger))
  mounted - baseline
}

///|
test "Select subscriptions follow the viewport, keep overlapping rows and release on close" {
  let small = select_window_cost(100)
  assert_true(small > 0)
  assert_eq(select_window_cost(10000), small)
}

///|
test "Select pages only while open and skips disabled rows when entering a page" {
  let f = fx()
  let selected = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let options = [zones[0], zones[3], zones[1], zones[2]]
  let trigger = make_select(f, selected, model, options~, rows=2)
  let mut ancestor = 0
  f.driver.on_keys(f.root, () => {
    [(@engine.chord_key(0U, @engine.vk_page_down), () => ancestor += 1)]
  })
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_page_down)
  assert_eq(ancestor, 1)
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_page_down)
  assert_eq((model.peek().top, model.peek().active), (2, 3))
  assert_eq(ancestor, 1)
  assert_eq(selected.peek(), 31UL)
  assert_true(f.is_focused(trigger))
  f.step_key(@engine.vk_page_up)
  assert_eq((model.peek().top, model.peek().active), (0, 1))
  f.step_key(@engine.vk_return)
  assert_eq(selected.peek(), 34UL)
}

///|
test "type ahead previews only while open" {
  let f = fx()
  let sel = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  make_select(f, sel, model, rows=2) |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  f.type_char('s')
  assert_eq(sel.get(), 31UL)
  f.step_key(@engine.vk_space)
  f.type_char('s')
  assert_eq((model.get().active, model.get().top), (3, 2))
  f.type_char('p')
  assert_eq(model.get().active, 3)
  f.step_key(@engine.vk_return)
  assert_eq(sel.get(), 34UL)
}

///|
test "type ahead uses the typed string rather than the key code" {
  let f = fx()
  let sel = f.scope.signal(31UL)
  let model = f.scope.signal(@widgets.SelectModel::closed())
  make_select(f, sel, model, options=[
    @widgets.SelectOption::new(31UL, "abc"),
    @widgets.SelectOption::new(32UL, "あさ"),
    @widgets.SelectOption::new(33UL, "あめ"),
  ])
  |> ignore
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_space)
  f.driver.push_key(@signal.KeyInput::key(0U, chars="あ")) |> ignore
  f.driver.push_key(@signal.KeyInput::key(0U, chars="め")) |> ignore
  assert_eq(model.get().active, 2)
  assert_eq(sel.get(), 31UL)
  f.step_key(@engine.vk_return)
  assert_eq(sel.get(), 33UL)
}
