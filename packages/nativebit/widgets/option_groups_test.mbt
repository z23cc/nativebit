///|
test "grouped palette skips disabled groups, matches hidden words last and updates checks" {
  let f = layered_fx()
  let ran = []
  let model = f.scope.signal({
    ..@widgets.CommandPaletteModel::closed(),
    open: true,
  })
  let on = f.scope.signal(false)
  let checked = f.scope.signal(true)
  let registry = @widgets.CommandRegistry::new(f.scope, (v : UInt32) => {
    ran.push(v)
  })
  registry.register(f.scope, [
    @widgets.Command::new(1U, "Disabled", 1U, enabled=() => false),
    @widgets.Command::new(2U, "Wrap", 2U, enabled=() => on.get(), checked=() => {
      checked.get()
    }),
    @widgets.Command::new(3U, "Break", 3U, enabled=() => on.get()),
  ])
  |> ignore
  registry.palette(f.ui, f.scope, 50UL, model, details=id => {
    @widgets.CommandDetails::new(
      group=if id == 1U { "File" } else if id == 2U { "View" } else { "" },
      keywords=if id == 2U { ["break"] } else { [] },
    )
  })
  |> ignore
  f.frame()
  assert_eq(f.palette_rows(), [
    "File · Disabled", "View · Wrap, checked", "Break",
  ])
  assert_eq(model.get().active, -1)
  let disabled = f.ax().filter(n => n.role == 20U)[0]
  assert_false(has_any(disabled.flags, ax_enabled | ax_press | ax_active))
  f.click_key(part_key_of(50UL, 0x50414C5F524F5700UL))
  assert_true(model.get().open)
  f.driver.focus_id(
    f.scene().find_unique_by_key(part_key_of(50UL, 0x50414C5F494E5055UL)),
  )
  |> ignore
  f.step_key(@engine.vk_return)
  assert_true(model.get().open)
  assert_true(ran.is_empty())
  on.set(true)
  checked.set(false)
  f.frame()
  assert_eq(model.get().active, 1)
  f.step_key(@engine.vk_up)
  assert_eq(model.get().active, 1)
  f.driver.push_key(@signal.KeyInput::text("break")) |> ignore
  f.frame()
  assert_eq(f.palette_rows(), ["Break", "View · Wrap, unchecked"])
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_return)
  assert_eq(ran, [2U])
}

///|
test "external results retain rows during search and follow the active id" {
  let f = layered_fx()
  let rows = f.scope.signal(palette_items())
  let busy = f.scope.signal(false)
  let model = f.scope.signal({
    ..@widgets.CommandPaletteModel::closed(),
    open: true,
  })
  f.ui.command_palette(
    f.scope,
    50UL,
    model,
    () => rows.get(),
    _ => (),
    options=@widgets.CommandOptions::new(searching=() => busy.get()),
  )
  |> ignore
  f.frame()
  f.step_key(@engine.vk_down)
  busy.set(true)
  rows.set([])
  f.driver.push_key(@signal.KeyInput::text("zzz")) |> ignore
  f.frame()
  assert_eq(model.get().query, "zzz")
  assert_eq(model.get().active, 1)
  assert_eq(f.palette_rows().length(), 4)
  assert_eq(f.palette_text(0x50414C5F48454144UL), "Searching…")
  rows.set([palette_items()[1], palette_items()[0]])
  busy.set(false)
  f.frame()
  assert_eq(f.palette_rows(), ["Save File", "Open File"])
  assert_eq(model.get().active, 0)
}

///|
test "10000 grouped commands read details only in the visible window on navigation" {
  large_palette(true)
}

///|
test "10000 plain commands reuse the search over the same navigation" {
  large_palette(false)
}

