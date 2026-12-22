///|
fn nbax_v4_node(
  packed_id : UInt64,
  role : @host.AxRole,
  parent_idx~ : Int32 = -1,
  row_index~ : Int32 = -1,
  label~ : String = "",
  value~ : String = "",
  enabled~ : Bool = true,
  focused~ : Bool = false,
) -> @host.AxSnapshotNode {
  {
    packed_id,
    parent_idx,
    role,
    rect: @nb.Rect::new(0.0, 0.0, 20.0, 20.0),
    label,
    value,
    sel_start: 0,
    sel_len: 0,
    enabled,
    focused,
    pressable: false,
    settable: false,
    row_index,
    row_count: 0,
  }
}

///|
fn nbax_v4_snapshot(
  nodes : Array[@host.AxSnapshotNode],
  focused_idx~ : Int32 = -1,
) -> @host.AxSnapshot {
  { frame_id: 1U, focused_idx, nodes, tree_truncated: false, }
}

///|
let nbax_v4_role_offset : Int32 = 12

///|
let nbax_v4_flags_offset : Int32 = 56

///|
let nbax_v4_row_index_offset : Int32 = 60

///|
fn nbax_v4_record_offset(index : Int32) -> Int32 {
  32 + index * 72
}

///|
fn nbax_v4_write_u32(
  bytes : FixedArray[Byte],
  offset : Int32,
  value : UInt32,
) -> Unit {
  for i in 0..<4 {
    bytes[offset + i] = (value >> (i * 8)).to_byte()
  }
}

///|
test "NBAX v4 round-trips the new roles and their wire codes" {
  let snap = nbax_v4_snapshot([
    nbax_v4_node(1UL, Button, enabled=false),
    nbax_v4_node(2UL, Tooltip, label="Keyboard shortcut", row_index=0),
    nbax_v4_node(3UL, Status, label="Saved", row_index=-7, enabled=false),
    nbax_v4_node(4UL, ModalDialog, label="Confirm", row_index=42),
  ])
  let bytes = @host.encode_nbax_v4(snap, 1U, Map([])).bytes
  assert_eq(@host.nbax_version_v4, (4 : UInt16))
  assert_eq(@host.ax_role_max_v4, 23U)
  assert_eq(@host.ax_node_mask_v4, 0x7FFU)
  assert_eq((bytes[4], bytes[5]), (b'\x04', b'\x00'))
  let decoded = @host.decode_nbax_v4(bytes).unwrap()
  let expected : Array[(@host.AxRole, Byte)] = [
    (Button, b'\x02'),
    (Tooltip, b'\x15'),
    (Status, b'\x16'),
    (ModalDialog, b'\x17'),
  ]
  assert_eq(decoded.nodes.length(), expected.length())
  for i, entry in expected {
    let (role, code) = entry
    let offset = nbax_v4_record_offset(i) + nbax_v4_role_offset
    assert_eq(
      (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]),
      (code, b'\x00', b'\x00', b'\x00'),
    )
    assert_eq(decoded.nodes[i].role, role)
  }
  assert_eq(decoded.nodes.map(node => node.row_index), [-1, 0, -7, 42])
  assert_eq(decoded.nodes.map(node => node.flags), [0U, 1U, 0U, 1U])
  assert_eq(decoded.nodes.map(node => node.label), [
    "", "Keyboard shortcut", "Saved", "Confirm",
  ])
}

///|
test "NBAX v4 decoder allows only the enabled flag on the new roles" {
  let roles : Array[@host.AxRole] = [Tooltip, Status, ModalDialog]
  let forbidden = [
    (0x002U, "FOCUSED"),
    (0x004U, "PRESS"),
    (0x008U, "SETTABLE"),
    (0x010U, "Inline"),
    (0x020U, "Unchanged"),
    (0x030U, "External"),
    (0x040U, "CHECKED"),
    (0x080U, "SELECTED"),
    (0x100U, "EXPANDED"),
    (0x200U, "FOCUSABLE"),
    (0x400U, "ACTIVE"),
    (0x800U, "reserved"),
  ]
  let record = nbax_v4_record_offset(0)
  for role in roles {
    for enabled in [0U, 1U] {
      let snap = nbax_v4_snapshot([
        nbax_v4_node(1UL, role, enabled=enabled == 1U, label="x"),
      ])
      let bytes = @host.encode_nbax_v4(snap, 1U, Map([])).bytes
      let decoded = @host.decode_nbax_v4(bytes).unwrap()
      assert_eq(decoded.nodes[0].flags, enabled)
      for entry in forbidden {
        let (flag, description) = entry
        let invalid = bytes.copy()
        nbax_v4_write_u32(
          invalid,
          record + nbax_v4_flags_offset,
          enabled | flag,
        )
        if flag == 0x002U {
          nbax_v4_write_u32(invalid, 12, 0U)
        }
        if (flag & 0x030U) != 0U {
          nbax_v4_write_u32(invalid, record + 68, 1U)
          if flag == 0x010U {
            nbax_v4_write_u32(invalid, record + 44, 1U)
          }
        }
        assert_true(
          @host.decode_nbax_v4(invalid) is Err(_),
          msg="role \{role.to_u32()}, enabled \{enabled}, flag \{description}",
        )
      }
    }
  }
}

