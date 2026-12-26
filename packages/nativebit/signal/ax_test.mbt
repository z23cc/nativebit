///|
fn ax_u32(b : FixedArray[Byte], off : Int32) -> UInt32 {
  b[off].to_uint() |
  (b[off + 1].to_uint() << 8) |
  (b[off + 2].to_uint() << 16) |
  (b[off + 3].to_uint() << 24)
}

///|
fn ax_i32(b : FixedArray[Byte], off : Int32) -> Int32 {
  ax_u32(b, off).reinterpret_as_int()
}

///|
fn ax_utf16(b : FixedArray[Byte], off : Int32, cu : Int32) -> String {
  let sb = StringBuilder()
  for i in 0..<cu {
    let lo = b[off + 2 * i].to_int()
    let hi = b[off + 2 * i + 1].to_int()
    sb.write_char(Int32::unsafe_to_char(lo | (hi << 8)))
  }
  sb.to_string()
}

///|
/// The fields of one record the tests look at.
priv struct AxView {
  packed : UInt64
  parent : Int32
  role : UInt32
  flags : UInt32
  label : String
  value : String
  row_index : Int32
  row_count : Int32
}

///|
fn ax_view(b : FixedArray[Byte]) -> (Array[AxView], Int32) {
  assert_eq(ax_u32(b, 0), 0x5841424EU) catch {
    _ => panic()
  }
  let n = ax_i32(b, 16)
  let pool = ax_i32(b, 20)
  let out = []
  for i in 0..<n {
    let r = 32 + i * 72
    out.push({
      packed: ax_u32(b, r).to_uint64() | (ax_u32(b, r + 4).to_uint64() << 32),
      parent: ax_i32(b, r + 8),
      role: ax_u32(b, r + 12),
      flags: ax_u32(b, r + 56),
      label: ax_utf16(b, pool + ax_i32(b, r + 32), ax_i32(b, r + 36)),
      value: ax_utf16(b, pool + ax_i32(b, r + 40), ax_i32(b, r + 44)),
      row_index: ax_i32(b, r + 60),
      row_count: ax_i32(b, r + 64),
    })
  }
  (out, ax_i32(b, 12))
}

///|
fn ax_find(nodes : Array[AxView], id : @engine.StableId) -> Int32 {
  let pk = (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
  nodes.search_by(n => n.packed == pk).unwrap_or(-1)
}

///|
fn ax_bytes_contain(b : FixedArray[Byte], s : String) -> Bool {
  let needle : Array[Byte] = []
  for i in 0..<s.length() {
    let cu = s.code_unit_at(i).to_int()
    needle.push((cu & 0xFF).to_byte())
    needle.push((cu >> 8).to_byte())
  }
  for start in 0..<(b.length() - needle.length() + 1) {
    let mut hit = true
    for j in 0..<needle.length() {
      if b[start + j] != needle[j] {
        hit = false
        break
      }
    }
    if hit {
      return true
    }
  }
  false
}

///|
fn ax_row() -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0))
}

///|
test "a row of a list that is only a box is left out, unless it takes input" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let list = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=ax_row(),
  )
  assert_true(root.append(list))
  list.bind_control_flags(() => @engine.ctrl_virtual_list)
  let rows = Array::makei(3, i => {
    let row = @signal.NodeHandle::box(
      root.scope(),
      d.scene(),
      3UL + i.to_uint64(),
      layout=ax_row(),
    )
    ignore(list.append(row))
    ignore(d.set_ax_role(row, Some(Group)))
    ignore(
      row.append(
        @signal.NodeHandle::text(root.scope(), d.scene(), 10UL, "Row \{i}"),
      ),
    )
    row
  })
  rows[1].bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(d.on_action(rows[2], () => ()))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  assert_true(d.focus_id(rows[1].id()))
  ignore(d.frame(shaper))
  let (nodes, focus) = ax_view(d.encode_ax_packet_v7(1U).unwrap())
  let at = rows.map(row => ax_find(nodes, row.id()))
  assert_eq(at[0], -1)
  assert_true(at[1] >= 0 && at[2] >= 0)
  assert_eq(focus, at[1])
  // The text of the box that is left out is still there.
  assert_eq(nodes.filter(n => n.label == "Row 0").length(), 1)
}

