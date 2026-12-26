///|
/// D1b3 review R6, rule D: an active index past a menu that shrank means its last row, for the
/// highlight, the steps and Return alike, as Elm's `menu_view`.
test "R6 a menu that shrank under its active row steps and activates from its last row" {
  let m = nested_menu()
  m.f.step_key(@engine.vk_end)
  let rows = nested_items(100UL)
  m.rows.set([rows[0], rows[4]])
  m.f.frame()
  assert_eq(m.model.peek().levels[0].active, 4)
  m.f.step_key(@engine.vk_return)
  assert_eq(m.picked, [12U])
  let m = nested_menu()
  m.f.step_key(@engine.vk_end)
  m.rows.set([rows[0], rows[4]])
  m.f.frame()
  m.f.step_key(@engine.vk_up)
  assert_eq(m.model.peek().levels[0].active, 0)
  m.f.step_key(@engine.vk_return)
  assert_eq(m.picked, [10U])
}

///|
/// D1b3 review R7: PageUp and PageDown move by the rows the panel shows, in a submenu too.
test "R7 PageDown and PageUp move a menu level by a page and skip rows that cannot be active" {
  let m = nested_menu()
  m.f.step_key(@engine.vk_page_down)
  assert_eq(m.model.peek().levels[0].active, 4)
  m.f.step_key(@engine.vk_page_up)
  assert_eq(m.model.peek().levels[0].active, 0)
  m.f.step_key(@engine.vk_down)
  m.f.step_key(@engine.vk_right)
  assert_eq(m.model.peek().levels.length(), 2)
  assert_eq(m.model.peek().levels[1].active, 1)
  // The last row is disabled: the page lands on the nearest row that can be active.
  m.f.step_key(@engine.vk_page_down)
  assert_eq(m.model.peek().levels[1].active, 2)
  m.f.step_key(@engine.vk_page_up)
  assert_eq(m.model.peek().levels[1].active, 1)
  m.f.step_key(@engine.vk_return)
  assert_eq(m.picked, [20U])
}

///|
/// D1b3 review R1 (rule F): the Cancel a right press sends a drag runs app code first; a handler
/// whose node that code disposed, or whose registration it replaced, does not run.
test "R1 a context handler whose node or registration the drag's Cancel took away does not run" {
  for replace in [false, true] {
    let f = layered_fx()
    let sc = f.scope.child()
    let b = f.ui.button(sc, f.root, 10UL, () => "Drag", () => ())
    let events : Array[String] = []
    assert_true(
      f.driver.on_drag(b, ev => {
        match ev.phase {
          Down => events.push("down")
          Cancel => {
            events.push("cancel")
            if replace {
              f.driver.on_context_menu(b, (_, _) => events.push("new"))
              |> ignore
            } else {
              sc.dispose()
            }
          }
          _ => ()
        }
      }),
    )
    assert_true(f.driver.on_context_menu(b, (_, _) => events.push("old")))
    f.frame()
    let r = f.key_rect(10UL)
    f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down)
    assert_true(f.driver.dragging())
    f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down, button=Secondary)
    f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Up)
    f.frame()
    assert_eq(events, ["down", "cancel"])
    assert_false(f.driver.dragging())
  }
}

///|
/// D1b3 review R10 (rule A): a right press routes by what the node is after the pending writes
/// land, on a plain root as on a layered one.
test "R10 a node disabled by a pending write takes no right press on either root" {
  for layered in [false, true] {
    let f = if layered { layered_fx() } else { fx() }
    let enabled = f.scope.signal(true)
    let n = @signal.NodeHandle::box(
      f.scope,
      f.scene(),
      50UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(120.0)).with_h(Pt(40.0)),
    )
    assert_true(f.root.append(n))
    n.bind_control_flags(() => {
      if enabled.get() {
        0U
      } else {
        @engine.ctrl_disabled
      }
    })
    let calls = Ref(0)
    assert_true(f.driver.on_context_menu(n, (_, _) => calls.val += 1))
    f.frame()
    enabled.set(false)
    f.driver.push_pointer(20.0, 20.0, Down, button=Secondary)
    assert_eq(calls.val, 0)
    enabled.set(true)
    f.driver.push_pointer(20.0, 20.0, Down, button=Secondary)
    assert_eq(calls.val, 1)
  }
}