///|
test "NBAX v4 decoder allows a Tooltip to have any earlier v3 role as owner" {
  let nodes : Array[@host.AxSnapshotNode] = []
  for code in 1U..<=20U {
    let role = @host.AxRole::from_u32(code).unwrap()
    nodes.push(nbax_v4_node(code.to_uint64(), role, enabled=false))
  }
  let tooltip = nodes.length()
  nodes.push(nbax_v4_node(21UL, Tooltip))
  let bytes = @host.encode_nbax_v4(nbax_v4_snapshot(nodes), 1U, Map([])).bytes
  for target in -1..<tooltip {
    nbax_v4_write_u32(
      bytes,
      nbax_v4_record_offset(tooltip) + nbax_v4_row_index_offset,
      target.reinterpret_as_uint(),
    )
    let decoded = @host.decode_nbax_v4(bytes).unwrap()
    assert_eq(decoded.nodes[tooltip].row_index, target)
  }
}

///|
test "NBAX v4 decoder rejects and encoder clears invalid Tooltip owners" {
  let nodes = [
    nbax_v4_node(1UL, Button),
    nbax_v4_node(2UL, Tooltip),
    nbax_v4_node(3UL, Status),
    nbax_v4_node(4UL, ModalDialog),
    nbax_v4_node(5UL, Tooltip, row_index=0),
    nbax_v4_node(6UL, Button),
  ]
  let bytes = @host.encode_nbax_v4(nbax_v4_snapshot(nodes), 1U, Map([])).bytes
  assert_eq(@host.decode_nbax_v4(bytes).unwrap().nodes[4].row_index, 0)
  for target in [-2, 1, 2, 3, 4, 5] {
    let invalid = bytes.copy()
    nbax_v4_write_u32(
      invalid,
      nbax_v4_record_offset(4) + nbax_v4_row_index_offset,
      target.reinterpret_as_uint(),
    )
    assert_true(@host.decode_nbax_v4(invalid) is Err(_), msg="owner \{target}")

    nodes[4] = { ..nodes[4], row_index: target, }
    let encoded = @host.encode_nbax_v4(nbax_v4_snapshot(nodes), 1U, Map([]))
    let decoded = @host.decode_nbax_v4(encoded.bytes).unwrap()
    assert_eq(decoded.nodes[4].row_index, -1, msg="owner \{target}")
  }
}

///|
test "NBAX v4 truncation remaps a retained Tooltip owner and clears a dropped owner" {
  for keep_owner in [true, false] {
    let parent_idx = if keep_owner { 1 } else { -1 }
    let max_nodes = if keep_owner { 3 } else { 2 }
    let target = if keep_owner { 0 } else { -1 }
    let snap = nbax_v4_snapshot(
      [
        nbax_v4_node(1UL, Button),
        nbax_v4_node(2UL, Button),
        nbax_v4_node(3UL, Tooltip, parent_idx~, row_index=1),
        nbax_v4_node(4UL, Row, parent_idx=2, focused=true),
      ],
      focused_idx=3,
    )
    let truncated = @host.truncate_ax_snapshot_nodes(snap, max_nodes~)
    let expected_ids : Array[UInt64] = if keep_owner {
      [2UL, 3UL, 4UL]
    } else {
      [3UL, 4UL]
    }
    assert_eq(truncated.nodes.map(node => node.packed_id), expected_ids)
    assert_eq(truncated.nodes[max_nodes - 2].row_index, target)
    let bytes = @host.encode_nbax_v4(truncated, 1U, Map([])).bytes
    let decoded = @host.decode_nbax_v4(bytes).unwrap()
    assert_true(decoded.tree_truncated)
    assert_eq(decoded.nodes[max_nodes - 2].row_index, target)
  }
}

///|
test "NBAX v4 encoder strips values and actions from the new roles" {
  let roles : Array[@host.AxRole] = [Tooltip, Status, ModalDialog]
  let nodes = roles.map(role => {
    let node = nbax_v4_node(role.to_u32().to_uint64(), role, value="hidden")
    { ..node, pressable: true, settable: true, }
  })
  let snap = nbax_v4_snapshot(nodes)
  let previous : Map[UInt64, String] = Map([
    (21UL, "hidden"),
    (22UL, "hidden"),
    (23UL, "hidden"),
  ])
  let packets = [
    @host.encode_nbax_v4(snap, 1U, Map([]), is_focusable=_ => true),
    @host.encode_nbax_v4(snap, 1U, previous),
    @host.encode_nbax_v4(snap, 1U, Map([]), max_inline_value_bytes=0),
  ]
  for packet in packets {
    assert_eq(packet.external_values.length(), 0)
    assert_eq(packet.next_published_values.length(), 0)
    let decoded = @host.decode_nbax_v4(packet.bytes).unwrap()
    for node in decoded.nodes {
      assert_eq(node.flags, 1U)
      assert_eq(node.value_mode, @host.ax_value_mode_empty)
      assert_eq((node.value_total_cu, node.inline_value), (0U, ""))
    }
  }
}