///|
test "NBAX v5 describes only an accepted tree, and never a secret's plaintext" {
  let (_, driver) = sig_driver()
  assert_true(driver.encode_ax_packet_v7(1U) is None)
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let title = @signal.NodeHandle::text(scope, driver.scene(), 2UL, "Tasks")
  assert_true(root.append(title))
  let save = @signal.NodeHandle::text(scope, driver.scene(), 3UL, "Save")
  assert_true(root.append(save))
  assert_true(driver.register_action(save, 7))
  let buf = @signal.TextBuffer::new(scope, initial="Fix login")
  let field = driver
    .mount_text_field(scope, root, 4UL, buf, layout=ax_row())
    .unwrap()
  let secret = @signal.SecretBuffer::new(scope)
  let secret_node = driver
    .mount_secret_field(scope, root, 5UL, secret, layout=ax_row())
    .unwrap()
  // Nothing accepted yet.
  assert_true(driver.encode_ax_packet_v7(1U) is None)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  driver.scene().try_restore_focus(secret_node.id(), 300.0, 400.0) |> ignore
  assert_eq(driver.push_key(@signal.KeyInput::text("hunter2")), L1)
  assert_true(driver.frame(shaper) is Staged(_))
  let bytes = driver.encode_ax_packet_v7(0x40000005U).unwrap()
  let packet = driver.encode_ax_publish_packet_v7(0x40000005U).unwrap()
  assert_eq(packet.bytes, bytes)
  assert_eq(packet.rev, 5U)
  assert_false(packet.tree_truncated)
  assert_false(packet.str_truncated)
  assert_true(packet.external_values.is_empty())
  assert_true(packet.next_published_values.is_empty())
  assert_eq(bytes[4], b'\x07')
  assert_eq(bytes[6], b'\x20')
  assert_eq(ax_u32(bytes, 8), driver.scene().accepted_frame_id())
  assert_eq(ax_u32(bytes, 24).reinterpret_as_int(), bytes.length())
  // The revision is masked to 30 bits.
  assert_eq(ax_u32(bytes, 28), 5U)
  let (nodes, focused) = ax_view(bytes)
  assert_eq(nodes[0].role, 1U)
  assert_eq(nodes[0].parent, -1)
  let t = ax_find(nodes, title.id())
  assert_eq(nodes[t].role, 5U)
  assert_eq(nodes[t].label, "Tasks")
  let b = ax_find(nodes, save.id())
  assert_eq(nodes[b].role, 2U)
  assert_eq(nodes[b].label, "Save")
  assert_eq(nodes[b].flags, 1U | 4U)
  let f = ax_find(nodes, field.id())
  assert_eq(nodes[f].role, 3U)
  assert_eq(nodes[f].value, "Fix login")
  assert_eq(nodes[f].label, "")
  // Enabled, settable, inline value.
  assert_eq(nodes[f].flags, 1U | 8U | (1U << 4))
  let s = ax_find(nodes, secret_node.id())
  assert_eq(nodes[s].role, 3U)
  assert_eq(nodes[s].value, "•••••••")
  assert_eq(focused, s)
  assert_eq(nodes[s].flags, 0x40000U | 1U | 2U | 8U | (1U << 4))
  assert_true(@host.decode_nbax_v7(bytes) is Ok(_))
  assert_false(ax_bytes_contain(bytes, "hunter2"))
  assert_eq(secret.with_plaintext(p => p), "hunter2")
  // A changed title cannot be published until the window accepts it.
  driver.scene().set_text(title.id(), "Tasks (1)") |> ignore
  assert_true(driver.encode_ax_packet_v7(2U) is None)
  assert_true(
    driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => Retry)
    is Staged(Retry),
  )
  assert_true(driver.encode_ax_packet_v7(2U) is None)
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let (after, _) = ax_view(driver.encode_ax_packet_v7(0U).unwrap())
  assert_eq(after[ax_find(after, title.id())].label, "Tasks (1)")
}

