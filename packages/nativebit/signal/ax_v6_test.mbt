///|
let ax_v6_nan : Float = {
  let zero : Float = 0.0
  zero / zero
}

///|
/// Role, wire role, node flags and row_index of the v6 packet, then role, flags and row_index of
/// the v5 one, for a node that is enabled, focusable and has a click.
let ax_v6_cases : Array[(@signal.AxRole, UInt32, UInt32, Int32, UInt32, UInt32)] = [
  (Link, 25U, 0x205U, -1, 2U, 0x005U),
  (ToggleButton(false), 26U, 0x205U, -1, 2U, 0x005U),
  (ToggleButton(true), 26U, 0x245U, -1, 2U, 0x005U),
  (Disclosure(false), 27U, 0x205U, -1, 2U, 0x005U),
  (Disclosure(true), 27U, 0x305U, -1, 2U, 0x005U),
  (Slider(0.0), 28U, 0x201U, 0, 1U, 0x005U),
  (Slider(0.12345), 28U, 0x201U, 1235, 1U, 0x005U),
  (Slider(2.0), 28U, 0x201U, 10000, 1U, 0x005U),
  (Slider(-1.0), 28U, 0x201U, 0, 1U, 0x005U),
  (Slider(ax_v6_nan), 28U, 0x201U, 0, 1U, 0x005U),
  (ProgressBar(None), 29U, 0x001U, -1, 1U, 0x005U),
  (ProgressBar(Some(0.5)), 29U, 0x001U, 5000, 1U, 0x005U),
  (Separator, 30U, 0x001U, -1, 1U, 0x005U),
  (Toolbar, 31U, 0x001U, -1, 1U, 0x005U),
  (MenuBar, 32U, 0x001U, -1, 1U, 0x005U),
  (Image, 33U, 0x001U, -1, 1U, 0x005U),
  (Heading(3), 34U, 0x001U, 3, 5U, 0x005U),
  (Heading(0), 34U, 0x001U, 1, 5U, 0x005U),
  (Tree, 35U, 0x201U, -1, 19U, 0x005U),
  (
    TreeItem({ level: 2, selected: false, active: true, expanded: None, }),
    36U,
    0x605U,
    2,
    20U,
    0x405U,
  ),
  (
    TreeItem({ level: 1, selected: true, active: false, expanded: Some(false), }),
    36U,
    0x1285U,
    1,
    20U,
    0x085U,
  ),
  (
    TreeItem({ level: 1, selected: false, active: false, expanded: Some(true), }),
    36U,
    0x1305U,
    1,
    20U,
    0x005U,
  ),
]

///|
fn ax_v6_fixture() -> (@signal.SceneDriver, @signal.NodeHandle) {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let node = @signal.NodeHandle::text(
    driver.root_scope(),
    driver.scene(),
    2UL,
    "Text",
  )
  assert_true(root.append(node)) catch {
    _ => panic()
  }
  driver.scene().set_control_flags(node.id(), @engine.ctrl_focusable) |> ignore
  (driver, node)
}

///|
test "each v6 role is published as itself in v6 and as its older role in v5" {
  let (driver, node) = ax_v6_fixture()
  assert_true(driver.on_action(node, () => ()))
  assert_true(driver.on_ax_expand(node, _ => ()))
  let shaper = @engine.DeterministicMetricsShaper::new()
  for i, c in ax_v6_cases {
    let (role, code, flags, row_index, old_code, old_flags) = c
    assert_true(driver.set_ax_role(node, Some(role)))
    driver.frame(shaper) |> ignore
    let v6 = driver.encode_ax_packet_v6(1U).unwrap()
    assert_true(@host.decode_nbax_v6(v6) is Ok(_))
    let (nodes, _) = ax_view(v6)
    let n = nodes[ax_find(nodes, node.id())]
    assert_eq((i, n.role, n.flags, n.row_index), (i, code, flags, row_index))
    let v5 = driver.encode_ax_packet_v5(1U).unwrap()
    assert_true(@host.decode_nbax_v5(v5) is Ok(_))
    let (nodes, _) = ax_view(v5)
    let n = nodes[ax_find(nodes, node.id())]
    assert_eq((i, n.role, n.flags, n.row_index), (i, old_code, old_flags, -1))
  }
}

