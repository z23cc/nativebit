///|
fn make_list(
  f : Fx,
  total~ : Int32 = 24,
  rows_seen~ : Array[Int32] = [],
) -> (@signal.VirtualListHandle, @signal.Signal[Int32], @signal.Signal[Int32]) {
  let active = f.scope.signal(0)
  let selected = f.scope.signal(0)
  let list = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => total,
    viewport_h=140.0,
    active~,
    selected~,
    (sc, row, i, state) => {
      rows_seen.push(i)
      let _ = sc
      let _ = row
      let _ = state
    },
    label="Accent colors",
  )
  (list, active, selected)
}

///|
test "list mounts only the visible window and starts the cursor on the active row" {
  let f = fx()
  let (list, active, _) = make_list(f)
  f.frame()
  assert_eq(f.driver.list_cursor(list), 0)
  assert_eq(active.get(), 0)
  assert_true(list.mounted_rows() < 24)
  assert_eq(list.total_rows(), 24)
  let rec = f.ax_of(list.node())
  assert_eq(rec.role, 6U)
  assert_eq(rec.label, "Accent colors")
}

///|
test "arrow keys move the active row, scroll it into view and Return selects it" {
  let f = fx()
  let activated : Array[Int32] = []
  let active = f.scope.signal(0)
  let selected = f.scope.signal(0)
  let list = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => 24,
    viewport_h=140.0,
    active~,
    selected~,
    (_, _, _, _) => (),
    on_activate=row => activated.push(row),
  )
  f.frame()
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(list.node()))
  assert_eq(f.press(@engine.vk_down), L1a)
  assert_eq(active.get(), 1)
  for _ in 0..<19 {
    f.press(@engine.vk_down) |> ignore
  }
  assert_eq(active.get(), 20)
  f.frame()
  let (first, last) = list.window()
  assert_true(first > 0 && last > 20)
  assert_eq(f.press(@engine.vk_return), L2_5)
  assert_eq(selected.get(), 20)
  assert_eq(activated, [20])
  assert_eq(f.press(@engine.vk_up), L1a)
  assert_eq(active.get(), 19)
  assert_eq(selected.get(), 20)
  // The cursor stops at the ends.
  for _ in 0..<40 {
    f.press(@engine.vk_up) |> ignore
  }
  assert_eq(active.get(), 0)
}

///|
test "a click on a row selects it and puts the cursor there" {
  let f = fx()
  let (list, active, selected) = make_list(f)
  f.frame()
  let id = list.row_id(2).unwrap()
  let r = f.scene().abs_rect(id).unwrap()
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Up)
  assert_eq(selected.get(), 2)
  assert_eq(active.get(), 2)
  assert_eq(f.driver.list_cursor(list), 2)
  assert_eq(f.press(@engine.vk_down), L1a)
  assert_eq(active.get(), 3)
}

///|
test "a row builder reads the active and selected state reactively" {
  let f = fx()
  let seen : Array[String] = []
  let active = f.scope.signal(0)
  let selected = f.scope.signal(1)
  let _ = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => 4,
    viewport_h=140.0,
    active~,
    selected~,
    (sc, _, i, state) => {
      if i == 1 {
        sc.effect(() => seen.push("\{(state.active)()}/\{(state.selected)()}"))
      }
    },
  )
  f.frame()
  assert_eq(seen[seen.length() - 1], "false/true")
  seen.clear()
  active.set(1)
  f.frame()
  selected.set(2)
  f.frame()
  assert_eq(seen, ["true/true", "true/false"])
}

///|
test "Return commits the row an external active change moved to" {
  let f = fx()
  let active = f.scope.signal(0)
  let selected = f.scope.signal(0)
  let _ = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => 24,
    viewport_h=140.0,
    active~,
    selected~,
    (_, _, _, _) => (),
  )
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  active.set(7)
  f.frame()
  assert_eq(f.press(@engine.vk_return), L2_5)
  assert_eq(selected.get(), 7)
  assert_eq(f.press(@engine.vk_down), L1a)
  assert_eq(active.get(), 8)
}

