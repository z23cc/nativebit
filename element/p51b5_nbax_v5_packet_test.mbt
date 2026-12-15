///|
test "p51b5 NBAX v5 round-trips an invalid field and a passive ErrorMessage" {
  let error = p51b4_node(
    2UL,
    ErrorMessage,
    row_index=0,
    label="Enter a date",
    value="Hidden value",
  )
  let snap = p51b4_snapshot([
    p51b4_node(1UL, TextField),
    { ..error, pressable: true, settable: true, },
  ])
  let packet = @element.encode_nbax_v5(
    snap,
    1U,
    Map([]),
    is_focusable=_ => true,
    is_invalid=_ => true,
    max_inline_value_bytes=0,
  )
  let bytes = packet.bytes
  assert_eq(@element.nbax_version_v5, (5 : UInt16))
  assert_eq(@element.nbax_record_bytes, 72)
  assert_eq(@element.ax_role_max_v5, 24U)
  assert_eq(@element.ax_node_mask_v5, 0xFFFU)
  assert_eq(@element.ax_node_flag_invalid, 1U << 11)
  assert_eq((bytes[4], bytes[5]), (b'\x05', b'\x00'))
  let offset = p51b4_record_offset(1) + p51b4_role_offset
  assert_eq(
    (bytes[offset], bytes[offset + 1], bytes[offset + 2], bytes[offset + 3]),
    (b'\x18', b'\x00', b'\x00', b'\x00'),
  )
  let decoded = @element.decode_nbax_v5(bytes).unwrap()
  assert_true(decoded.nodes[0].role is TextField)
  assert_eq(decoded.nodes[0].flags & @element.ax_node_flag_invalid, 0x800U)
  let message = decoded.nodes[1]
  assert_true(message.role is ErrorMessage)
  assert_eq((message.label, message.row_index), ("Enter a date", 0))
  assert_eq(message.flags, @element.ax_node_flag_enabled)
  assert_eq(message.value_mode, @element.ax_value_mode_empty)
  assert_eq((message.value_total_cu, message.inline_value), (0U, ""))
  assert_eq(packet.external_values.length(), 0)
  assert_eq(packet.next_published_values.length(), 0)
}

///|
test "p51b5 NBAX v1 through v4 publish an owned ErrorMessage as passive StaticText" {
  let label = "Enter a date"
  let owner = p51b4_node(1UL, TextField)
  let error = p51b4_node(
    2UL,
    ErrorMessage,
    row_index=0,
    label~,
    value="Hidden value",
  )
  let snap = p51b4_snapshot([
    owner,
    { ..error, pressable: true, settable: true, },
  ])
  let static_text = p51b4_snapshot([owner, p51b4_node(2UL, StaticText, label~)])
  let v1 = @element.encode_nbax_v1(snap, 1U, Map([])).bytes
  let v2 = @element.encode_nbax_v2(snap, 1U, Map([])).bytes
  let v3 = @element.encode_nbax_v3(snap, 1U, Map([])).bytes
  let v4 = @element.encode_nbax_v4(snap, 1U, Map([])).bytes
  assert_eq(v4, @element.encode_nbax_v4(static_text, 1U, Map([])).bytes)
  let decoded = [
    @element.decode_nbax_v1(v1).unwrap(),
    @element.decode_nbax_v2(v2).unwrap(),
    @element.decode_nbax_v3(v3).unwrap(),
    @element.decode_nbax_v4(v4).unwrap(),
  ]
  let invalid = @element.ax_node_flag_invalid
  for packet in decoded {
    assert_eq(packet.nodes.length(), 2)
    assert_true(packet.nodes[0].role is TextField)
    assert_false(packet.nodes.any(node => (node.flags & invalid) != 0U))
    let message = packet.nodes[1]
    assert_true(message.role is StaticText)
    assert_eq((message.label, message.row_index), (label, -1))
    assert_eq(message.flags, @element.ax_node_flag_enabled)
    assert_eq(message.value_mode, @element.ax_value_mode_empty)
    assert_eq((message.value_total_cu, message.inline_value), (0U, ""))
  }

  let v5 = @element.encode_nbax_v5(snap, 1U, Map([]), is_invalid=id => id == 1UL)
  let packet = @element.decode_nbax_v5(v5.bytes).unwrap()
  assert_eq(packet.nodes[0].flags & invalid, invalid)
  let message = packet.nodes[1]
  assert_true(message.role is ErrorMessage)
  assert_eq((message.label, message.row_index), (label, 0))
  assert_eq(message.flags, @element.ax_node_flag_enabled)
}

///|
test "p51b5 NBAX v5 decoder accepts only the enabled flag on ErrorMessage" {
  let record = p51b4_record_offset(0)
  for enabled in [0U, 1U] {
    let snap = p51b4_snapshot([
      p51b4_node(1UL, ErrorMessage, enabled=enabled == 1U, label="x"),
    ])
    let bytes = @element.encode_nbax_v5(snap, 1U, Map([])).bytes
    assert_eq(@element.decode_nbax_v5(bytes).unwrap().nodes[0].flags, enabled)
    let forbidden = [0x030U]
    for bit in 1..<32 {
      forbidden.push(1U << bit)
    }
    for flag in forbidden {
      let bad = bytes.copy()
      p51b4_write_u32(bad, record + p51b4_flags_offset, enabled | flag)
      // Make the focus index and value fields valid independently of the role.
      if flag == 0x002U {
        p51b4_write_u32(bad, 12, 0U)
      }
      if (flag & 0x030U) != 0U {
        p51b4_write_u32(bad, record + 68, 1U)
        if flag == 0x010U {
          p51b4_write_u32(bad, record + 44, 1U)
        }
      }
      assert_true(
        @element.decode_nbax_v5(bad) is Err(_),
        msg="enabled \{enabled}, flag \{flag}",
      )
    }
  }
}

