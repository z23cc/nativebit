///|
fn p51b5_invalid_app() -> @element.App[Bool, Bool] {
  {
    update: (_, invalid) => invalid,
    view: invalid => {
      @element.div()
      .col()
      .children([
        @element.div()
        .key(53UL)
        .w_pt(80.0)
        .h_pt(24.0)
        .ax(role=TextField, label="Date")
        .ax_invalid(invalid),
        @element.div()
        .key(52UL)
        .w_pt(80.0)
        .h_pt(24.0)
        .ax(role=Group, label="Details")
        .ax_invalid(invalid),
        @element.div()
        .key(51UL)
        .w_pt(80.0)
        .h_pt(24.0)
        .ax(role=TextArea, label="Notes")
        .ax_invalid(invalid),
        @element.div()
        .key(50UL)
        .w_pt(80.0)
        .h_pt(24.0)
        .ax(role=TextField, label="Name"),
      ])
    },
    on_host: _ => None,
  }
}

///|
test "p51b5 Runtime requires NBAX v5 for accepted invalid controls without ErrorMessage" {
  let rt = @element.Runtime::new(p51b5_invalid_app(), false, 240.0, 180.0, 1.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(rt.frame([], 1UL, shaper, _ => Accepted), Some(Accepted))
  assert_false(rt.requires_nbax_v5())
  assert_false(rt.is_ax_capture())

  rt.dispatch_msg(true)
  assert_eq(rt.frame([], 2UL, shaper, _ => Retry), Some(Retry))
  assert_false(rt.requires_nbax_v5())
  assert_eq(rt.frame([], 3UL, shaper, _ => Accepted), Some(Accepted))
  assert_true(rt.requires_nbax_v5())
  assert_false(rt.requires_nbax_v4())

  rt.set_ax_capture(true)
  let snap = rt.capture_ax_snapshot().unwrap()
  assert_false(snap.nodes.any(node => node.role is ErrorMessage))
  assert_true(
    snap.nodes.any(node => node.role is Group && node.label == "Details"),
  )
  assert_true(
    snap.nodes.any(node => node.role is TextField && node.label == "Name"),
  )
  let fields = snap.nodes.filter(node => {
    node.label == "Date" || node.label == "Notes"
  })
  assert_eq(fields.map(node => node.label), ["Date", "Notes"])
  assert_eq(rt.ax_invalid_ids(snap), fields.map(node => node.packed_id))
  let reversed = { ..snap, nodes: snap.nodes.rev(), }
  assert_eq(rt.ax_invalid_ids(reversed), [
    fields[1].packed_id,
    fields[0].packed_id,
  ])

  let packet = rt.encode_next_ax_packet(snap, nbax_v5=true)
  let decoded = @element.decode_nbax_v5(packet.bytes).unwrap()
  assert_eq(
    decoded.nodes
    .filter(node => (node.flags & @element.ax_node_flag_invalid) != 0U)
    .map(node => node.label),
    ["Date", "Notes"],
  )
  let v4 = rt.encode_next_ax_packet(snap, nbax_v4=true)
  assert_false(
    @element.decode_nbax_v4(v4.bytes).unwrap().nodes.any(node => {
      (node.flags & @element.ax_node_flag_invalid) != 0U
    }),
  )

  rt.dispatch_msg(false)
  assert_eq(rt.frame([], 4UL, shaper, _ => Accepted), Some(Accepted))
  assert_false(rt.requires_nbax_v5())
  assert_true(rt.ax_invalid_ids(rt.capture_ax_snapshot().unwrap()).is_empty())
}

///|
test "p51b5 WindowSession preserves legacy role requirements while v5 is advisory" {
  let v2 = @element.shell_cap_nbax_v2
  let v3 = @element.shell_cap_nbax_v3
  let cases : Array[(@element.AxRole, Bool, UInt32, (Bool, Bool, Bool))] = [
    (CheckBox(false), true, v2, (true, false, false)),
    (ComboBox(false), true, v2 | v3, (true, true, false)),
    (ErrorMessage, false, 0U, (false, false, false)),
  ]
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clipboard = @element.MemoryClipboard::new()
  for (role, invalid, caps, expected) in cases {
    let app : @element.App[Unit, Unit] = {
      update: (_, _) => (),
      view: _ => {
        @element.div()
        .w_pt(100.0)
        .h_pt(24.0)
        .ax(role~, label="State")
        .ax_invalid(invalid)
      },
      on_host: _ => None,
    }
    let rt = @element.Runtime::new(app, (), 240.0, 180.0, 1.0)
    rt.set_shell_caps(caps)
    let session = @element.WindowSession::new(rt, 1U)
    assert_eq(
      session.render(
        1UL,
        shaper,
        icons,
        host,
        clipboard,
        fn(_, _) { Accepted },
        fn() { None },
      ),
      Some(Accepted),
    )
    assert_true(rt.requires_nbax_v5(), msg="role \{role.to_u32()}")
    assert_eq(
      (rt.requires_nbax_v2(), rt.requires_nbax_v3(), rt.requires_nbax_v4()),
      expected,
      msg="role \{role.to_u32()}",
    )
  }
}

///|
test "p51b5 check_nbax_v5 requires a contiguous NBAX capability chain" {
  let v2 = @element.shell_cap_nbax_v2
  let v3 = @element.shell_cap_nbax_v3
  let v4 = @element.shell_cap_nbax_v4
  let v5 = @element.shell_cap_nbax_v5
  assert_eq(v5, 16384U)
  for
    (caps, available) in [
      (v3 | v4 | v5, 1U),
      (v2 | v4 | v5, 2U),
      (v2 | v3 | v5, 3U),
      (v2 | v3 | v4, 4U),
    ] {
    let result = Ok(@element.check_nbax_v5(caps)) catch { err => Err(err) }
    guard result
      is Err(@element.HostProtocolError::ProtocolMismatch("NBAX", 5U, got)) else {
      fail("Expected NBAX v5 protocol mismatch for caps \{caps}")
    }
    assert_eq(got, available)
  }
  @element.check_nbax_v5(v2 | v3 | v4 | v5)
}