///|
test "NBAX v5 invalid state, check boxes and error messages follow the annotations" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let early = @signal.NodeHandle::text(scope, driver.scene(), 9UL, "Too early")
  assert_true(root.append(early))
  let field = driver
    .mount_text_field(
      scope,
      root,
      4UL,
      @signal.TextBuffer::new(scope, initial="x"),
      layout=ax_row(),
    )
    .unwrap()
  let check = @signal.NodeHandle::text(scope, driver.scene(), 6UL, "[x]")
  assert_true(root.append(check))
  assert_true(driver.register_action(check, 8))
  driver.scene().set_control_flags(check.id(), @engine.ctrl_focusable) |> ignore
  let err = @signal.NodeHandle::text(scope, driver.scene(), 7UL, "Required")
  assert_true(root.append(err))
  let rev0 = driver.ax_revision()
  assert_true(driver.set_ax_invalid(field, true))
  assert_true(driver.set_ax_role(check, Some(CheckBox(true))))
  assert_true(driver.set_ax_error_message(err, Some(field)))
  assert_true(driver.set_ax_error_message(early, Some(field)))
  assert_true(driver.set_ax_label(check, "Needs review"))
  assert_eq(driver.ax_revision(), rev0 + 5)
  // Equal writes are not changes.
  assert_true(driver.set_ax_invalid(field, true))
  assert_eq(driver.ax_revision(), rev0 + 5)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let (nodes, _) = ax_view(driver.encode_ax_packet_v7(3U).unwrap())
  let f = ax_find(nodes, field.id())
  assert_eq(nodes[f].flags & 2048U, 2048U)
  let c = ax_find(nodes, check.id())
  assert_eq(nodes[c].role, 11U)
  assert_eq(nodes[c].label, "Needs review")
  assert_eq(nodes[c].flags, 1U | 4U | 64U | 512U)
  let e = ax_find(nodes, err.id())
  assert_eq(nodes[e].role, 24U)
  assert_eq(nodes[e].row_index, f)
  // A passive role carries only the enabled bit and no value.
  assert_eq(nodes[e].flags, 1U)
  // The relation must point backwards: an error before its control has none.
  let x = ax_find(nodes, early.id())
  assert_eq(nodes[x].role, 24U)
  assert_eq(nodes[x].row_index, -1)
  // Valid again: the relation is dropped with the invalid bit.
  assert_true(driver.set_ax_invalid(field, false))
  assert_true(driver.set_ax_role(check, Some(CheckBox(false))))
  let (valid, _) = ax_view(driver.encode_ax_packet_v7(4U).unwrap())
  assert_eq(valid[ax_find(valid, field.id())].flags & 2048U, 0U)
  assert_eq(valid[ax_find(valid, err.id())].row_index, -1)
  assert_eq(valid[ax_find(valid, check.id())].flags & 64U, 0U)
  // `None` gives the node back to inference.
  assert_true(driver.set_ax_error_message(err, None))
  let (plain, _) = ax_view(driver.encode_ax_packet_v7(5U).unwrap())
  assert_eq(plain[ax_find(plain, err.id())].role, 5U)
}

///|
test "NBAX v5 drops hidden subtrees and annotations die with their scope" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let child = scope.child()
  let panel = @signal.NodeHandle::box(
    child,
    driver.scene(),
    10UL,
    layout=ax_row(),
  )
  assert_true(root.append(panel))
  let nested = @signal.NodeHandle::box(
    child,
    driver.scene(),
    12UL,
    layout=ax_row(),
  )
  assert_true(panel.append(nested))
  let inner = @signal.NodeHandle::text(child, driver.scene(), 11UL, "Inner")
  assert_true(nested.append(inner))
  assert_true(driver.set_ax_label(panel, "Panel"))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let (nodes, _) = ax_view(driver.encode_ax_packet_v7(1U).unwrap())
  let p = ax_find(nodes, panel.id())
  assert_eq(nodes[p].role, 1U)
  assert_eq(nodes[p].label, "Panel")
  assert_eq(nodes[ax_find(nodes, inner.id())].parent, p)
  assert_true(driver.set_hidden(panel, true))
  let (hidden, _) = ax_view(driver.encode_ax_packet_v7(2U).unwrap())
  assert_eq(ax_find(hidden, panel.id()), -1)
  assert_eq(ax_find(hidden, inner.id()), -1)
  assert_true(driver.set_hidden(nested, true))
  assert_true(driver.set_hidden(panel, false))
  let (inner_hidden, _) = ax_view(driver.encode_ax_packet_v7(3U).unwrap())
  assert_true(ax_find(inner_hidden, panel.id()) >= 0)
  assert_eq(ax_find(inner_hidden, inner.id()), -1)
  assert_true(driver.set_hidden(nested, false))
  assert_true(
    driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => Retry)
    is Staged(Retry),
  )
  assert_true(driver.set_ax_label(inner, "updated"))
  assert_true(driver.frame(shaper) is Staged(Accepted))
  let (updated, _) = ax_view(driver.encode_ax_packet_v7(0U).unwrap())
  assert_eq(updated[ax_find(updated, inner.id())].label, "updated")
  let rev = driver.ax_revision()
  child.dispose()
  // Both the panel and the inner label belong to the disposed scope.
  assert_eq(driver.ax_revision(), rev + 2)
}

