///|
fn nbax_v2_snapshot(roles : Array[@host.AxRole]) -> @host.AxSnapshot {
  {
    frame_id: 1U,
    focused_idx: -1,
    nodes: roles.mapi((i, role) => {
      packed_id: (i + 1).to_uint64(),
      parent_idx: -1,
      role,
      rect: @nb.Rect::new(0.0, 0.0, 20.0, 20.0),
      label: "",
      value: "",
      sel_start: 0,
      sel_len: 0,
      enabled: true,
      focused: false,
      pressable: false,
      settable: false,
      row_index: -1,
      row_count: 0,
    }),
    tree_truncated: false,
  }
}

///|
let nbax_v2_role_offset : Int32 = 32 + 12

///|
let nbax_v2_flags_offset : Int32 = 32 + 56

///|
test "NBAX v2 round-trips checkable roles in 72-byte records" {
  let cases : Array[(@host.AxRole, Byte, Byte)] = [
    (CheckBox(true), b'\x0B', b'\x41'),
    (CheckBox(false), b'\x0B', b'\x01'),
    (RadioGroup, b'\x0C', b'\x01'),
    (RadioButton(true), b'\x0D', b'\x41'),
    (RadioButton(false), b'\x0D', b'\x01'),
    (Switch(true), b'\x0E', b'\x41'),
    (Switch(false), b'\x0E', b'\x01'),
  ]
  let snap = nbax_v2_snapshot(cases.map(entry => entry.0))
  let bytes = @host.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_eq((bytes[4], bytes[5]), (b'\x02', b'\x00'))
  assert_eq(bytes.length(), 32 + cases.length() * 72)
  let decoded = @host.decode_nbax_v2(bytes).unwrap()
  assert_eq(decoded.nodes.length(), cases.length())
  for i, entry in cases {
    let (role, role_byte, flags_byte) = entry
    assert_eq(bytes[nbax_v2_role_offset + i * 72], role_byte)
    assert_eq(bytes[nbax_v2_flags_offset + i * 72], flags_byte)
    assert_eq(decoded.nodes[i].role, role)
    assert_eq(decoded.nodes[i].flags, flags_byte.to_uint())
  }
}

///|
test "NBAX v1 accepts legacy records and rejects v2 and invalid fields" {
  let snap = nbax_v2_snapshot([Dialog])
  let bytes = @host.encode_nbax_v1(snap, 1U, Map([])).bytes
  let decoded = @host.decode_nbax_v1(bytes).unwrap()
  assert_true(decoded.nodes[0].role is Dialog)

  let v2 = @host.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_true(@host.decode_nbax_v1(v2) is Err(_))

  for role in [b'\x00', b'\x0B', b'\x0C', b'\x0D', b'\x0E'] {
    let bad_role = bytes.copy()
    bad_role[nbax_v2_role_offset] = role
    assert_true(
      @host.decode_nbax_v1(bad_role) is Err(_),
      msg="role \{role.to_int()}",
    )
  }
  let bad_flags = bytes.copy()
  bad_flags[nbax_v2_flags_offset] = b'\x41'
  assert_true(@host.decode_nbax_v1(bad_flags) is Err(_))
}

///|
test "NBAX v2 rejects v1, invalid roles and illegal checked flags" {
  let snap = nbax_v2_snapshot([Button])
  let v1 = @host.encode_nbax_v1(snap, 1U, Map([])).bytes
  assert_true(@host.decode_nbax_v2(v1) is Err(_))

  let bytes = @host.encode_nbax_v2(snap, 1U, Map([])).bytes
  for role in [b'\x00', b'\x0F'] {
    let bad_role = bytes.copy()
    bad_role[nbax_v2_role_offset] = role
    assert_true(
      @host.decode_nbax_v2(bad_role) is Err(_),
      msg="role \{role.to_int()}",
    )
  }
  let reserved = bytes.copy()
  reserved[nbax_v2_flags_offset] = b'\x81'
  assert_true(@host.decode_nbax_v2(reserved) is Err(_))

  for role in [@host.AxRole::Button, RadioGroup] {
    let invalid = @host.encode_nbax_v2(nbax_v2_snapshot([role]), 1U, Map([])).bytes
    assert_true(@host.decode_nbax_v2(invalid) is Ok(_))
    invalid[nbax_v2_flags_offset] = b'\x41'
    assert_true(
      @host.decode_nbax_v2(invalid) is Err(_),
      msg="checked role \{role.to_u32()}",
    )
  }
}

///|
test "NBAX v1 and v2 round-trip empty snapshots" {
  let snap = nbax_v2_snapshot([])
  let v1 = @host.encode_nbax_v1(snap, 1U, Map([])).bytes
  let v2 = @host.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_eq(v1.length(), 32)
  assert_eq(v2.length(), 32)
  let decoded_v1 = @host.decode_nbax_v1(v1).unwrap()
  let decoded_v2 = @host.decode_nbax_v2(v2).unwrap()
  assert_eq((decoded_v1.nodes.length(), decoded_v1.focused_idx), (0, -1))
  assert_eq((decoded_v2.nodes.length(), decoded_v2.focused_idx), (0, -1))
}

///|
test "NBAX v2 requires its capability while the host tuple requires v1" {
  let unrelated = @host.shell_cap_reliable_ax_detection
  @host.check_nbax_v2(unrelated | @host.shell_cap_nbax_v2)
  let missing = Ok(@host.check_nbax_v2(unrelated)) catch { e => Err(e) }
  assert_true(missing is Err(ProtocolMismatch("NBAX", 2U, 1U)))

  @host.check_host_protocol((1U, 1U, 1U, 1U, 1U, 1U))
  let wrong_tuple = Ok(@host.check_host_protocol((1U, 1U, 1U, 1U, 2U, 1U))) catch {
    e => Err(e)
  }
  assert_true(wrong_tuple is Err(ProtocolMismatch("NBAX", 1U, 2U)))
}

///|
test "NBAX v2 wire constants" {
  assert_eq(@host.nbax_version_v2, (2 : UInt16))
  assert_eq(@host.ax_role_max_v1, 10U)
  assert_eq(@host.ax_role_max_v2, 14U)
  assert_eq(@host.ax_node_mask_v1, 0x3FU)
  assert_eq(@host.ax_node_mask_v2, 0x27FU)
  assert_eq(@host.ax_node_flag_checked, 0x40U)
  assert_eq(@host.shell_cap_nbax_v2, 2048U)
  assert_eq(@host.AxRole::CheckBox(true).to_u32(), 11U)
  assert_eq(@host.AxRole::RadioGroup.to_u32(), 12U)
  assert_eq(@host.AxRole::RadioButton(true).to_u32(), 13U)
  assert_eq(@host.AxRole::Switch(true).to_u32(), 14U)
}