///|
test "the cursor comes back inside a list whose data shrinks" {
  let f = fx()
  let total = f.scope.signal(24)
  let active = f.scope.signal(0)
  let selected = f.scope.signal(0)
  let list = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => total.get(),
    viewport_h=140.0,
    active~,
    selected~,
    (_, _, _, _) => (),
  )
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  active.set(20)
  f.frame()
  total.set(5)
  f.frame()
  // `active` keeps the last write; the cursor row is read held inside the list.
  assert_eq(active.get(), 20)
  assert_eq(f.driver.list_cursor(list), 4)
  assert_eq(f.press(@engine.vk_return), L2_5)
  assert_eq(selected.get(), 4)
}

///|
test "a disabled list's rows are neither enabled nor pressable and a press cannot select" {
  let f = fx()
  let enabled = f.scope.signal(false)
  let active = f.scope.signal(0)
  let selected = f.scope.signal(0)
  let list = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => 6,
    viewport_h=140.0,
    active~,
    selected~,
    (_, _, _, _) => (),
    enabled=() => enabled.get(),
  )
  f.frame()
  let rows = f.ax().filter(r => r.role == 7U)
  assert_true(rows.length() > 0)
  for r in rows {
    assert_false(has_any(r.flags, ax_enabled | ax_press))
  }
  assert_false(f.driver.push_ax_action_packed(1, rows[2].packed))
  let id = list.row_id(3).unwrap()
  let r = f.scene().abs_rect(id).unwrap()
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Down)
  f.driver.push_pointer(r.x + 3.0, r.y + 3.0, Up)
  assert_eq(selected.get(), 0)
  enabled.set(true)
  f.frame()
  for r in f.ax().filter(r => r.role == 7U) {
    assert_true(has(r.flags, ax_enabled | ax_press))
  }
}

///|
test "a list whose initial active row is out of the window takes Return, and so after scrolling away" {
  let f = fx()
  let active = f.scope.signal(50)
  let selected = f.scope.signal(0)
  let _ = f.ui.list(
    f.scope,
    f.root,
    8UL,
    () => 80,
    viewport_h=140.0,
    active~,
    selected~,
    (_, _, _, _) => (),
  )
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  assert_eq(f.press(@engine.vk_return), L2_5)
  assert_eq(selected.get(), 50)
  for _ in 0..<20 {
    f.press(@engine.vk_down) |> ignore
  }
  assert_eq(f.press(@engine.vk_return), L2_5)
  assert_eq(selected.get(), 70)
}

///|
test "rows of a list disabled on its own node are disabled and do not press" {
  let f = fx()
  let (list, _, selected) = make_list(f)
  list
  .node()
  .bind_control_flags(() => @engine.ctrl_disabled | @engine.ctrl_virtual_list)
  f.frame()
  let row = list.row_id(1).unwrap()
  let packed = (row.gen.to_uint64() << 32) | row.idx.to_uint64()
  let rec = f.ax().filter(x => x.packed == packed)[0]
  assert_eq(rec.flags & 5U, 0U)
  f.driver.push_ax_action_packed(1, packed) |> ignore
  let r = f.scene().abs_rect(row).unwrap()
  f.driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  f.driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(selected.peek(), 0)
}

///|
test "a cleared active row is not committed by Return" {
  let f = fx()
  let (list, active, selected) = make_list(f)
  f.frame()
  f.press(@engine.vk_tab) |> ignore
  active.set(3)
  f.frame()
  active.set(-1)
  f.frame()
  assert_eq(f.driver.list_cursor(list), -1)
  f.press(@engine.vk_return) |> ignore
  assert_eq(selected.peek(), 0)
  assert_eq(active.peek(), -1)
}

///|
test "clearing the cursor through the list cancels the reveal waiting before layout" {
  let f = fx()
  let (list, _, _) = make_list(f, total=500)
  f.driver.set_list_cursor(list, 400)
  f.driver.set_list_cursor(list, -1)
  f.frame()
  assert_eq(f.driver.list_cursor(list), -1)
  assert_eq(list.window().0, 0)
}

///|
test "virtual AX rows keep their position in the full collection" {
  let f = fx()
  let (list, _, _) = make_list(f, total=10000)
  f.frame()
  f.driver.set_list_cursor(list, 4999)
  list.reveal_row(4999) |> ignore
  f.frame()
  let packet = f.driver.encode_ax_packet_v7(1U).unwrap()
  let rows = ax_view(packet)
  let i = rows.search_by(r => r.role == 7U && r.row_index == 5000).unwrap()
  assert_eq(ax_i32(packet, 32 + i * 72 + 64), 10000)
  assert_true(rows.length() < 100)
}
