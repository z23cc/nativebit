///|
fn nested_items(id : UInt64) -> Array[@widgets.MenuItem] {
  match id {
    100UL =>
      [
        @widgets.menu_action(1UL, "Copy", 10U),
        @widgets.menu_separator(2UL),
        @widgets.menu_action(3UL, "Disabled", 11U, disabled=true),
        @widgets.menu_submenu(4UL, "More", 200UL),
        @widgets.menu_action(5UL, "Quit", 12U),
      ]
    200UL =>
      [
        @widgets.menu_separator(6UL),
        @widgets.menu_action(7UL, "Sub A", 20U),
        @widgets.menu_submenu(8UL, "Deeper", 300UL),
        @widgets.menu_action(9UL, "Unavailable", 21U, disabled=true),
      ]
    300UL => [@widgets.menu_action(10UL, "Deep", 30U)]
    _ => []
  }
}

///|
test "D1b3 p29 nested menu updates are immutable and skip disabled edges" {
  let root = @widgets.menu_update(
      @widgets.MenuModel::closed(),
      Open(100UL),
      nested_items,
    ).0
  let more = @widgets.menu_update(root, SetActive(0, 1), nested_items).0
  assert_eq(root.levels[0].active, 0)
  assert_eq(more.levels[0].active, 3)
  let sub = @widgets.menu_update(more, OpenSub(0), nested_items).0
  assert_eq(sub.levels[1].active, 1)
  let last = @widgets.menu_update(sub, SetActive(1, 3), nested_items).0
  assert_eq(last.levels[1].active, 2)
  assert_eq(
    @widgets.menu_update(last, SetActive(1, 0), nested_items),
    (sub, Idle),
  )
  assert_eq(
    @widgets.menu_update(sub, Dismiss(1, Cancel), nested_items),
    (more, Idle),
  )
  assert_eq(
    @widgets.menu_update(sub, Dismiss(1, OutsideClick), nested_items),
    (@widgets.MenuModel::closed(), Closed),
  )
}

///|
test "D1b3 p29 regression C reconcile drops orphaned levels before stale activation" {
  let root = @widgets.menu_update(
      @widgets.MenuModel::closed(),
      Open(100UL),
      nested_items,
    ).0
  let sub = @widgets.menu_update(root, ActivateItem(100UL, 4UL), nested_items).0
  let deep = @widgets.menu_update(sub, Activate(1, 2), nested_items).0
  assert_eq(deep.levels.length(), 3)
  let removed = (id : UInt64) => {
    let rows = nested_items(id)
    if id == 100UL {
      rows[3] = @widgets.menu_separator(4UL)
    }
    rows
  }
  let (pruned, outcome) = @widgets.menu_reconcile(deep, removed)
  assert_eq(outcome, Idle)
  assert_eq(pruned.levels, [sub.levels[0]])
  assert_eq(@widgets.menu_reconcile(pruned, nested_items), (pruned, Idle))
  assert_eq(
    @widgets.menu_update(deep, Dismiss(1, AnchorLost), nested_items),
    (pruned, Idle),
  )
  assert_eq(@widgets.menu_update(deep, Activate(1, 1), removed), (pruned, Idle))
  assert_eq(
    @widgets.menu_update(deep, ActivateItem(300UL, 10UL), removed),
    (pruned, Idle),
  )
}

///|
priv struct NestedMenu {
  f : Fx
  model : @signal.Signal[@widgets.MenuModel]
  rows : @signal.Signal[Array[@widgets.MenuItem]]
  picked : Array[UInt32]
  closed : Ref[Int32]
  clicks : Ref[Int32]
}

///|
fn nested_menu() -> NestedMenu raise {
  let f = layered_fx()
  let rows = f.scope.signal(nested_items(100UL))
  let items = (id : UInt64) => {
    if id == 100UL {
      rows.get()
    } else {
      nested_items(id)
    }
  }
  let model = f.scope.signal(@widgets.MenuModel::closed())
  let picked = []
  let closed = Ref(0)
  let clicks = Ref(0)
  let bar = f.ui.row(f.scope, f.root, gap=12.0)
  let opener = f.ui.button(f.scope, bar, 50UL, () => "Menu", () => {
    model.set(@widgets.menu_update(model.peek(), Open(100UL), items).0)
  })
  f.ui.button(f.scope, bar, 51UL, () => "Other", () => clicks.val += 1)
  |> ignore
  f.ui.menu(
    f.scope,
    model,
    items,
    c => picked.push(c),
    anchor_key=50UL,
    width=145.0,
    on_close=() => closed.val += 1,
  )
  f.frame()
  f.click(opener)
  f.frame()
  assert_eq(model.peek().levels.length(), 1)
  { f, model, rows, picked, closed, clicks, }
}