///|
/// D1b3 review R2: `cancel_pointer_capture` while a frame is pending does, once delivered, what
/// it does at once: hover and the tooltip it showed are gone.
test "R2 a queued pointer capture cancel clears hover and the tooltip like a direct one" {
  for queued in [false, true] {
    let f = layered_fx()
    let b = f.ui.button(f.scope, f.root, 10UL, () => "Hover", () => ())
    f.ui.tooltip(f.scope, 20UL, b, () => "Info")
    f.frame()
    let r = f.key_rect(10UL)
    f.driver.push_pointer(r.x + 6.0, r.y + 6.0, Move)
    assert_true(f.scene().hovered_id().is_present())
    assert_true(f.ax().any(n => n.role == 21U))
    if queued {
      let shaper = @engine.DeterministicMetricsShaper::new()
      let mut hovered = false
      assert_true(
        f.driver.frame(
          shaper,
          viewport_w=481,
          viewport_h=640,
          clear_color=@nb.Color::rgb(1, 1, 1),
          submit=_ => {
            f.driver.cancel_pointer_capture() |> ignore
            hovered = f.scene().hovered_id().is_present()
            Retry
          },
        )
        is Staged(Retry),
      )
      assert_true(hovered)
      assert_false(f.scene().hovered_id().is_present())
      assert_true(f.driver.frame(shaper) is Staged(Accepted))
    } else {
      f.driver.cancel_pointer_capture() |> ignore
    }
    assert_eq(f.driver.pending_input(), 0)
    assert_false(f.scene().hovered_id().is_present())
    assert_false(f.ax().any(n => n.role == 21U))
  }
}

///|
fn menu_open_in(f : Fx) -> Bool raise {
  f.ax().any(n => n.role == 8U)
}

///|
/// D1b3 review R4 (rule J2): the declaration of a context menu goes, and with it the handler; a
/// right press then leaves the shared model alone. A new declaration on the same target works,
/// and the old one's late cleanup does not take it away.
test "R4 a released context menu declaration takes its handler and leaves a new one working" {
  let f = layered_fx()
  let old = f.scope.child()
  let b = f.ui.button(f.scope, f.root, 10UL, () => "Target", () => ())
  let m = f.scope.signal(@widgets.MenuModel::closed())
  let picks : Array[UInt32] = []
  assert_true(
    f.ui.context_menu(old, b, 100UL, m, nested_items, c => picks.push(c)),
  )
  f.frame()
  let r = f.key_rect(10UL)
  old.dispose()
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down, button=Secondary)
  f.frame()
  assert_false(m.peek().is_open())
  assert_false(menu_open_in(f))
  // A newer declaration, then the older one's scope goes again: the new one stays.
  let older = f.scope.child()
  assert_true(
    f.ui.context_menu(older, b, 100UL, m, nested_items, c => picks.push(c)),
  )
  let newer = f.scope.child()
  assert_true(
    f.ui.context_menu(newer, b, 100UL, m, nested_items, c => {
      picks.push(c + 100U)
    }),
  )
  older.dispose()
  f.frame()
  f.driver.push_pointer(r.x + 5.0, r.y + 5.0, Down, button=Secondary)
  f.frame()
  assert_true(m.peek().is_open())
  assert_true(menu_open_in(f))
  f.step_key(@engine.vk_return)
  assert_eq(picks, [110U])
}

