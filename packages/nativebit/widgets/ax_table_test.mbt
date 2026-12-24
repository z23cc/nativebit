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
  let n = number_fixture(initial=4.5, step=0.5, min=0.0, max=5.0)
  let field = n.f.ax_of(n.field)
  assert_eq(field.role, 45U)
  assert_true(has(field.flags, 0x2000U))
  assert_true(n.f.driver.push_ax_action_packed(6, field.packed))
  assert_eq(n.value.get(), 5.0)
}
