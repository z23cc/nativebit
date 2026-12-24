///|
test "checkbox row toggles by click, Space and AX Press and leaves Return to an ancestor" {
  let f = fx()
  let checked = f.scope.signal(false)
  let mut default_action = 0
  let box = f.ui.checkbox(
    f.scope,
    f.root,
    2UL,
    "Email alerts",
    () => checked.get(),
    () => checked.update(v => !v),
  )
  assert_true(
    f.driver.on_keys(f.root, () => {
      [
        (
          @engine.chord_key(0U, @engine.vk_return),
          () => default_action = default_action + 1,
        ),
      ]
    }),
  )
  f.frame()
  f.click(box)
  assert_true(checked.get())
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(box))
  assert_eq(f.press(@engine.vk_space), L2_5)
  assert_false(checked.get())
  assert_eq(f.press(@engine.vk_return), L3)
  assert_eq(default_action, 1)
  assert_false(checked.get())
  f.ax() |> ignore
  assert_true(f.driver.push_ax_action(1, box.key()))
  assert_true(checked.get())
}

///|
test "checkbox publishes role, name, checked, press and focusable and drops them when disabled" {
  let f = fx()
  let checked = f.scope.signal(true)
  let enabled = f.scope.signal(true)
  let box = f.ui.checkbox(
    f.scope,
    f.root,
    2UL,
    "Desktop alerts",
    () => checked.get(),
    () => (),
    enabled=() => enabled.get(),
  )
  let rec = f.ax_of(box)
  assert_eq(rec.role, 11U)
  assert_eq(rec.label, "Desktop alerts")
  assert_true(has(rec.flags, ax_enabled | ax_press | ax_checked | ax_focusable))
  // The decorative indicator and label are not in the tree.
  assert_eq(f.ax().length(), 2)
  checked.set(false)
  enabled.set(false)
  let off = f.ax_of(box)
  assert_false(
    has(off.flags, ax_checked | ax_enabled | ax_press | ax_focusable),
  )
  f.click(box)
  assert_false(checked.get())
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_false(f.is_focused(box))
}

///|
test "switch toggles and publishes its on state" {
  let f = fx()
  let on = f.scope.signal(false)
  let sw = f.ui.toggle_switch(
    f.scope,
    f.root,
    2UL,
    "Enable alerts",
    () => on.get(),
    () => on.update(v => !v),
  )
  f.frame()
  let off_rec = f.ax_of(sw)
  assert_eq(off_rec.role, 14U)
  assert_eq(off_rec.label, "Enable alerts")
  assert_false(has(off_rec.flags, ax_checked))
  let before = f.scene().abs_rect(sw.id()).unwrap()
  f.click(sw)
  assert_true(on.get())
  assert_true(has(f.ax_of(sw).flags, ax_checked | ax_focusable))
  let after = f.scene().abs_rect(sw.id()).unwrap()
  assert_eq((before.w, before.h), (after.w, after.h))
}

///|
fn radios(
  f : Fx,
  selected : @signal.Signal[UInt64],
  enabled~ : () -> Bool = () => true,
  key~ : UInt64 = 20UL,
  first~ : UInt64 = 21UL,
) -> @signal.NodeHandle {
  f.ui.radio_group(
    f.scope,
    f.root,
    key,
    "Delivery",
    [
      @widgets.Choice::new(first, "Instant"),
      @widgets.Choice::new(first + 1UL, "Hourly", disabled=true),
      @widgets.Choice::new(first + 2UL, "Daily"),
      @widgets.Choice::new(first + 3UL, "Weekly"),
    ],
    () => selected.get(),
    k => selected.set(k),
    enabled~,
  )
}

///|
test "radio arrows rove both axes, skip the disabled choice and select as focus moves" {
  let f = fx()
  let selected = f.scope.signal(21UL)
  radios(f, selected) |> ignore
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(21UL))
  assert_eq(f.press(@engine.vk_down), L2_5)
  assert_true(f.on(23UL))
  assert_eq(selected.get(), 23UL)
  assert_eq(f.press(@engine.vk_right), L2_5)
  assert_true(f.on(24UL))
  assert_eq(selected.get(), 24UL)
  assert_eq(f.press(@engine.vk_up), L2_5)
  assert_true(f.on(23UL))
  assert_eq(f.press(@engine.vk_left), L2_5)
  assert_true(f.on(21UL))
  assert_eq(selected.get(), 21UL)
  // Re-activating the selected choice fires again and keeps it selected.
  assert_eq(f.press(@engine.vk_space), L2_5)
  assert_eq(selected.get(), 21UL)
}

///|
test "radio Tab re-enters on the selection, and Home and End reach the ends" {
  let f = fx()
  let selected = f.scope.signal(23UL)
  radios(f, selected) |> ignore
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(23UL))
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(after))
  assert_eq(f.press(@engine.vk_tab, mods=@engine.mod_shift), L4)
  assert_true(f.on(23UL))
  assert_eq(f.press(@engine.vk_home), L2_5)
  assert_true(f.on(21UL))
  assert_eq(f.press(@engine.vk_end), L2_5)
  assert_true(f.on(24UL))
  assert_eq(selected.get(), 24UL)
}