///|
test "NBAX v5 suppresses the accepted frame when replay applies a deferred text edit" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope()
  let label = @signal.NodeHandle::text(scope, driver.scene(), 2UL, "Original")
  assert_true(root.append(label))
  let buffer = @signal.TextBuffer::new(scope)
  let field = driver
    .mount_text_field(scope, root, 3UL, buffer, layout=ax_row())
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(driver.scene().try_restore_focus(field.id(), 300.0, 400.0))
  assert_true(driver.scene().set_text(label.id(), "Renamed"))
  assert_true(
    driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => Retry)
    is Staged(Retry),
  )
  let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => {
    try! assert_eq(driver.push_key(@signal.KeyInput::text("deferred")), Queued)
    try! assert_eq(buffer.text(), "")
    try! assert_true(driver.encode_ax_packet_v7(1U) is None)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(buffer.text(), "deferred")
  if driver.encode_ax_packet_v7(2U) is Some(bytes) {
    let (nodes, _) = ax_view(bytes)
    let value = nodes[ax_find(nodes, field.id())].value
    fail(
      "expected no AX packet before the replayed edit is accepted; encoded value: \{value}",
    )
  }
  assert_true(driver.frame(shaper) is Staged(_))
  let (nodes, focused) = ax_view(driver.encode_ax_packet_v7(3U).unwrap())
  assert_eq(focused, ax_find(nodes, field.id()))
  assert_eq(nodes[focused].value, "deferred")
}

///|
test "NBAX v5 masks a supplementary-plane secret when blurred, cleared and disposed" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = root.scope().child()
  let secret = @signal.SecretBuffer::new(scope)
  let field = driver
    .mount_secret_field(scope, root, 6UL, secret, layout=ax_row())
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let plaintext = "前😀後"
  assert_true(secret.insert_text(plaintext))
  assert_true(driver.frame(shaper) is Staged(_))
  let bytes = driver.encode_ax_packet_v7(1U).unwrap()
  let (filled, focused) = ax_view(bytes)
  assert_eq(focused, -1)
  assert_eq(filled[ax_find(filled, field.id())].value, "•••")
  assert_false(ax_bytes_contain(bytes, plaintext))
  secret.clear()
  assert_true(driver.frame(shaper) is Staged(_))
  let (cleared, _) = ax_view(driver.encode_ax_packet_v7(2U).unwrap())
  assert_eq(cleared[ax_find(cleared, field.id())].value, "")
  assert_true(secret.insert_text(plaintext))
  scope.dispose()
  assert_true(driver.frame(shaper) is Staged(_))
  let bytes = driver.encode_ax_packet_v7(3U).unwrap()
  let (disposed, _) = ax_view(bytes)
  assert_eq(ax_find(disposed, field.id()), -1)
  assert_false(ax_bytes_contain(bytes, plaintext))
}

