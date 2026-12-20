///|
fn nbax_v3_node(
  packed_id : UInt64,
  role : @host.AxRole,
  parent_idx~ : Int32 = -1,
  row_index~ : Int32 = -1,
  enabled~ : Bool = true,
  focused~ : Bool = false,
) -> @host.AxSnapshotNode {
  {
    packed_id,
    parent_idx,
    role,
    rect: @nb.Rect::new(0.0, 0.0, 20.0, 20.0),
    label: "",
    value: "",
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
fn nbax_v3_snapshot(
  nodes : Array[@host.AxSnapshotNode],
  focused_idx~ : Int32 = -1,
) -> @host.AxSnapshot {
  { frame_id: 1U, focused_idx, nodes, tree_truncated: false, }
}

///|
let nbax_v3_role_offset : Int32 = 12

///|
let nbax_v3_flags_offset : Int32 = 56

///|
let nbax_v3_row_index_offset : Int32 = 60

///|
fn nbax_v3_record_offset(index : Int32) -> Int32 {
  32 + index * 72
}

///|
fn nbax_v3_write_u32(
  bytes : FixedArray[Byte],
  offset : Int32,
  value : UInt32,
) -> Unit {
  for i in 0..<4 {
    bytes[offset + i] = (value >> (i * 8)).to_byte()
  }
}

///|
test "NBAX v3 round-trips a flat tab and combo box tree" {
  let snap = nbax_v3_snapshot([
    nbax_v3_node(1UL, TabList),
    nbax_v3_node(2UL, Tab(false), parent_idx=0),
    nbax_v3_node(3UL, Tab(true), parent_idx=0),
    nbax_v3_node(4UL, TabPanel, row_index=2),
    nbax_v3_node(5UL, ComboBox(true)),
    nbax_v3_node(6UL, ListBox, row_index=4),
    nbax_v3_node(7UL, ListOption(true, true), parent_idx=5),
    nbax_v3_node(8UL, ListOption(false, false), parent_idx=5),
  ])
  let bytes = @host.encode_nbax_v3(snap, 1U, Map([]), is_focusable=id => {
      id == 2UL || id == 3UL || id == 5UL
    }).bytes
  assert_eq((bytes[4], bytes[5]), (b'\x03', b'\x00'))
  assert_eq(bytes.length(), 32 + 8 * 72)
  let decoded = @host.decode_nbax_v3(bytes).unwrap()
  let expected : Array[(@host.AxRole, Byte, UInt32)] = [
    (TabList, b'\x0F', 0x001U),
    (Tab(false), b'\x10', 0x201U),
    (Tab(true), b'\x10', 0x281U),
    (TabPanel, b'\x11', 0x001U),
    (ComboBox(true), b'\x12', 0x301U),
    (ListBox, b'\x13', 0x001U),
    (ListOption(true, true), b'\x14', 0x481U),
    (ListOption(false, false), b'\x14', 0x001U),
  ]
  assert_eq(decoded.nodes.length(), expected.length())
  for i, entry in expected {
    let (role, role_byte, flags) = entry
    assert_eq(bytes[nbax_v3_record_offset(i) + nbax_v3_role_offset], role_byte)
    assert_eq(decoded.nodes[i].role, role)
    assert_eq(decoded.nodes[i].flags, flags)
  }
  assert_eq(decoded.nodes.map(node => node.parent_idx), [
    -1, 0, 0, -1, -1, -1, 5, 5,
  ])
  assert_eq(decoded.nodes.map(node => node.row_index), [
    -1, -1, -1, 2, -1, 4, -1, -1,
  ])
}

///|
test "NBAX v3 encoder gates active and focusable flags" {
  let snap = nbax_v3_snapshot([
    nbax_v3_node(1UL, TabList),
    nbax_v3_node(2UL, TabPanel),
    nbax_v3_node(3UL, ListBox),
    nbax_v3_node(4UL, ListOption(true, true), parent_idx=2, enabled=false),
    nbax_v3_node(5UL, ListOption(false, true), parent_idx=2),
  ])
  let bytes = @host.encode_nbax_v3(snap, 1U, Map([]), is_focusable=_ => true).bytes
  let decoded = @host.decode_nbax_v3(bytes).unwrap()
  assert_eq(decoded.nodes.map(node => node.flags), [1U, 1U, 1U, 0x80U, 0x401U])
  assert_true(decoded.nodes[3].role is ListOption(true, false))
  assert_true(decoded.nodes[4].role is ListOption(false, true))
}

///|
test "NBAX v3 encoder clears invalid owner relationships" {
  let snap = nbax_v3_snapshot([
    nbax_v3_node(1UL, Tab(false)),
    nbax_v3_node(2UL, TabPanel, row_index=0),
    nbax_v3_node(3UL, TabPanel, row_index=4),
    nbax_v3_node(4UL, TabPanel, row_index=-5),
    nbax_v3_node(5UL, Tab(true)),
    nbax_v3_node(6UL, ComboBox(false)),
    nbax_v3_node(7UL, ListBox, row_index=5),
  ])
  let bytes = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
  let decoded = @host.decode_nbax_v3(bytes).unwrap()
  for i in [1, 2, 3, 6] {
    assert_eq(decoded.nodes[i].row_index, -1)
  }
  assert_true(decoded.nodes[5].role is ComboBox(false))
}

///|
test "NBAX rejects mismatched and unknown versions" {
  let snap = nbax_v3_snapshot([nbax_v3_node(1UL, Button)])
  let v3 = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
  let v2 = @host.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_true(@host.decode_nbax_v3(v3) is Ok(_))
  assert_true(@host.decode_nbax_v2(v2) is Ok(_))
  assert_true(@host.decode_nbax_v1(v3) is Err(_))
  assert_true(@host.decode_nbax_v2(v3) is Err(_))
  assert_true(@host.decode_nbax_v3(v2) is Err(_))
  assert_true(@host.decode_nbax_v4(v3) is Err(_))

  let v4 = v3.copy()
  v4[4] = b'\x04'
  assert_true(@host.decode_nbax_v4(v4) is Ok(_))
  assert_true(@host.decode_nbax_v3(v4) is Err(_))

  let unknown = v3.copy()
  unknown[4] = b'\x05'
  assert_true(@host.decode_nbax_v1(unknown) is Err(_))
  assert_true(@host.decode_nbax_v2(unknown) is Err(_))
  assert_true(@host.decode_nbax_v3(unknown) is Err(_))
  assert_true(@host.decode_nbax_v4(unknown) is Err(_))
}

///|
test "empty NBAX packets belong to exactly one version" {
  let snap = nbax_v3_snapshot([])
  let packets = [
    @host.encode_nbax_v1(snap, 1U, Map([])).bytes,
    @host.encode_nbax_v2(snap, 1U, Map([])).bytes,
    @host.encode_nbax_v3(snap, 1U, Map([])).bytes,
    @host.encode_nbax_v4(snap, 1U, Map([])).bytes,
    @host.encode_nbax_v5(snap, 1U, Map([])).bytes,
  ]
  let decoders = [
    @host.decode_nbax_v1, @host.decode_nbax_v2, @host.decode_nbax_v3, @host.decode_nbax_v4,
    @host.decode_nbax_v5,
  ]
  for version, bytes in packets {
    assert_eq(bytes.length(), 32)
    for decoder, decode in decoders {
      let result = decode(bytes)
      if decoder == version {
        let decoded = result.unwrap()
        assert_eq((decoded.nodes.length(), decoded.focused_idx), (0, -1))
      } else {
        assert_true(
          result is Err(_),
          msg="packet version \{version + 1}, decoder version \{decoder + 1}",
        )
      }
    }
  }
}

///|
test "panic NBAX v1 encoder rejects a v3 role" {
  let snap = nbax_v3_snapshot([nbax_v3_node(1UL, TabList)])
  ignore(@host.encode_nbax_v1(snap, 1U, Map([])))
}

///|
test "panic NBAX v2 encoder rejects a v3 role" {
  let snap = nbax_v3_snapshot([nbax_v3_node(1UL, TabList)])
  ignore(@host.encode_nbax_v2(snap, 1U, Map([])))
}

///|
test "NBAX v2 decoder rejects v3 role codes and flag bits" {
  let snap = nbax_v3_snapshot([nbax_v3_node(1UL, CheckBox(false))])
  let bytes = @host.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_true(@host.decode_nbax_v2(bytes) is Ok(_))
  let record = nbax_v3_record_offset(0)
  for role in 15U..<21U {
    let invalid = bytes.copy()
    nbax_v3_write_u32(invalid, record + nbax_v3_role_offset, role)
    assert_true(@host.decode_nbax_v2(invalid) is Err(_), msg="role \{role}")
  }
  for bit in [7, 8, 10] {
    let invalid = bytes.copy()
    nbax_v3_write_u32(invalid, record + nbax_v3_flags_offset, 1U | (1U << bit))
    assert_true(@host.decode_nbax_v2(invalid) is Err(_), msg="bit \{bit}")
  }
}

///|
test "NBAX v3 decoder rejects invalid role codes" {
  let snap = nbax_v3_snapshot([nbax_v3_node(1UL, TabList)])
  let bytes = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
  assert_true(@host.decode_nbax_v3(bytes) is Ok(_))
  for role in [0U, 21U] {
    let invalid = bytes.copy()
    nbax_v3_write_u32(
      invalid,
      nbax_v3_record_offset(0) + nbax_v3_role_offset,
      role,
    )
    assert_true(@host.decode_nbax_v3(invalid) is Err(_), msg="role \{role}")
  }
}

///|
test "NBAX v3 decoder rejects illegal role and flag combinations" {
  let cases : Array[(@host.AxRole, Bool, UInt32, String)] = [
    (ComboBox(false), true, 0x80U, "SELECTED on ComboBox"),
    (Button, true, 0x80U, "SELECTED on Button"),
    (Tab(false), true, 0x100U, "EXPANDED on Tab"),
    (ListOption(false, false), false, 0x400U, "ACTIVE on disabled ListOption"),
    (Tab(false), true, 0x400U, "ACTIVE on Tab"),
    (ListOption(false, false), true, 0x200U, "FOCUSABLE on ListOption"),
    (TabPanel, true, 0x200U, "FOCUSABLE on TabPanel"),
    (ListBox, true, 0x200U, "FOCUSABLE on ListBox"),
    (TabList, true, 0x200U, "FOCUSABLE on TabList"),
    (Button, true, 0x200U, "FOCUSABLE on Button"),
    (Tab(false), false, 0x200U, "FOCUSABLE on disabled Tab"),
    (Tab(false), true, 0x40U, "CHECKED on Tab"),
    (ListOption(false, false), true, 0x40U, "CHECKED on ListOption"),
  ]
  for entry in cases {
    let (role, enabled, flag, description) = entry
    let snap = nbax_v3_snapshot([nbax_v3_node(1UL, role, enabled~)])
    let bytes = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
    assert_true(@host.decode_nbax_v3(bytes) is Ok(_), msg=description)
    let enabled_flag = if enabled { 1U } else { 0U }
    nbax_v3_write_u32(
      bytes,
      nbax_v3_record_offset(0) + nbax_v3_flags_offset,
      enabled_flag | flag,
    )
    assert_true(@host.decode_nbax_v3(bytes) is Err(_), msg=description)
  }
}

///|
test "NBAX v3 decoder validates TabPanel and ListBox relationships" {
  let snap = nbax_v3_snapshot([
    nbax_v3_node(1UL, Button),
    nbax_v3_node(2UL, Tab(false)),
    nbax_v3_node(3UL, Tab(true)),
    nbax_v3_node(4UL, TabPanel, row_index=2),
    nbax_v3_node(5UL, Tab(true)),
    nbax_v3_node(6UL, ComboBox(false)),
    nbax_v3_node(7UL, ListBox),
    nbax_v3_node(8UL, Row),
  ])
  let bytes = @host.encode_nbax_v3(snap, 1U, Map([])).bytes
  let decoded = @host.decode_nbax_v3(bytes).unwrap()
  assert_eq(decoded.nodes[3].row_index, 2)
  assert_eq(decoded.nodes[6].row_index, -1)

  let cases = [
    (3, -2, "TabPanel has an index below -1"),
    (3, 3, "TabPanel links to itself"),
    (3, 4, "TabPanel links to a later selected Tab"),
    (3, 0, "TabPanel links to Button"),
    (3, 1, "TabPanel links to an unselected Tab"),
    (6, 5, "ListBox links to a collapsed ComboBox"),
  ]
  for entry in cases {
    let (node, target, description) = entry
    let invalid = bytes.copy()
    nbax_v3_write_u32(
      invalid,
      nbax_v3_record_offset(node) + nbax_v3_row_index_offset,
      target.reinterpret_as_uint(),
    )
    assert_true(@host.decode_nbax_v3(invalid) is Err(_), msg=description)
  }

  nbax_v3_write_u32(
    bytes,
    nbax_v3_record_offset(3) + nbax_v3_row_index_offset,
    0xFFFFFFFFU,
  )
  for row_index in [-5, 999] {
    nbax_v3_write_u32(
      bytes,
      nbax_v3_record_offset(7) + nbax_v3_row_index_offset,
      row_index.reinterpret_as_uint(),
    )
    let decoded = @host.decode_nbax_v3(bytes).unwrap()
    assert_eq(decoded.nodes[3].row_index, -1)
    assert_eq(decoded.nodes[7].row_index, row_index)
  }
}

///|
test "NBAX v3 truncation remaps retained owners and clears dropped owners" {
  let cases : Array[(@host.AxRole, @host.AxRole)] = [
    (Tab(true), TabPanel),
    (ComboBox(true), ListBox),
  ]
  for entry in cases {
    let (owner, dependent) = entry
    for keep_owner in [true, false] {
      let parent_idx = if keep_owner { 1 } else { -1 }
      let max_nodes = if keep_owner { 3 } else { 2 }
      let target = if keep_owner { 0 } else { -1 }
      let snap = nbax_v3_snapshot(
        [
          nbax_v3_node(1UL, Button),
          nbax_v3_node(2UL, owner),
          nbax_v3_node(3UL, dependent, parent_idx~, row_index=1),
          nbax_v3_node(4UL, Row, parent_idx=2, row_index=47, focused=true),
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
      assert_eq(truncated.nodes[max_nodes - 1].row_index, 47)

      let bytes = @host.encode_nbax_v3(truncated, 1U, Map([])).bytes
      let decoded = @host.decode_nbax_v3(bytes).unwrap()
      assert_true(decoded.tree_truncated)
      assert_eq(decoded.nodes[max_nodes - 2].row_index, target)
      assert_eq(decoded.nodes[max_nodes - 1].row_index, 47)
    }
  }
}

///|
test "AxRole meta_bits preserves every state combination with or without hidden" {
  let roles : Array[@host.AxRole] = [
    CheckBox(false),
    CheckBox(true),
    RadioButton(false),
    RadioButton(true),
    Switch(false),
    Switch(true),
    Tab(false),
    Tab(true),
    ComboBox(false),
    ComboBox(true),
    ListOption(false, false),
    ListOption(false, true),
    ListOption(true, false),
    ListOption(true, true),
  ]
  for role in roles {
    let role_flags = role.meta_bits()
    let visible : @host.AxMeta = { role_flags, label: "", }
    let hidden : @host.AxMeta = {
      role_flags: role_flags | @host.ax_flag_hidden,
      label: "",
    }
    assert_eq(visible.role(), role)
    assert_eq(hidden.role(), role)
  }
}