///|
test "radio with no matching selection enters on the first enabled choice" {
  let f = fx()
  let selected = f.scope.signal(0UL)
  radios(f, selected) |> ignore
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(21UL))
  assert_eq(selected.get(), 0UL)
}

///|
test "a disabled radio group has no Tab stop, no click and no AX press" {
  let f = fx()
  let selected = f.scope.signal(21UL)
  let enabled = f.scope.signal(false)
  radios(f, selected, enabled=() => enabled.get()) |> ignore
  let after = f.ui.button(f.scope, f.root, 90UL, () => "After", () => ())
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(after))
  f.click_key(23UL)
  assert_eq(selected.get(), 21UL)
  let id = f.scene().find_unique_by_key(23UL)
  let pk = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  assert_false(f.driver.push_ax_action_packed(1, pk) && selected.get() == 23UL)
  enabled.set(true)
  f.frame()
  f.click_key(23UL)
  assert_eq(selected.get(), 23UL)
}

///|
test "radio groups rove independently" {
  let f = fx()
  let a = f.scope.signal(21UL)
  let b = f.scope.signal(31UL)
  radios(f, a) |> ignore
  radios(f, b, key=30UL, first=31UL) |> ignore
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(21UL))
  assert_eq(f.press(@engine.vk_down), L2_5)
  assert_eq(f.press(@engine.vk_down), L2_5)
  assert_true(f.on(24UL))
  assert_eq(f.press(@engine.vk_down), L2_5)
  assert_true(f.on(21UL))
  assert_eq(b.get(), 31UL)
}

///|
test "radio publishes group and choice roles with checked and focusable state" {
  let f = fx()
  let selected = f.scope.signal(23UL)
  let group = radios(f, selected)
  f.frame()
  let g = f.ax_of(group)
  assert_eq(g.role, 12U)
  assert_eq(g.label, "Delivery")
  let recs = f.ax()
  // Group plus four choices and the root; no decoration.
  assert_eq(recs.length(), 6)
  let on = f.ax_by_key(23UL)
  assert_eq(on.role, 13U)
  assert_eq(on.label, "Daily")
  assert_true(has(on.flags, ax_checked | ax_enabled | ax_press | ax_focusable))
  let hourly = f.ax_by_key(22UL)
  assert_false(has_any(hourly.flags, ax_enabled | ax_press | ax_checked))
  assert_false(has(f.ax_by_key(21UL).flags, ax_checked))
}

///|
test "segments fill one row, rove past disabled options and expose the selected radio" {
  let f = fx()
  let selected = f.scope.signal(21UL)
  let enabled = f.scope.signal(true)
  let group = f.ui.segmented_control(
    f.scope,
    f.root,
    20UL,
    "View",
    [
      @widgets.Choice::new(21UL, "Day"),
      @widgets.Choice::new(22UL, "Week", disabled=true),
      @widgets.Choice::new(23UL, "Month"),
    ],
    () => selected.get(),
    k => selected.set(k),
    enabled=() => enabled.get(),
  )
  f.frame()
  let rect = (k : UInt64) => {
    f.scene().abs_rect(f.scene().find_unique_by_key(k)).unwrap()
  }
  let first = rect(21UL)
  let last = rect(23UL)
  assert_true(first.w > 0.0 && first.x + first.w <= rect(22UL).x)
  assert_eq((first.w, first.y), (last.w, last.y))
  assert_eq(f.ax_of(group).role, 12U)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.on(21UL))
  assert_eq(f.press(@engine.vk_right), L2_5)
  assert_true(f.on(23UL))
  assert_eq(selected.get(), 23UL)
  assert_true(has(f.ax_by_key(23UL).flags, ax_checked | ax_enabled))
  f.click_key(22UL)
  assert_eq(selected.get(), 23UL)
  enabled.set(false)
  f.frame()
  assert_false(has_any(f.ax_by_key(21UL).flags, ax_enabled | ax_press))
  f.click_key(21UL)
  assert_eq(selected.get(), 23UL)
}

///|
test "mixed overrides checked until application handles Space" {
  let f = fx()
  let mixed = f.scope.signal(true)
  let box = f.ui.checkbox(
    f.scope,
    f.root,
    2UL,
    "All",
    () => true,
    () => mixed.set(false),
    mixed=() => mixed.get(),
  )
  let node = f.ax_of(box)
  assert_eq(node.role, 11U)
  assert_eq(node.flags & 0x20040U, 0x20000U)
  f.press(@engine.vk_tab) |> ignore
  f.press(@engine.vk_space) |> ignore
  assert_eq(f.ax_of(box).flags & 0x20040U, 0x40U)
}