///|
/// D1b3 review R20 (rule J2): the target goes while its context menu is open. The menu and its
/// submenu leave, Return runs nothing and neither callback hears it; the model is left as it is.
/// The target built again with a new declaration opens its menu as before.
test "R20 a context menu whose target is disposed closes without a callback" {
  let f = layered_fx()
  let m = f.scope.signal(@widgets.MenuModel::closed())
  let picks : Array[UInt32] = []
  let closed = Ref(0)
  let target_scope = f.scope.child()
  let b = f.ui.button(target_scope, f.root, 10UL, () => "Topic", () => ())
  assert_true(
    f.ui.context_menu(f.scope, b, 100UL, m, nested_items, c => picks.push(c), on_close=() => {
      closed.val += 1
    }),
  )
  f.frame()
  let r = f.key_rect(10UL)
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down, button=Secondary)
  f.frame()
  f.step_key(@engine.vk_down)
  f.step_key(@engine.vk_right)
  assert_eq(m.peek().levels.length(), 2)
  target_scope.dispose()
  f.frame()
  assert_false(menu_open_in(f))
  f.step_key(@engine.vk_return)
  f.step_key(@engine.vk_escape)
  assert_eq(picks, [])
  assert_eq(closed.val, 0)
  assert_eq(m.peek().levels.length(), 2)
  // The application closes its model and builds the target again.
  m.set(@widgets.MenuModel::closed())
  let again = f.scope.child()
  let b2 = f.ui.button(again, f.root, 10UL, () => "Topic", () => ())
  assert_true(
    f.ui.context_menu(again, b2, 100UL, m, nested_items, c => picks.push(c)),
  )
  f.frame()
  let r2 = f.key_rect(10UL)
  f.driver.push_pointer(r2.x + 3.0, r2.y + 3.0, Down, button=Secondary)
  f.frame()
  assert_true(menu_open_in(f))
  f.step_key(@engine.vk_return)
  assert_eq(picks, [10U])
}

///|
/// D1b3 review R15 (rule J1): a menu and a toast declared for a layered root never show on the
/// root that replaces it, and the old menu's callback never runs; the new root's own declarations
/// open as usual.
test "R15 declarations of a replaced layered root stay off the new root" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let old = d.root_scope().child()
  let current = d.root_scope().child()
  let main = d.mount_layered_root_in(old, 1UL).unwrap()
  let ui = @widgets.Ui::new(d, old)
  let m = old.signal(@widgets.MenuModel::closed())
  let toast = old.signal(0UL)
  let calls = Ref(0)
  ui.menu(
    old,
    m,
    nested_items,
    _ => calls.val += 1,
    placement=ViewportOffset(16.0, 16.0),
  )
  ui.toast(old, () => toast.get(), () => "stale toast")
  d.frame(shaper) |> ignore
  let _ = d.mount_layered_root_in(current, 2UL).unwrap()
  d.frame(shaper) |> ignore
  assert_false(main.is_alive())
  m.set(@widgets.menu_update(m.peek(), Open(100UL), nested_items).0)
  toast.set(30UL)
  d.frame(shaper) |> ignore
  let records = ax_view(d.encode_ax_packet_v7(1U).unwrap())
  assert_false(records.iter().any(n => n.role == 8U || n.role == 22U))
  d.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  assert_eq(calls.val, 0)
  // The new root declares its own menu and toast, which work.
  let ui2 = @widgets.Ui::new(d, current)
  let m2 = current.signal(@widgets.MenuModel::closed())
  let toast2 = current.signal(0UL)
  let picks : Array[UInt32] = []
  ui2.menu(
    current,
    m2,
    nested_items,
    c => picks.push(c),
    placement=ViewportOffset(16.0, 16.0),
  )
  ui2.toast(current, () => toast2.get(), () => "fresh toast")
  m2.set(@widgets.menu_update(m2.peek(), Open(100UL), nested_items).0)
  toast2.set(31UL)
  d.frame(shaper) |> ignore
  d.frame(shaper) |> ignore
  let fresh = ax_view(d.encode_ax_packet_v7(1U).unwrap())
  assert_true(fresh.iter().any(n => n.role == 8U))
  assert_true(fresh.iter().any(n => n.role == 22U && n.label == "fresh toast"))
  d.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  assert_eq(picks, [10U])
  assert_eq(calls.val, 0)
  old.dispose()
  d.frame(shaper) |> ignore
  assert_true(
    ax_view(d.encode_ax_packet_v7(1U).unwrap())
    .iter()
    .any(n => n.role == 22U && n.label == "fresh toast"),
  )
}
