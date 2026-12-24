///|
/// Role, allowed node flags, least and greatest row_index: the table
/// `scripts/check_wire_abi_parity.py` holds against the C validator.
let nbax_v6_rules : Array[(UInt32, UInt32, Int32, Int32)] = [
  (25U, 0x1C237U, -1, -1),
  (26U, 0x277U, -1, -1),
  (27U, 0x337U, -1, -1),
  (28U, 0x223BU, 0, 10000),
  (29U, 0x031U, -1, 10000),
  (30U, 0x001U, -1, -1),
  (31U, 0x001U, -1, -1),
  (32U, 0x001U, -1, -1),
  (33U, 0x001U, -1, -1),
  (34U, 0x001U, 1, 0x7FFF_FFFF),
  (35U, 0x233U, -1, -1),
  (36U, 0x17B7U, 1, 0x7FFF_FFFF),
]

///|
fn nbax_v6_valid_flags(role : UInt32, mask : UInt32, flags : UInt32) -> Bool {
  (flags & mask.lnot()) == 0U &&
  ((flags & 0x2608U) == 0U || (flags & 1U) != 0U) &&
  (role != 36U || (flags & 0x100U) == 0U || (flags & 0x1000U) != 0U)
}

///|
/// Points the header and the value fields at whatever `flags` claims, so only the role's own
/// rules can reject the record.
fn nbax_v6_write_flags(bytes : FixedArray[Byte], flags : UInt32) -> Unit {
  let record = nbax_v4_record_offset(0)
  let mode = (flags >> 4) & 3U
  nbax_v4_write_u32(bytes, record + nbax_v4_flags_offset, flags)
  nbax_v4_write_u32(
    bytes,
    12,
    if (flags & 2U) != 0U {
      0U
    } else {
      0xFFFF_FFFFU
    },
  )
  nbax_v4_write_u32(bytes, record + 68, if mode == 0U { 0U } else { 1U })
  nbax_v4_write_u32(bytes, record + 44, if mode == 1U { 1U } else { 0U })
}

///|
test "NBAX v6 decoder enforces each new role's flags and row_index range" {
  let snap = nbax_v4_snapshot([nbax_v4_node(1UL, Button, label="x")])
  let bytes = @host.encode_nbax_v7(snap, 1U, Map([])).bytes
  assert_eq((bytes[4], bytes[5]), (b'\x07', b'\x00'))
  let record = nbax_v4_record_offset(0)
  let role_at = record + nbax_v4_role_offset
  let row_at = record + nbax_v4_row_index_offset
  for rule in nbax_v6_rules {
    let (role, mask, row_min, row_max) = rule
    let bytes = if role == 36U {
      @host.encode_nbax_v7(
        nbax_v4_snapshot([
          nbax_v4_node(
            1UL,
            TreeItem(selected=false, active=false, expanded=None),
            label="x",
          ),
        ]),
        1U,
        Map([]),
      ).bytes
    } else {
      bytes
    }
    nbax_v4_write_u32(bytes, role_at, role)
    nbax_v4_write_u32(bytes, row_at, row_max.reinterpret_as_uint())
    for flags in 0U..<0x8000U {
      nbax_v6_write_flags(bytes, flags)
      let valid = nbax_v6_valid_flags(role, mask, flags)
      if (@host.decode_nbax_v7(bytes) is Ok(_)) != valid {
        fail("role \{role}, flags \{flags}: expected valid=\{valid}")
      }
    }
    nbax_v6_write_flags(bytes, 1U)
    for row in [-2147483648, -2, -1, 0, 1, 2, 9999, 10000, 10001, 0x7FFF_FFFF] {
      nbax_v4_write_u32(bytes, row_at, row.reinterpret_as_uint())
      assert_eq(
        @host.decode_nbax_v7(bytes) is Ok(_),
        row >= row_min && row <= row_max,
        msg="role \{role}, row \{row}",
      )
    }
  }
  nbax_v4_write_u32(bytes, row_at, 1U)
  nbax_v4_write_u32(bytes, role_at, 37U)
  assert_true(@host.decode_nbax_v7(bytes) is Err(_))
  // A Slider's row_count is its two step sizes; any other role counts rows in it.
  for count in [0U, 10000U, 10000U << 16, 10001U, 10001U << 16, 0xFFFF_FFFFU] {
    let valid = (count & 0xFFFFU) <= 10000U && count >> 16 <= 10000U
    nbax_v4_write_u32(bytes, row_at + 4, count)
    nbax_v4_write_u32(bytes, role_at, 28U)
    assert_eq(@host.decode_nbax_v7(bytes) is Ok(_), valid, msg="steps \{count}")
    nbax_v4_write_u32(bytes, role_at, 34U)
    assert_true(@host.decode_nbax_v7(bytes) is Ok(_))
  }
}