///|
test "AX actions by NBAX packed id press, wait out a Retry, and refuse stale ids" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let save = @signal.NodeHandle::text(scope, driver.scene(), 3UL, "Save")
  assert_true(root.append(save))
  assert_true(driver.register_action(save, 7))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let (nodes, _) = ax_view(driver.encode_ax_packet_v7(1U).unwrap())
  let packed = nodes[ax_find(nodes, save.id())].packed
  // The wire id is not the node's scene key.
  assert_false(driver.push_ax_action_packed(1, 3UL))
  assert_true(driver.push_ax_action_packed(1, packed))
  assert_true(driver.take_actions() == [Invoke(7, "", 3UL)])
  // In flight, the action waits and lands once the frame settles.
  driver.scene().set_text(save.id(), "Save!") |> ignore
  let result = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=_ => {
    try! assert_true(driver.push_ax_action_packed(1, packed))
    try! assert_eq(driver.take_actions(), [])
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_true(driver.take_actions() == [Invoke(7, "", 3UL)])
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(driver.take_actions(), [])
  assert_false(driver.push_ax_action_packed(1, packed + (1UL << 32)))
}

///|
test "randomly nested table declarations cannot invalidate the tree" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let nodes = [root]
  let mut seed = 7321U
  let pick = fn(n : Int32) {
    seed = seed * 1664525U + 1013904223U
    ((seed >> 8) % n.reinterpret_as_uint()).reinterpret_as_int()
  }
  for i in 0..<300 {
    let node = @signal.NodeHandle::box(
      driver.root_scope(),
      driver.scene(),
      (i + 2).to_uint64(),
      layout=ax_row(),
    )
    assert_true(nodes[pick(nodes.length())].append(node))
    nodes.push(node)
  }
  for rev in 1..<20 {
    for node in nodes {
      let c = @signal.AxCell::new(
        1 + pick(5),
        1 + pick(4),
        rows=pick(3) + 1,
        columns=pick(3) + 1,
      ).unwrap()
      let role : @signal.AxRole = match pick(8) {
        0 => Grid(pick(4), pick(4))
        1 => Table(pick(4), pick(4))
        2 => TableRow(pick(6) - 1, true)
        3 => ColumnHeader(c, Ascending)
        4 => RowHeader(c)
        5 => GridRow(pick(5), false, true)
        6 => Cell(c, true)
        _ => Group
      }
      driver.set_ax_role(node, Some(role)) |> ignore
    }
    driver.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
    let packet = driver.encode_ax_packet_v7(rev.reinterpret_as_uint()).unwrap()
    assert_true(@host.decode_nbax_v7(packet) is Ok(_))
  }
}

///|
test "disabled ancestors block press, Tab, Space and accessibility" {
  let (_, d) = sig_driver()
  let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scene = d.scene()
  let box = @signal.NodeHandle::box(root.scope(), scene, 2UL, layout=ax_row())
  let button = @signal.NodeHandle::box(
    root.scope(),
    scene,
    3UL,
    layout=ax_row(),
  )
  assert_true(root.append(box))
  assert_true(box.append(button))
  button.bind_control_flags(() => @engine.ctrl_focusable)
  let mut presses = 0
  assert_true(d.on_action(button, () => presses += 1))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(d.frame(shaper) is Staged(_))
  assert_true(d.focus_id(button.id()))
  assert_true(scene.set_control_flags(root.id(), @engine.ctrl_disabled))
  assert_true(d.frame(shaper) is Staged(_))
  d.push_pointer(4, 4, Down)
  d.push_pointer(4, 4, Up)
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  d.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  assert_eq(presses, 0)
  assert_false(d.focus_id(button.id()))
  let (rows, _) = ax_view(d.encode_ax_packet_v7(1U).unwrap())
  let row = rows[ax_find(rows, button.id())]
  assert_eq(row.flags & 1U, 0U)
  assert_false(d.push_ax_action_packed(1, row.packed))
  assert_true(scene.set_control_flags(box.id(), @engine.ctrl_disabled))
  assert_true(scene.set_control_flags(root.id(), 0U))
  assert_false(d.focus_id(button.id()))
  assert_true(scene.set_control_flags(box.id(), 0U))
  assert_true(d.frame(shaper) is Staged(_))
  assert_true(d.focus_id(button.id()))
  d.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  assert_eq(presses, 1)
}