///|
test "a v6 packet names content roles from their text and keeps a progress value" {
  let (driver, node) = ax_v6_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(driver.set_ax_value(node, "42%"))
  let read = (role : @signal.AxRole) => {
    driver.set_ax_role(node, Some(role)) |> ignore
    let (nodes, _) = ax_view(driver.encode_ax_packet_v6(1U).unwrap())
    let n = nodes[ax_find(nodes, node.id())]
    (n.label, n.value)
  }
  assert_eq(read(ProgressBar(Some(0.42))), ("", "42%"))
  assert_eq(read(Slider(0.42)), ("", "42%"))
  assert_eq(read(Image), ("", ""))
  assert_eq(read(Heading(2)).0, "Text")
  assert_eq(read(Link).0, "Text")
  // Disabled: only the state that is no offer to act is left.
  driver.scene().set_control_flags(node.id(), @engine.ctrl_disabled) |> ignore
  driver.frame(shaper) |> ignore
  let item : @signal.AxTreeItem = {
    level: 1,
    selected: true,
    active: true,
    expanded: Some(true),
  }
  driver.set_ax_role(node, Some(TreeItem(item))) |> ignore
  assert_true(driver.on_ax_expand(node, _ => ()))
  let bytes = driver.encode_ax_packet_v6(1U).unwrap()
  assert_true(@host.decode_nbax_v6(bytes) is Ok(_))
  let (nodes, _) = ax_view(bytes)
  assert_eq(nodes[ax_find(nodes, node.id())].flags & 0x1FCFU, 0x1180U)
}

///|
test "AX Expand acts on the record the published row showed" {
  let (driver, node) = ax_v6_fixture()
  let mut record = 7UL
  let seen : Array[(UInt64?, Bool)] = []
  assert_true(driver.bind_record_key(node, () => Some(record)))
  assert_true(
    driver.on_ax_expand(node, open => seen.push((driver.input_record(), open))),
  )
  let item : @signal.AxTreeItem = {
    level: 1,
    selected: false,
    active: false,
    expanded: Some(false),
  }
  assert_true(driver.set_ax_role(node, Some(TreeItem(item))))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.encode_ax_packet_v6(1U) |> ignore
  record = 8UL
  assert_true(driver.push_ax_action(4, node.key()))
  assert_true(driver.push_ax_action(5, node.key()))
  assert_eq(seen, [(Some(7UL), true), (Some(7UL), false)])
}

///|
test "AX Increment and Decrement step a control without moving focus" {
  let (driver, node) = ax_v6_fixture()
  let steps : Array[Int32] = []
  assert_true(driver.on_ax_step(node, by => steps.push(by)))
  assert_true(driver.set_ax_role(node, Some(Slider(0.5))))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  // Nothing published yet: no node may be named.
  assert_false(driver.push_ax_action(6, node.key()))
  driver.encode_ax_packet_v6(1U) |> ignore
  assert_true(driver.push_ax_action(6, node.key()))
  assert_true(driver.push_ax_action(7, node.key()))
  assert_eq(steps, [1, -1])
  let (_, focused) = ax_view(driver.encode_ax_packet_v6(2U).unwrap())
  assert_eq(focused, -1)
  // A control with no step handler, and a disabled one, answer neither.
  assert_false(driver.push_ax_action(4, node.key()))
  driver.scene().set_control_flags(node.id(), @engine.ctrl_disabled) |> ignore
  assert_false(driver.push_ax_action(6, node.key()))
  assert_eq(steps, [1, -1])
}
