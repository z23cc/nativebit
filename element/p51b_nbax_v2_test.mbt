///|
fn p51b_nbax_snapshot(roles : Array[@element.AxRole]) -> @element.AxSnapshot {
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
let p51b_role_offset : Int32 = 32 + 12

///|
let p51b_flags_offset : Int32 = 32 + 56

///|
test "p51b NBAX v2 round-trips checkable roles in 72-byte records" {
  let cases : Array[(@element.AxRole, Byte, Byte)] = [
    (CheckBox(true), b'\x0B', b'\x41'),
    (CheckBox(false), b'\x0B', b'\x01'),
    (RadioGroup, b'\x0C', b'\x01'),
    (RadioButton(true), b'\x0D', b'\x41'),
    (RadioButton(false), b'\x0D', b'\x01'),
    (Switch(true), b'\x0E', b'\x41'),
    (Switch(false), b'\x0E', b'\x01'),
  ]
  let snap = p51b_nbax_snapshot(cases.map(entry => entry.0))
  let bytes = @element.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_eq((bytes[4], bytes[5]), (b'\x02', b'\x00'))
  assert_eq(bytes.length(), 32 + cases.length() * 72)
  let decoded = @element.decode_nbax_v2(bytes).unwrap()
  assert_eq(decoded.nodes.length(), cases.length())
  for i, entry in cases {
    let (role, role_byte, flags_byte) = entry
    assert_eq(bytes[p51b_role_offset + i * 72], role_byte)
    assert_eq(bytes[p51b_flags_offset + i * 72], flags_byte)
    assert_eq(decoded.nodes[i].role, role)
    assert_eq(decoded.nodes[i].flags, flags_byte.to_uint())
  }
}

///|
test "p51b NBAX v1 accepts legacy records and rejects v2 and invalid fields" {
  let snap = p51b_nbax_snapshot([Dialog])
  let bytes = @element.encode_nbax_v1(snap, 1U, Map([])).bytes
  let decoded = @element.decode_nbax_v1(bytes).unwrap()
  assert_true(decoded.nodes[0].role is Dialog)

  let v2 = @element.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_true(@element.decode_nbax_v1(v2) is Err(_))

  for role in [b'\x00', b'\x0B', b'\x0C', b'\x0D', b'\x0E'] {
    let bad_role = bytes.copy()
    bad_role[p51b_role_offset] = role
    assert_true(
      @element.decode_nbax_v1(bad_role) is Err(_),
      msg="role \{role.to_int()}",
    )
  }
  let bad_flags = bytes.copy()
  bad_flags[p51b_flags_offset] = b'\x41'
  assert_true(@element.decode_nbax_v1(bad_flags) is Err(_))
}

///|
test "p51b NBAX v2 rejects v1, invalid roles and illegal checked flags" {
  let snap = p51b_nbax_snapshot([Button])
  let v1 = @element.encode_nbax_v1(snap, 1U, Map([])).bytes
  assert_true(@element.decode_nbax_v2(v1) is Err(_))

  let bytes = @element.encode_nbax_v2(snap, 1U, Map([])).bytes
  for role in [b'\x00', b'\x0F'] {
    let bad_role = bytes.copy()
    bad_role[p51b_role_offset] = role
    assert_true(
      @element.decode_nbax_v2(bad_role) is Err(_),
      msg="role \{role.to_int()}",
    )
  }
  let reserved = bytes.copy()
  reserved[p51b_flags_offset] = b'\x81'
  assert_true(@element.decode_nbax_v2(reserved) is Err(_))

  for role in [@element.AxRole::Button, RadioGroup] {
    let invalid = @element.encode_nbax_v2(
        p51b_nbax_snapshot([role]),
        1U,
        Map([]),
      ).bytes
    assert_true(@element.decode_nbax_v2(invalid) is Ok(_))
    invalid[p51b_flags_offset] = b'\x41'
    assert_true(
      @element.decode_nbax_v2(invalid) is Err(_),
      msg="checked role \{role.to_u32()}",
    )
  }
}

///|
test "p51b NBAX v1 and v2 round-trip empty snapshots" {
  let snap = p51b_nbax_snapshot([])
  let v1 = @element.encode_nbax_v1(snap, 1U, Map([])).bytes
  let v2 = @element.encode_nbax_v2(snap, 1U, Map([])).bytes
  assert_eq(v1.length(), 32)
  assert_eq(v2.length(), 32)
  let decoded_v1 = @element.decode_nbax_v1(v1).unwrap()
  let decoded_v2 = @element.decode_nbax_v2(v2).unwrap()
  assert_eq((decoded_v1.nodes.length(), decoded_v1.focused_idx), (0, -1))
  assert_eq((decoded_v2.nodes.length(), decoded_v2.focused_idx), (0, -1))
}

///|
fn p51b_nbax_runtime(
  view : (Unit) -> @element.Element[Unit],
) -> @element.Runtime[Unit, Unit] raise {
  let app : @element.App[Unit, Unit] = {
    update: fn(_, _) { () },
    view,
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, (), 240.0, 160.0, 1.0)
  rt.set_ax_capture(true)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(rt.frame([], 1UL, shaper, fn(_) { Accepted }), Some(Accepted))
  rt
}

///|
test "p51b Runtime captures checkable states, labels and radio parent in NBAX v2" {
  let rt = p51b_nbax_runtime(fn(_) {
    @element.div()
    .child(
      @element.div()
      .ax(role=CheckBox(true))
      .child(@element.div().child(@element.text("Alerts", size_pt=12.0))),
    )
    .child(
      @element.div()
      .ax(role=Switch(false))
      .child(@element.text("Sync", size_pt=12.0)),
    )
    .child(
      @element.div()
      .ax(role=RadioGroup, label="Mode")
      .child(
        @element.div()
        .ax(role=RadioButton(true))
        .child(@element.text("Automatic", size_pt=12.0)),
      ),
    )
  })
  let snap = rt.capture_ax_snapshot().unwrap()
  let controls = snap.nodes.filter(node => node.role.to_u32() >= 11U)
  assert_eq(controls.map(node => (node.role, node.label)), [
    (CheckBox(true), "Alerts"),
    (Switch(false), "Sync"),
    (RadioGroup, "Mode"),
    (RadioButton(true), "Automatic"),
  ])
  let radio_parent = controls[3].parent_idx
  assert_true(radio_parent >= 0)
  assert_true(snap.nodes[radio_parent].role is RadioGroup)

  let packet = rt.encode_next_ax_packet(snap, nbax_v2=true)
  let decoded = @element.decode_nbax_v2(packet.bytes).unwrap()
  assert_eq(
    decoded.nodes.map(node => (node.role, node.label, node.parent_idx)),
    snap.nodes.map(node => (node.role, node.label, node.parent_idx)),
  )
}

///|
test "p51b Runtime defaults to NBAX v1 for legacy roles" {
  let rt = p51b_nbax_runtime(fn(_) {
    @element.div().ax(role=Button, label="Continue")
  })
  let packet = rt.encode_next_ax_packet(rt.capture_ax_snapshot().unwrap())
  assert_eq((packet.bytes[4], packet.bytes[5]), (b'\x01', b'\x00'))
  let decoded = @element.decode_nbax_v1(packet.bytes).unwrap()
  assert_true(decoded.nodes[0].role is Button)
}

///|
test "p51b NBAX v2 requires its capability while the host tuple requires v1" {
  let unrelated = @element.shell_cap_reliable_ax_detection
  @element.check_nbax_v2(unrelated | @element.shell_cap_nbax_v2)
  let missing = Ok(@element.check_nbax_v2(unrelated)) catch { e => Err(e) }
  assert_true(missing is Err(ProtocolMismatch("NBAX", 2U, 1U)))

  @element.check_host_protocol((1U, 1U, 1U, 1U, 1U, 1U))
  let wrong_tuple = Ok(@element.check_host_protocol((1U, 1U, 1U, 1U, 2U, 1U))) catch {
    e => Err(e)
  }
  assert_true(wrong_tuple is Err(ProtocolMismatch("NBAX", 1U, 2U)))
}

///|
test "p51b NBAX v2 wire constants" {
  assert_eq(@element.nbax_version_v2, (2 : UInt16))
  assert_eq(@element.ax_role_max_v1, 10U)
  assert_eq(@element.ax_role_max_v2, 14U)
  assert_eq(@element.ax_node_mask_v1, 0x3FU)
  assert_eq(@element.ax_node_mask_v2, 0x27FU)
  assert_eq(@element.ax_node_flag_checked, 0x40U)
  assert_eq(@element.shell_cap_nbax_v2, 2048U)
  assert_eq(@element.AxRole::CheckBox(true).to_u32(), 11U)
  assert_eq(@element.AxRole::RadioGroup.to_u32(), 12U)
  assert_eq(@element.AxRole::RadioButton(true).to_u32(), 13U)
  assert_eq(@element.AxRole::Switch(true).to_u32(), 14U)
}

///|
test "NBAX v2 checkable text leaves retain visible names" {
  let rt = p51b_nbax_runtime(fn(_) {
    @element.div()
    .child(@element.text("Alerts").on_click(()).ax(role=CheckBox(true)))
    .child(@element.text("Auto").on_click(()).ax(role=RadioButton(false)))
    .child(@element.text("Sync").on_click(()).ax(role=Switch(true)))
  })
  let snap = rt.capture_ax_snapshot().unwrap()
  let bytes = rt.encode_next_ax_packet(snap, nbax_v2=true).bytes
  let controls = @element.decode_nbax_v2(bytes).unwrap().nodes.filter(n => {
    n.role.checked() is Some(_)
  })
  assert_eq(controls.map(n => n.label), ["Alerts", "Auto", "Sync"])
}
