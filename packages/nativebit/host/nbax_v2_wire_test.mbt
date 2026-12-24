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
  let bytes = @host.encode_nbax_v7(snap, 1U, Map([])).bytes
  assert_eq((bytes[4], bytes[5]), (b'\x07', b'\x00'))
  assert_eq(bytes.length(), 32 + cases.length() * 72)
  let decoded = @host.decode_nbax_v7(bytes).unwrap()
  assert_eq(decoded.nodes.length(), cases.length())
  for i, entry in cases {
    let (role, role_byte, flags_byte) = entry
    assert_eq(bytes[nbax_v2_role_offset + i * 72], role_byte)
    assert_eq(bytes[nbax_v2_flags_offset + i * 72], flags_byte)
    assert_eq(decoded.nodes[i].role, role)
    assert_eq(decoded.nodes[i].flags, flags_byte.to_uint())
  }
}