///|
fn large_palette(grouped : Bool) -> Unit raise {
  let f = layered_fx()
  let rows = Array::makei(10000, i => {
    @widgets.CommandItem::new(i.reinterpret_as_uint(), "Item")
  })
  let model = f.scope.signal({
    ..@widgets.CommandPaletteModel::closed(),
    open: true,
  })
  let calls = Ref(0)
  let reads = Ref(0)
  f.ui.command_palette(
    f.scope,
    50UL,
    model,
    () => {
      reads.val += 1
      rows
    },
    _ => (),
    options?=if grouped {
      Some(
        @widgets.CommandOptions::new(details=id => {
          calls.val += 1
          @widgets.CommandDetails::new(
            group=if id < 8U { "First" } else { "More" },
          )
        }),
      )
    } else {
      None
    },
  )
  |> ignore
  f.frame()
  let opened = reads.val
  assert_true(calls.val < 500)
  calls.val = 0
  f.step_key(@engine.vk_page_down)
  assert_eq(model.get().active, 8)
  assert_eq(reads.val, opened)
  assert_true(calls.val < 500)
  assert_eq(f.palette_rows().length(), 8)
}

///|
test "fixed controls stay inside each picker, Tab reaches them and Escape closes" {
  for kind in 0..<3 {
    let f = layered_fx()
    let model = f.scope.signal(@widgets.SelectModel::closed())
    let clears = Ref(0)
    let value = f.scope.signal(0UL)
    let chosen = () => value.get()
    let parts = @widgets.SelectParts::new(
      group=k => if k == 31UL { "Europe" } else { "" },
      clear=() => {
        clears.val += 1
        value.set(0UL)
      },
      above=(s, p) => f.ui.button(s, p, 61UL, () => "Add", () => ()) |> ignore,
      below=(s, p) => f.ui.button(s, p, 62UL, () => "Help", () => ()) |> ignore,
    )
    let trigger = match kind {
      0 =>
        f.ui.select(
          f.scope,
          f.root,
          50UL,
          "City",
          zones,
          chosen,
          _ => (),
          model,
          parts~,
        )
      1 =>
        f.ui.combo_box(
          f.scope,
          f.root,
          50UL,
          "City",
          () => zones,
          chosen,
          _ => (),
          model,
          parts~,
        )
      _ =>
        f.ui.multi_select(
          f.scope,
          f.root,
          50UL,
          "City",
          () => zones,
          () => if chosen() == 0UL { [] } else { [chosen()] },
          _ => (),
          model,
          parts~,
        )
    }
    f.frame()
    let key = part_key_of(50UL, 0x434C52UL)
    let chord = () => {
      f.press(@engine.vk_backspace, mods=f.driver.primary_mod()) |> ignore
    }
    assert_true(f.driver.focus_id(trigger.id()))
    chord()
    assert_eq(clears.val, 0)
    assert_false(f.scene().is_valid(f.scene().find_unique_by_key(key)))
    assert_false(f.ax().any(n => n.label == "Clear"))
    value.set(31UL)
    f.frame()
    let clear = f.ax_by_key(part_key_of(50UL, 0x434C52UL))
    assert_eq(clear.label, "Clear")
    assert_false(has(clear.flags, ax_focusable))
    f.click_key(part_key_of(50UL, 0x434C52UL))
    assert_eq(clears.val, 1)
    assert_false(model.get().open)
    f.frame()
    assert_false(f.scene().is_valid(f.scene().find_unique_by_key(key)))
    assert_false(f.ax().any(n => n.label == "Clear"))
    f.driver.focus_id(trigger.id()) |> ignore
    chord()
    assert_eq(clears.val, 1)
    value.set(31UL)
    f.frame()
    chord()
    f.frame()
    assert_false(f.ax().any(n => n.label == "Clear"))
    assert_eq(clears.val, 2)
    f.step_key(@engine.vk_return)
    f.frame()
    assert_true(f.palette_rows().contains("Europe · London"))
    for key in [61UL, 62UL] {
      f.step_key(@engine.vk_tab)
      assert_true(f.on(key), msg="kind=\{kind} key=\{key}")
    }
    f.step_key(@engine.vk_escape)
    assert_false(model.get().open)
  }
}