///|
test "D1b3 p29 nested menu navigates three levels and restores the trigger" {
  let m = nested_menu()
  let f = m.f
  f.step_key(@engine.vk_left)
  assert_eq(m.model.peek().levels.length(), 1)
  f.step_key(@engine.vk_end)
  assert_eq(m.model.peek().levels[0].active, 4)
  f.step_key(@engine.vk_up)
  assert_eq(m.model.peek().levels[0].active, 3)
  f.step_key(@engine.vk_up)
  assert_eq(m.model.peek().levels[0].active, 0)
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_right)
  let row = f.key_rect(@widgets.menu_submenu_anchor_key(100UL, 4UL, 200UL))
  assert_true((f.key_rect(200UL).y - row.y).abs() < 2.0)
  f.step_key(@engine.vk_end)
  assert_eq(m.model.peek().levels[1].active, 2)
  f.step_key(@engine.vk_return)
  assert_eq(f.ax().filter(r => r.role == 8U).length(), 3)
  f.step_key(@engine.vk_left)
  assert_eq(m.model.peek().levels.length(), 2)
  f.step_key(@engine.vk_home)
  assert_eq(m.model.peek().levels[1].active, 1)
  f.step_key(@engine.vk_escape)
  assert_eq(m.model.peek().levels.length(), 1)
  assert_eq(m.closed.val, 0)
  f.step_key(@engine.vk_escape)
  assert_false(m.model.peek().is_open())
  assert_eq(m.closed.val, 1)
  assert_true(f.on(50UL))
}

///|
test "D1b3 p29 nested menu lets parent rows act but consumes outside clicks" {
  for parent in [true, false] {
    let m = nested_menu()
    m.f.step_key(@engine.vk_down)
    m.f.step_key(@engine.vk_right)
    assert_eq(m.model.peek().levels.length(), 2)
    m.f.click_key(
      if parent {
        @widgets.menu_item_key(100UL, 1UL)
      } else {
        51UL
      },
    )
    m.f.frame()
    assert_false(m.model.peek().is_open())
    assert_eq(m.clicks.val, 0)
    assert_eq(m.picked, if parent { [10U] } else { [] })
    assert_eq(m.closed.val, if parent { 0 } else { 1 })
  }
}

