///|
fn layered_fx(w~ : Float = 480.0, h~ : Float = 640.0) -> Fx {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h)),
    )
    .unwrap()
  let scope = root.scope()
  { driver, ui: @widgets.Ui::new(driver, scope), scope, root, }
}

///|
test "menu smoke: open, step past separator and disabled, open submenu, Esc pops one, pick" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let picked : Array[UInt32] = []
  let items = (id : UInt64) => {
    if id == 100UL {
      [
        @widgets.menu_action(1UL, "Copy", 10U),
        @widgets.menu_separator(2UL),
        @widgets.menu_action(3UL, "Off", 11U, disabled=true),
        @widgets.menu_submenu(4UL, "More", 200UL),
      ]
    } else {
      [@widgets.menu_action(5UL, "Sub A", 20U)]
    }
  }
  let trigger = f.ui.button(f.scope, f.root, 50UL, () => "Menu", () => {
    model.set(@widgets.menu_update(model.peek(), Open(100UL), items).0)
  })
  f.ui.menu(f.scope, model, items, c => picked.push(c), anchor_key=50UL)
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  f.frame()
  assert_true(f.is_focused(trigger))
  f.press(@engine.vk_return) |> ignore
  f.frame()
  assert_eq(model.peek().levels.length(), 1)
  let menus = f.ax().filter(r => r.role == 8U)
  assert_eq(menus.length(), 1)
  let separator = f.ax().filter(r => r.role == 30U)[0]
  assert_false(has_any(separator.flags, ax_press | ax_focusable))
  assert_false(f.driver.push_ax_action_packed(1, separator.packed))
  assert_eq(f.ax().filter(r => r.role == 9U).map(r => r.label), [
    "Copy", "Off", "More",
  ])
  f.press(@engine.vk_down) |> ignore
  f.frame()
  assert_eq(model.peek().levels[0].active, 3)
  f.press(@engine.vk_right) |> ignore
  f.frame()
  f.frame()
  assert_eq(model.peek().levels.length(), 2)
  f.press(@engine.vk_escape) |> ignore
  f.frame()
  assert_eq(model.peek().levels.length(), 1)
  f.press(@engine.vk_up) |> ignore
  f.press(@engine.vk_return) |> ignore
  f.frame()
  f.frame()
  assert_eq(picked, [10U])
  assert_false(model.peek().is_open())
  assert_true(f.is_focused(trigger))
}

///|
test "context menu smoke: right press opens at the pointer and cancels a held press" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let mut clicks = 0
  let items = (_ : UInt64) => [@widgets.menu_action(1UL, "Inspect", 7U)]
  let picked : Array[UInt32] = []
  let button = f.ui.button(f.scope, f.root, 60UL, () => "Btn", () => clicks += 1)
  assert_true(
    f.ui.context_menu(f.scope, f.root, 300UL, model, items, c => picked.push(c)),
  )
  f.frame()
  let r = f.scene().abs_rect(button.id()).unwrap()
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down, button=Secondary)
  f.frame()
  f.frame()
  assert_true(model.peek().is_open())
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Up)
  f.frame()
  assert_eq(clicks, 0)
  f.press(@engine.vk_return) |> ignore
  f.frame()
  f.frame()
  assert_eq(picked, [7U])
}

///|
/// The opener of a dialog picked from a menu is a menu row the same commit retires: focus
/// returns past it to the menu's trigger, by Return and by click alike.
test "a dialog opened from a menu item closes back onto the menu's trigger" {
  for by_click in [false, true] {
    let f = layered_fx()
    let model = f.scope.signal(@widgets.MenuModel::closed())
    let open = f.scope.signal(false)
    let items = (_ : UInt64) => {
      [
        @widgets.menu_action(1UL, "Rename…", 10U),
        @widgets.menu_action(2UL, "Delete", 11U),
      ]
    }
    let trigger = f.ui.button(f.scope, f.root, 50UL, () => "File", () => {
      model.set(@widgets.menu_update(model.peek(), Open(100UL), items).0)
    })
    let other = f.ui.button(f.scope, f.root, 51UL, () => "Other", () => ())
    f.ui.menu(
      f.scope,
      model,
      items,
      c => if c == 10U { open.set(true) },
      anchor_key=50UL,
    )
    let cancel : Ref[@signal.NodeHandle?] = Ref(None)
    f.ui.dialog(
      f.scope,
      60UL,
      () => open.get(),
      "Rename",
      (s, panel) => {
        cancel.val = Some(
          f.ui.button(s, panel, 61UL, () => "Cancel", () => open.set(false)),
        )
      },
      _ => open.set(false),
    )
    |> ignore
    f.frame()
    f.press(@engine.vk_tab) |> ignore
    f.frame()
    assert_true(f.is_focused(trigger))
    f.press(@engine.vk_return) |> ignore
    f.frame()
    assert_true(model.peek().is_open())
    if by_click {
      f.click_key(@widgets.menu_item_key(100UL, 1UL))
    } else {
      // Open makes the first row active.
      f.press(@engine.vk_return) |> ignore
    }
    f.frame()
    assert_false(model.peek().is_open())
    assert_true(open.peek())
    assert_true(f.is_focused(cancel.val.unwrap()))
    f.press(@engine.vk_escape) |> ignore
    f.frame()
    assert_false(open.peek())
    assert_true(f.is_focused(trigger), msg="by_click=\{by_click}")
    assert_false(f.is_focused(other))
  }
}

///|
test "a menu finds a longer prefix and ignores unavailable rows" {
  let f = layered_fx()
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let items = (_ : UInt64) => {
    [
      @widgets.menu_action(1UL, "Open", 10U),
      @widgets.menu_action(2UL, "ماء", 11U),
      @widgets.menu_action(3UL, "مدينة", 12U, disabled=true),
      @widgets.menu_action(4UL, "مدرسة", 13U),
    ]
  }
  f.ui.button(f.scope, f.root, 50UL, () => "Menu", () => {
    model.set(@widgets.menu_update(model.peek(), Open(100UL), items).0)
  })
  |> ignore
  let picked = Ref(0U)
  f.ui.menu(f.scope, model, items, c => picked.val = c, anchor_key=50UL)
  f.frame()
  f.step_key(@engine.vk_tab)
  f.step_key(@engine.vk_return)
  f.type_char('م')
  f.type_char('د')
  f.step_key(@engine.vk_return)
  assert_eq(picked.val, 13U)
}