///|
test "panic NBAX v4 encoder rejects a focused Tooltip" {
  let snap = nbax_v4_snapshot(
    [nbax_v4_node(1UL, Tooltip, focused=true)],
    focused_idx=0,
  )
  ignore(@host.encode_nbax_v4(snap, 1U, Map([])))
}

///|
test "panic NBAX v4 encoder rejects a focused Status" {
  let snap = nbax_v4_snapshot(
    [nbax_v4_node(1UL, Status, focused=true)],
    focused_idx=0,
  )
  ignore(@host.encode_nbax_v4(snap, 1U, Map([])))
}

///|
test "panic NBAX v4 encoder rejects a focused ModalDialog" {
  let snap = nbax_v4_snapshot(
    [nbax_v4_node(1UL, ModalDialog, focused=true)],
    focused_idx=0,
  )
  ignore(@host.encode_nbax_v4(snap, 1U, Map([])))
}

///|
test "NBAX v4 preserves the Dialog role and its interactive flags" {
  let dialog = nbax_v4_node(1UL, Dialog, value="Confirm", focused=true)
  let snap = nbax_v4_snapshot(
    [{ ..dialog, pressable: true, settable: true, }],
    focused_idx=0,
  )
  let v3 = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
  let v4 = @host.encode_nbax_v4(snap, 1U, Map([])).bytes
  let decoded = @host.decode_nbax_v4(v4).unwrap()
  assert_true(decoded.nodes[0].role is Dialog)
  assert_eq(decoded.nodes[0].flags, 0x01FU)
  assert_eq(decoded.nodes[0].inline_value, "Confirm")
  assert_eq(v4[nbax_v4_record_offset(0) + nbax_v4_role_offset], b'\x0A')
  v3[4] = b'\x04'
  assert_eq(v4, v3)
}

///|
test "NBAX v3 and v4 reject each other's packets and v3 rejects the new roles" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Button)])
  let v3 = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
  let v4 = @host.encode_nbax_v4(snap, 1U, Map([])).bytes
  assert_true(@host.decode_nbax_v3(v3) is Ok(_))
  assert_true(@host.decode_nbax_v4(v4) is Ok(_))
  assert_true(@host.decode_nbax_v4(v3) is Err(_))
  assert_true(@host.decode_nbax_v3(v4) is Err(_))
  for role in 21U..<=23U {
    nbax_v4_write_u32(v3, nbax_v4_record_offset(0) + nbax_v4_role_offset, role)
    assert_true(@host.decode_nbax_v3(v3) is Err(_), msg="role \{role}")
  }
}

///|
test "NBAX v4 decodes an empty tree" {
  let bytes = @host.encode_nbax_v4(nbax_v4_snapshot([]), 1U, Map([])).bytes
  assert_eq(bytes.length(), 32)
  let decoded = @host.decode_nbax_v4(bytes).unwrap()
  assert_eq((decoded.nodes.length(), decoded.focused_idx), (0, -1))
}

///|
test "panic NBAX v1 encoder rejects Tooltip" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Tooltip)])
  ignore(@host.encode_nbax_v1(snap, 1U, Map([])))
}

///|
test "panic NBAX v1 encoder rejects Status" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Status)])
  ignore(@host.encode_nbax_v1(snap, 1U, Map([])))
}

///|
test "panic NBAX v1 encoder rejects ModalDialog" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, ModalDialog)])
  ignore(@host.encode_nbax_v1(snap, 1U, Map([])))
}

///|
test "panic NBAX v2 encoder rejects Tooltip" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Tooltip)])
  ignore(@host.encode_nbax_v2(snap, 1U, Map([])))
}

///|
test "panic NBAX v2 encoder rejects Status" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Status)])
  ignore(@host.encode_nbax_v2(snap, 1U, Map([])))
}

///|
test "panic NBAX v2 encoder rejects ModalDialog" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, ModalDialog)])
  ignore(@host.encode_nbax_v2(snap, 1U, Map([])))
}

///|
test "panic NBAX v3 encoder rejects Tooltip" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Tooltip)])
  ignore(@host.encode_nbax_v3(snap, 1U, Map([])))
}

///|
test "panic NBAX v3 encoder rejects Status" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Status)])
  ignore(@host.encode_nbax_v3(snap, 1U, Map([])))
}

///|
test "panic NBAX v3 encoder rejects ModalDialog" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, ModalDialog)])
  ignore(@host.encode_nbax_v3(snap, 1U, Map([])))
}