///|
test "D1b3 p29 regression C Retry reorder picks the accepted item ID" {
  let m = nested_menu()
  let f = m.f
  let r = f.key_rect(@widgets.menu_item_key(100UL, 1UL))
  let x = r.x + 10.0
  let y = r.y + 10.0
  f.driver.push_pointer(x, y, Down)
  let rows = m.rows.peek()
  m.rows.set([rows[4], rows[1], rows[2], rows[3], rows[0]])
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut during = -1
  assert_true(
    f.driver.frame(shaper, viewport_w=480, viewport_h=640, submit=_ => {
      f.driver.push_pointer(x, y, Up)
      during = m.picked.length()
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(during, 0)
  assert_eq(m.picked, [10U])
  assert_true(f.driver.frame(shaper, submit=_ => NeedFull) is Staged(NeedFull))
  assert_true(f.driver.frame(shaper) is Staged(Accepted))
  assert_eq(m.picked, [10U])
  assert_false(m.model.peek().is_open())
}

///|
test "D1b3 p29 regression C AnchorLost prunes the chain permanently in one frame" {
  let m = nested_menu()
  let f = m.f
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_right)
  f.step_key(@engine.vk_end)
  f.step_key(@engine.vk_right)
  assert_eq(m.model.peek().levels.length(), 3)
  let child = f.ax_by_key(@widgets.menu_item_key(300UL, 10UL))
  let rows = nested_items(100UL)
  rows[3] = @widgets.menu_separator(4UL)
  m.rows.set(rows)
  f.frame()
  assert_eq(m.model.peek().levels.length(), 1)
  for id in [200UL, 300UL] {
    assert_false(f.scene().find_unique_by_key(id).is_present())
  }
  assert_false(f.driver.push_ax_action_packed(1, child.packed))
  m.rows.set(nested_items(100UL))
  f.frame()
  assert_eq(m.model.peek().levels.length(), 1)
  assert_eq(f.ax().filter(r => r.role == 8U).length(), 1)
  f.step_key(@engine.vk_return)
  assert_eq(m.picked, [])
}

///|
test "D1b3 5.1A disabled menu item rejects pointer, AX Press and active-descendant Return" {
  let m = nested_menu()
  let f = m.f
  let rows = nested_items(100UL)
  rows[0] = @widgets.menu_action(1UL, "Copy", 10U, disabled=true)
  m.rows.set(rows)
  let key = @widgets.menu_item_key(100UL, 1UL)
  let off = f.ax_by_key(key)
  assert_eq(off.role, 9U)
  assert_false(has_any(off.flags, ax_enabled | ax_press))
  f.click_key(key)
  assert_false(f.driver.push_ax_action_packed(1, off.packed))
  assert_eq(f.ax().filter(r => has(r.flags, 2U)).map(r => r.role), [8U])
  assert_eq(m.model.peek().levels[0].active, 0)
  f.step_key(@engine.vk_return)
  assert_eq(m.picked, [])
  f.step_key(@engine.vk_end)
  f.step_key(@engine.vk_return)
  assert_eq(m.picked, [12U])
}

///|
/// base/popup_runtime_test: use the themed menu as the stock popup.
test "D1b3 stock popup padding blocks background button clicks" {
  let f = layered_fx()
  let open = f.scope.signal(
    @widgets.menu_update(
      @widgets.MenuModel::closed(),
      Open(100UL),
      nested_items,
    ).0,
  )
  let actions = []
  let under = f.ui.button(
    f.scope,
    f.root,
    50UL,
    () => "Behind",
    () => actions.push(1U),
    layout=l => l.with_w(Pt(180.0)).with_h(Pt(90.0)),
  )
  f.ui.menu(
    f.scope,
    open,
    nested_items,
    c => actions.push(c),
    placement=ViewportOffset(16.0, 16.0),
  )
  f.frame()
  let panel = f.key_rect(100UL)
  let b = f.scene().abs_rect(under.id()).unwrap()
  let x = panel.x + 40.0
  let y = panel.y + 2.0
  assert_true(x >= b.x && x < b.x + b.w && y >= b.y && y < b.y + b.h)
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x, y, Up)
  f.frame()
  assert_eq(actions, [])
  assert_true(open.peek().is_open())
  f.click_key(@widgets.menu_item_key(100UL, 1UL))
  assert_eq(actions, [10U])
}

///|
/// base/popup_runtime_test: paging preserves editing and navigation across a disabled page.
/// Signal Select has no editable filter. Its trigger owns keyboard focus during paging.
test "D1b3 popup paging keeps focus and Down skips an entire disabled page" {
  let f = fx()
  let options = [
    @widgets.SelectOption::new(1UL, "A"),
    @widgets.SelectOption::new(2UL, "B"),
    @widgets.SelectOption::new(3UL, "C", disabled=true),
    @widgets.SelectOption::new(4UL, "D", disabled=true),
    @widgets.SelectOption::new(5UL, "E"),
  ]
  let model = f.scope.signal(@widgets.SelectModel::closed())
  let selected = f.scope.signal(1UL)
  let trigger = make_select(f, selected, model, options~, rows=2)
  f.frame()
  f.click(trigger)
  f.frame()
  f.click_key(@widgets.part_key(30UL, 0x5047444EUL))
  f.frame()
  assert_true(f.is_focused(trigger))
  assert_eq((model.peek().top, model.peek().active), (2, -1))
  f.step_key(@engine.vk_down)
  assert_eq(model.peek().active, 4)
  assert_eq(f.ax_by_key(opt_key(5UL)).label, "E")
  f.click_key(@widgets.part_key(30UL, 0x50475550UL))
  f.frame()
  assert_true(f.is_focused(trigger))
  assert_eq(selected.peek(), 1UL)
}
