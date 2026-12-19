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