///|
test "p51b5 NBAX v4 rejects v5 packets and v3/v4 reject the invalid bit" {
  let snap = p51b4_snapshot([p51b4_node(1UL, TextField)])
  let v5 = @element.encode_nbax_v5(snap, 1U, Map([])).bytes
  assert_true(@element.decode_nbax_v5(v5) is Ok(_))
  assert_true(@element.decode_nbax_v4(v5) is Err(_))
  let v3 = @element.encode_nbax_v3(snap, 1U, Map([])).bytes
  let v4 = @element.encode_nbax_v4(snap, 1U, Map([])).bytes
  assert_true(@element.decode_nbax_v3(v3) is Ok(_))
  assert_true(@element.decode_nbax_v4(v4) is Ok(_))
  let flags_offset = p51b4_record_offset(0) + p51b4_flags_offset
  p51b4_write_u32(v3, flags_offset, 0x801U)
  p51b4_write_u32(v4, flags_offset, 0x801U)
  assert_true(@element.decode_nbax_v3(v3) is Err(_))
  assert_true(@element.decode_nbax_v4(v4) is Err(_))
  p51b4_write_u32(v4, flags_offset, 1U)
  p51b4_write_u32(v4, p51b4_record_offset(0) + p51b4_role_offset, 24U)
  assert_true(@element.decode_nbax_v4(v4) is Err(_))
}

///|
test "p51b5 NBAX v5 decoder restricts the invalid bit to six control roles" {
  let snap = p51b4_snapshot([p51b4_node(1UL, TextField)])
  let bytes = @element.encode_nbax_v5(snap, 1U, Map([])).bytes
  let record = p51b4_record_offset(0)
  for role in 1U..<=24U {
    p51b4_write_u32(bytes, record + p51b4_role_offset, role)
    p51b4_write_u32(bytes, record + p51b4_flags_offset, 1U)
    assert_true(@element.decode_nbax_v5(bytes) is Ok(_), msg="role \{role}")
    p51b4_write_u32(bytes, record + p51b4_flags_offset, 0x801U)
    let allowed = [3U, 4U, 11U, 13U, 14U, 18U].contains(role)
    assert_eq(
      @element.decode_nbax_v5(bytes) is Ok(_),
      allowed,
      msg="invalid bit on role \{role}",
    )
  }
}

///|
test "p51b5 NBAX v5 ErrorMessage links only to an earlier invalid control" {
  let is_invalid = id => id == 1UL || id == 3UL || id == 5UL
  for target in [-2, -1, 0, 1, 2, 3, 4, 5] {
    let snap = p51b4_snapshot([
      p51b4_node(1UL, TextField),
      p51b4_node(2UL, TextField),
      p51b4_node(3UL, Group),
      p51b4_node(4UL, ErrorMessage, row_index=target),
      p51b4_node(5UL, TextArea),
    ])
    let bytes = @element.encode_nbax_v5(snap, 1U, Map([]), is_invalid~).bytes
    let decoded = @element.decode_nbax_v5(bytes).unwrap()
    let expected = if target == 0 { 0 } else { -1 }
    assert_eq(decoded.nodes[3].row_index, expected, msg="owner \{target}")
    // The Group's invalid declaration cannot escape onto the wire.
    assert_eq(decoded.nodes[2].flags, @element.ax_node_flag_enabled)
    p51b4_write_u32(
      bytes,
      p51b4_record_offset(3) + p51b4_row_index_offset,
      target.reinterpret_as_uint(),
    )
    assert_eq(
      @element.decode_nbax_v5(bytes) is Ok(_),
      target == -1 || target == 0,
      msg="owner \{target}",
    )
  }
}

///|
test "p51b5 NBAX v5 truncation remaps a retained ErrorMessage owner and clears a dropped owner" {
  for keep_owner in [true, false] {
    let parent_idx = if keep_owner { 1 } else { -1 }
    let max_nodes = if keep_owner { 3 } else { 2 }
    let expected = if keep_owner { 0 } else { -1 }
    let snap = p51b4_snapshot(
      [
        p51b4_node(1UL, Button),
        p51b4_node(2UL, TextField),
        p51b4_node(3UL, ErrorMessage, parent_idx~, row_index=1),
        p51b4_node(4UL, TextField, parent_idx=2, focused=true),
      ],
      focused_idx=3,
    )
    let truncated = @element.truncate_ax_snapshot_nodes(snap, max_nodes~)
    let expected_ids : Array[UInt64] = if keep_owner {
      [2UL, 3UL, 4UL]
    } else {
      [3UL, 4UL]
    }
    assert_eq(truncated.nodes.map(node => node.packed_id), expected_ids)
    assert_eq(truncated.nodes[max_nodes - 2].row_index, expected)
    let packet = @element.encode_nbax_v5(truncated, 1U, Map([]), is_invalid=id => {
      id == 2UL
    })
    let decoded = @element.decode_nbax_v5(packet.bytes).unwrap()
    assert_true(decoded.tree_truncated)
    assert_eq(decoded.nodes[max_nodes - 2].row_index, expected)
  }
}