///|
test "an AX action is read from the kind and text a native host queued" {
  let read = (kind, text) => @host.AxAction::from_wire(kind, 7UL, text)
  assert_eq([1U, 2U, 4U, 5U, 6U, 7U].map(kind => read(kind, "")), [
    Some(Press(7UL)),
    Some(Focus(7UL)),
    Some(Expand(7UL)),
    Some(Collapse(7UL)),
    Some(Increment(7UL)),
    Some(Decrement(7UL)),
  ])
  assert_eq(read(3U, "x"), Some(SetValue(7UL, "x")))
  assert_eq(read(8U, "0"), Some(SetRange(7UL, 0.0)))
  assert_eq(read(8U, "8000"), Some(SetRange(7UL, 0.8)))
  assert_eq(read(8U, "10000"), Some(SetRange(7UL, 1.0)))
  for text in ["", "-1", "10001", "99999", "100000", "0.8", " 8", "8x"] {
    assert_eq(read(8U, text), None, msg=text)
  }
  assert_eq(read(0U, ""), None)
  assert_eq(read(9U, ""), None)
  assert_eq(read(9U, "00000000000002"), Some(TextRange(7UL, 9, 0, 2)))
  assert_eq(read(10U, "00000020000003"), Some(TextRange(7UL, 10, 2, 3)))
  assert_eq(read(9U, "00000030000002"), None)
  assert_eq(read(9U, "00000028888888"), None)
}

///|
test "NBAX v6 round-trips every new role with its state" {
  let roles : Array[(@host.AxRole, Int32, UInt32)] = [
    (Link, -1, 0x201U),
    (ToggleButton(true), -1, 0x241U),
    (ToggleButton(false), -1, 0x201U),
    (Disclosure(true), -1, 0x301U),
    (Slider, 4200, 0x201U),
    (ProgressBar, -1, 0x001U),
    (Separator, -1, 0x001U),
    (Toolbar, -1, 0x001U),
    (MenuBar, -1, 0x001U),
    (Image, -1, 0x001U),
    (Heading, 2, 0x001U),
    (Tree, -1, 0x201U),
    (TreeItem(selected=true, active=false, expanded=Some(true)), 1, 0x1381U),
    (TreeItem(selected=false, active=true, expanded=Some(false)), 1, 0x1601U),
    (TreeItem(selected=false, active=false, expanded=None), 2, 0x201U),
  ]
  let snap = nbax_v4_snapshot(
    roles.mapi((i, entry) => {
      nbax_v4_node((i + 1).to_uint64(), entry.0, row_index=entry.1)
    }),
  )
  let bytes = @host.encode_nbax_v7(snap, 1U, Map([]), is_focusable=_ => true).bytes
  let nodes = @host.decode_nbax_v7(bytes).unwrap().nodes
  assert_eq(nodes.map(n => (n.role, n.row_index, n.flags)), roles)
  // The element-side bits rebuild the same payload.
  for entry in roles {
    let meta : @host.AxMeta = { role_flags: entry.0.meta_bits(), label: "", }
    assert_eq(meta.role(), entry.0)
  }
}

///|
test "NBAX v6 encoder drops what a new role cannot carry and clamps its row_index" {
  let cases : Array[(@host.AxRole, Int32, Int32, UInt32)] = [
    (Link, 7, -1, 0x05U),
    (Slider, -1, 0, 0x19U),
    (Slider, 20000, 10000, 0x19U),
    (ProgressBar, -5, -1, 0x11U),
    (ProgressBar, 20000, 10000, 0x11U),
    (Separator, 3, -1, 0x01U),
    (Heading, 0, 1, 0x01U),
    (Tree, 9, -1, 0x11U),
    (TreeItem(selected=false, active=false, expanded=None), -1, 1, 0x15U),
  ]
  for entry in cases {
    let (role, declared, row_index, flags) = entry
    let value = if role is Link { "" } else { "42%" }
    let node = nbax_v4_node(1UL, role, row_index=declared, value~)
    let snap = nbax_v4_snapshot([{ ..node, pressable: true, settable: true, }])
    let bytes = @host.encode_nbax_v7(snap, 1U, Map([]), is_invalid=_ => true).bytes
    let got = @host.decode_nbax_v7(bytes).unwrap().nodes[0]
    assert_eq((got.row_index, got.flags), (row_index, flags), msg="\{declared}")
    assert_eq(got.inline_value, if flags >= 0x10U { value } else { "" })
    // A disabled control offers nothing, and step sizes out of range are unknown.
    let off = {
      ..node,
      enabled: false,
      pressable: true,
      settable: true,
      row_count: 20000,
    }
    let bytes = @host.encode_nbax_v7(nbax_v4_snapshot([off]), 1U, Map([])).bytes
    let got = @host.decode_nbax_v7(bytes).unwrap().nodes[0]
    assert_eq(got.flags & 0x2608U, 0U)
    assert_eq(got.row_count, if role is Slider { 0 } else { 20000 })
  }
}

///|
test "NBAX v6 keeps the v5 error relation and lets a new role own a tooltip" {
  let snap = nbax_v4_snapshot([
    nbax_v4_node(1UL, TextField),
    nbax_v4_node(2UL, ErrorMessage, row_index=0),
    nbax_v4_node(3UL, Link),
    nbax_v4_node(4UL, Tooltip, row_index=2),
    nbax_v4_node(5UL, ErrorMessage, row_index=2),
  ])
  let bytes = @host.encode_nbax_v7(snap, 1U, Map([]), is_invalid=_ => true).bytes
  let nodes = @host.decode_nbax_v7(bytes).unwrap().nodes
  assert_eq(nodes[0].flags, 0x801U)
  assert_eq(nodes.map(n => n.row_index), [-1, 0, -1, 2, -1])
}
