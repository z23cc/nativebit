///|
fn menu_heading(id : UInt64) -> UInt64 {
  @widgets.part_key(@widgets.part_key(30UL, 0x4D424152UL), id)
}

///|
fn menu_bar_fixture(
  f : Fx,
  picked : Ref[UInt32],
) -> @signal.Signal[@widgets.MenuModel] raise {
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let editor = f.ui.button(f.scope, f.root, 10UL, () => "Editor", () => ())
  let bar = f.ui.menu_bar(
    f.scope,
    f.root,
    30UL,
    [
      @widgets.Choice::new(100UL, "File"),
      @widgets.Choice::new(150UL, "Edit", disabled=true),
      @widgets.Choice::new(200UL, "View"),
      @widgets.Choice::new(300UL, "Help"),
    ],
    model,
    id => {
      match id {
        100UL =>
          [
            @widgets.menu_action(1UL, "New", 1U),
            @widgets.menu_action(2UL, "Save", 2U, disabled=true),
            @widgets.menu_action(3UL, "Share", 3U),
          ]
        200UL => [@widgets.menu_action(1UL, "Zoom", 4U)]
        _ => [@widgets.menu_action(1UL, "About", 5U)]
      }
    },
    c => picked.val = c,
  )
  assert_true(f.driver.on_keys(f.root, () => bar.bindings()))
  assert_true(f.ax().any(r => r.role == 32U))
  assert_false(f.driver.push_ax_action(4, menu_heading(150UL)))
  f.frame()
  assert_true(f.driver.focus_id(editor.id()))
  f.frame()
  model
}

///|
test "F10 enters and leaves the menu bar and arrow keys skip disabled menus" {
  let f = layered_fx()
  let model = menu_bar_fixture(f, Ref(0U))
  f.step_key(@engine.vk_f10)
  assert_true(f.on(menu_heading(100UL)))
  f.step_key(@engine.vk_right)
  assert_true(f.on(menu_heading(200UL)))
  f.step_key(@engine.vk_down)
  assert_eq(model.peek().levels.map(l => l.menu_id), [200UL])
  f.step_key(@engine.vk_left)
  assert_eq(model.peek().levels.map(l => l.menu_id), [100UL])
  f.step_key(@engine.vk_right)
  assert_eq(model.peek().levels.map(l => l.menu_id), [200UL])
  f.step_key(@engine.vk_f10)
  f.settle_layout()
  assert_false(model.peek().is_open())
  assert_true(f.on(10UL))
}

///|
test "menu bar type ahead reaches a heading and skips a disabled row" {
  let f = layered_fx()
  let picked = Ref(0U)
  let _ = menu_bar_fixture(f, picked)
  f.step_key(@engine.vk_f10)
  f.driver.push_key(@signal.KeyInput::key(1U, chars="h")) |> ignore
  f.frame()
  assert_true(f.on(menu_heading(300UL)))
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_down)
  f.driver.push_key(@signal.KeyInput::key(1U, chars="s")) |> ignore
  f.frame()
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(picked.val, 3U)
  assert_true(f.on(10UL))
}

///|
test "hover switches an open menu without taking the editor's focus after a pick" {
  let f = layered_fx()
  let picked = Ref(0U)
  let model = menu_bar_fixture(f, picked)
  f.hover_key(menu_heading(100UL))
  f.frame()
  assert_false(model.peek().is_open())
  f.click_key(menu_heading(100UL))
  f.frame()
  f.hover_key(menu_heading(150UL))
  f.frame()
  assert_eq(model.peek().levels.map(l => l.menu_id), [100UL])
  f.hover_key(menu_heading(200UL))
  f.frame()
  assert_eq(model.peek().levels.map(l => l.menu_id), [200UL])
  assert_disclosure(f.ax_by_key(menu_heading(200UL)), "View", true)
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(picked.val, 4U)
  assert_true(f.on(10UL))
}

///|
test "menu button supports AX expand and follows command and trigger state" {
  let f = layered_fx()
  let enabled = f.scope.signal(true)
  let checked = f.scope.signal(true)
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let runs : Array[String] = []
  let registry = @widgets.CommandRegistry::new(f.scope, action => {
    runs.push(action)
  })
  assert_true(
    registry.register(f.scope, [
      @widgets.Command::new(1U, "Wrap", "toggle", checked=() => checked.get()),
    ]),
  )
  let _ = f.ui.menu_button(
    f.scope,
    f.root,
    10UL,
    () => "Options",
    100UL,
    model,
    _ => [registry.menu_item(1U), registry.menu_item(2U, label="Missing")],
    id => registry.run(id) |> ignore,
    enabled=() => enabled.get(),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  let trigger = f.ax_by_key(10UL)
  assert_true(f.driver.push_ax_action_packed(4, trigger.packed))
  f.frame()
  assert_disclosure(f.ax_by_key(10UL), "Options", true)
  let rows = f.menu_rows()
  assert_eq(rows.map(r => r.label), ["Wrap", "Missing"])
  assert_eq(rows[0].role, 43U)
  assert_true(has(rows[0].flags, ax_checked))
  assert_false(has(rows[1].flags, ax_enabled))
  checked.set(false)
  assert_eq(f.menu_rows()[0].label, "Wrap")
  f.step_key(@engine.vk_return)
  f.settle_layout()
  assert_eq(runs, ["toggle"])
  assert_true(f.on(10UL))
  f.step_key(@engine.vk_down)
  assert_true(model.peek().is_open())
  enabled.set(false)
  f.settle_layout()
  assert_false(model.peek().is_open())
  assert_disclosure(f.ax_by_key(10UL), "Options", false)
  assert_false(f.driver.push_ax_action(4, 10UL))
  f.click_key(10UL)
  f.frame()
  assert_false(model.peek().is_open())
}

///|
test "lone Alt enters the bar and Alt or Escape restores the focused field" {
  let f = layered_fx()
  let model = menu_bar_fixture(f, Ref(0U))
  let buf = @signal.TextBuffer::new(f.scope, initial="Hello")
  let field = f.ui.text_input(f.scope, f.root, 50UL, buf, label="Text")
  f.settle_layout()
  assert_true(f.driver.focus_id(field.id()))
  for open in [false, true] {
    for escape in [false, true] {
      f.driver.push_alt_release()
      f.settle_layout()
      assert_true(f.on(menu_heading(100UL)))
      if open {
        f.step_key(@engine.vk_down)
      }
      if escape {
        f.step_key(@engine.vk_escape)
      } else {
        f.driver.push_alt_release()
      }
      f.settle_layout()
      assert_false(model.peek().is_open())
      assert_true(f.is_focused(field))
    }
  }
}
