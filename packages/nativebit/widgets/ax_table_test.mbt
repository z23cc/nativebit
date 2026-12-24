///|
test "description and column-major table group names and values by row" {
  let f = fx()
  f.ui.description_list(f.scope, f.root, [("Name", () => "Ada")]) |> ignore
  f.ui.table(
    f.scope,
    f.root,
    80UL,
    [
      { title: "Key", width: Content, align: Start, },
      { title: "Value", width: Content, align: Start, },
    ],
    1,
    (_, j) => if j == 0 { "Team" } else { "Engine" },
  )
  |> ignore
  let packet = f.ax()
  for pair in [("Name", "Ada"), ("Team", "Engine")] {
    let k = packet.search_by(n => n.role == 41U && n.label == pair.0).unwrap()
    let v = packet.search_by(n => n.role == 42U && n.label == pair.1).unwrap()
    let row = packet[k].parent_idx
    assert_eq(packet[v].parent_idx, row)
    assert_eq(packet[row].role, 39U)
    let table = packet[packet[row].parent_idx]
    assert_eq((table.role, table.row_count), (38U, 2))
    assert_eq((packet[k].row_count, packet[v].row_count), (1, 2))
  }
}

///|
test "number input exposes a spin button that can actually step" {
  let unlimited = number_fixture()
  assert_eq(unlimited.f.ax_of(unlimited.field).row_count, 3)
  let n = number_fixture(initial=4.5, step=0.5, min=0.0, max=5.0)
  let field = n.f.ax_of(n.field)
  assert_eq(field.role, 45U)
  assert_true(has(field.flags, 0x2000U))
  assert_true(n.f.driver.push_ax_action_packed(6, field.packed))
  assert_eq(n.value.get(), 5.0)
}

///|
test "grid keeps the keyboard owner and active row in its AX record" {
  let g = make_grid()
  let body = g.grid.body.node()
  let f = g.f
  f.frame()
  let record = f.ax().filter(n => n.role == 37U)[0]
  assert_true(has(record.flags, 0x200U))
  assert_true(f.driver.push_ax_action_packed(2, record.packed))
  f.frame()
  assert_eq(f.focused(), body.id())
  for key in [@engine.vk_down, @engine.vk_down, @engine.vk_return] {
    f.press(key) |> ignore
    f.frame()
    let bytes = f.driver.encode_ax_packet_v7(2U).unwrap()
    let nodes = ax_view(bytes)
    let focus = ax_i32(bytes, 12)
    assert_true(focus >= 0 && nodes[focus].role == 37U)
    assert_true(
      nodes.any(n => {
        n.parent_idx == focus && n.role == 39U && has(n.flags, ax_active)
      }),
    )
  }
}

///|
test "required accordion open header keeps runtime focus and arrow navigation" {
  let f = fx()
  let open = f.scope.signal([12UL])
  let items = [12UL, 13UL, 14UL].map(k => {
    @widgets.AccordionItem::new(k, "Section", (s, b) => {
      f.ui.text(s, b, () => "body", size=12.0, color=p => p.text_primary)
      |> ignore
    })
  })
  f.ui.accordion(
    f.scope,
    f.root,
    5UL,
    "FAQ",
    items,
    () => open.get(),
    n => open.set(n),
    collapsible=false,
  )
  |> ignore
  f.frame()
  assert_true(f.driver.focus_id(f.scene().find_unique_by_key(13UL)))
  f.frame()
  f.step_key(@engine.vk_return)
  assert_true(f.on(13UL))
  assert_false(has(f.ax_by_key(13UL).flags, ax_enabled))
  f.step_key(@engine.vk_down)
  assert_true(f.on(14UL))
}

///|
test "announcement serials survive retries and a modal, including hidden changes" {
  let f = layered_fx()
  let open = f.scope.signal(false)
  let message = f.scope.signal("Ready")
  let st = f.ui.text(f.scope, f.root, () => message.get(), size=12.0, color=p => {
    p.text_primary
  })
  f.driver.set_ax_role(st, Some(Status)) |> ignore
  f.ui.dialog(
    f.scope,
    30UL,
    () => open.get(),
    "Settings",
    (s, m) => f.ui.button(s, m, 31UL, () => "OK", () => ()) |> ignore,
    _ => open.set(false),
  )
  |> ignore
  let stamps = fn(b : FixedArray[Byte]) {
    ax_view(b).filter(n => n.role == 22U).map(n => n.row_count)
  }
  f.frame()
  let send = fn(rev : UInt32) {
    stamps(f.driver.encode_ax_publish_packet_v7(rev).unwrap().bytes)
  }
  assert_eq(send(1U), [1])
  assert_eq(send(2U), [1])
  f.driver.ax_published()
  for i in 1..<3 {
    open.set(true)
    f.frame()
    assert_eq(send(3U), [])
    f.driver.ax_published()
    if i == 2 {
      message.set("Changed")
    }
    open.set(false)
    f.frame()
    assert_eq(send(4U), [i])
    f.driver.ax_published()
  }
  assert_eq(
    stamps(
      f.driver.encode_ax_publish_packet_v7(5U, baseline=true).unwrap().bytes,
    ),
    [0],
  )
  f.driver.ax_published()
  assert_eq(send(6U), [0])
  message.set("Again")
  f.frame()
  assert_eq(send(7U), [3])
  f.driver.ax_published()
  open.set(true)
  f.frame()
  assert_eq(
    stamps(
      f.driver.encode_ax_publish_packet_v7(8U, baseline=true).unwrap().bytes,
    ),
    [],
  )
  f.driver.ax_published()
  open.set(false)
  f.frame()
  assert_eq(send(9U), [0])
}

///|
test "a second passive virtual list keeps the grid's first keyboard owner" {
  let f = fx()
  let grid = f.ui.surface(f.scope, f.root, key=12UL)
  assert_true(f.driver.set_ax_role(grid, Some(Grid(4, 1))))
  for key in [13UL, 14UL] {
    let list = @signal.mount_virtual_list(
      f.scope,
      grid,
      key,
      row_h=20.0,
      viewport_h=80.0,
      () => 4,
      (_, _, _) => (),
    )
    if key == 14UL {
      list.node().bind_control_flags(() => @engine.ctrl_virtual_list)
    }
    f.driver.track_virtual_list(list)
  }
  f.settle_layout()
  let grid = f.ax().filter(n => n.role == 37U)[0]
  assert_true(has(grid.flags, 0x200U))
  assert_true(f.driver.push_ax_action_packed(2, grid.packed))
  f.frame()
  assert_true(f.on(13UL))
}
