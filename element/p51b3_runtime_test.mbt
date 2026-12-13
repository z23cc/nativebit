///|
priv struct P51B3State {
  open : Bool
  open_changes : Int32
  second_option : Bool
  second_tab : Bool
}

///|
priv enum P51B3Msg {
  SetOpen(Bool)
  SelectOption(Bool)
  SelectTab(Bool)
}

///|
fn p51b3_view(state : P51B3State) -> @element.Element[P51B3Msg] {
  let choice = if state.second_option { "Blue" } else { "Red" }
  let combo = @element.div()
    .key(10UL)
    .w_pt(160.0)
    .h_pt(24.0)
    .focusable()
    .on_click(SetOpen(!state.open))
    .ax(role=ComboBox(state.open), label="Color", value=choice)
  let root = @element.div()
    .child(combo)
    .child(
      @element.div()
      .w_pt(160.0)
      .h_pt(16.0)
      .on_click(SetOpen(true))
      .ax(role=CheckBox(true), label="Keep color"),
    )
    .child(
      @element.div()
      .w_pt(160.0)
      .h_pt(16.0)
      .on_click(SetOpen(true))
      .disabled()
      .ax(role=ComboBox(false), label="Disabled color"),
    )
    .child(
      @element.div()
      .w_pt(160.0)
      .h_pt(16.0)
      .ax(role=ComboBox(false), label="Read-only color"),
    )
    .child(
      @element.div()
      .ax(role=TabList, label="Tabs")
      .child(
        @element.div()
        .key(20UL)
        .w_pt(160.0)
        .h_pt(16.0)
        .focusable()
        .on_click(SelectTab(false))
        .ax(role=Tab(!state.second_tab), label="First tab"),
      )
      .child(
        @element.div()
        .key(21UL)
        .w_pt(160.0)
        .h_pt(16.0)
        .focusable()
        .on_click(SelectTab(true))
        .ax(role=Tab(state.second_tab), label="Second tab"),
      ),
    )
    .child(
      @element.div()
      .w_pt(160.0)
      .h_pt(16.0)
      .ax(
        role=TabPanel,
        label="Panel",
        owner_key=if state.second_tab { 21UL } else { 20UL },
      ),
    )
  if state.open {
    root.child(
      @element.div()
      .ax(role=ListBox, label="Colors", owner_key=10UL)
      .child(
        @element.div()
        .w_pt(160.0)
        .h_pt(16.0)
        .on_click(SelectOption(false))
        .ax(role=ListOption(!state.second_option, false), label="Red"),
      )
      .child(
        @element.div()
        .w_pt(160.0)
        .h_pt(16.0)
        .on_click(SelectOption(true))
        .ax(role=ListOption(state.second_option, true), label="Blue"),
      ),
    )
  } else {
    root
  }
}

///|
fn p51b3_runtime(open : Bool) -> @element.Runtime[P51B3State, P51B3Msg] {
  let app : @element.App[P51B3State, P51B3Msg] = {
    update: fn(state, msg) {
      match msg {
        SetOpen(open) =>
          { ..state, open, open_changes: state.open_changes + 1, }
        SelectOption(second_option) => { ..state, second_option, }
        SelectTab(second_tab) => { ..state, second_tab, }
      }
    },
    view: p51b3_view,
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(
    app,
    { open, open_changes: 0, second_option: false, second_tab: false, },
    240.0,
    200.0,
    1.0,
  )
  rt.set_ax_capture(true)
  rt
}

///|
fn p51b3_accept(
  rt : @element.Runtime[P51B3State, P51B3Msg],
  now_ns : UInt64,
) -> @element.AxSnapshot raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(rt.frame([], now_ns, shaper, fn(_) { Accepted }), Some(Accepted))
  rt.capture_ax_snapshot().unwrap()
}

///|
fn p51b3_node_index(snap : @element.AxSnapshot, label : String) -> Int32 raise {
  for i, node in snap.nodes {
    if node.label == label {
      return i
    }
  }
  fail("AX snapshot is missing \{label}")
}

///|
test "p51b3 Runtime encodes v3 roles, values, and resolved owner keys" {
  let rt = p51b3_runtime(true)
  let snap = p51b3_accept(rt, 1UL)
  let color = p51b3_node_index(snap, "Color")
  let check = p51b3_node_index(snap, "Keep color")
  let tabs = p51b3_node_index(snap, "Tabs")
  let first = p51b3_node_index(snap, "First tab")
  let second = p51b3_node_index(snap, "Second tab")
  let panel = p51b3_node_index(snap, "Panel")
  let list = p51b3_node_index(snap, "Colors")
  let red = p51b3_node_index(snap, "Red")
  let blue = p51b3_node_index(snap, "Blue")

  assert_eq(
    (snap.nodes[color].role, snap.nodes[color].value),
    (ComboBox(true), "Red"),
  )
  assert_true(snap.nodes[check].role is CheckBox(true))
  assert_true(snap.nodes[tabs].role is TabList)
  assert_true(snap.nodes[first].role is Tab(true))
  assert_true(snap.nodes[second].role is Tab(false))
  assert_true(snap.nodes[panel].role is TabPanel)
  assert_true(snap.nodes[list].role is ListBox)
  assert_true(snap.nodes[red].role is ListOption(true, false))
  assert_true(snap.nodes[blue].role is ListOption(false, true))
  assert_eq(
    (snap.nodes[first].parent_idx, snap.nodes[second].parent_idx),
    (tabs, tabs),
  )
  assert_eq(
    (snap.nodes[red].parent_idx, snap.nodes[blue].parent_idx),
    (list, list),
  )
  assert_eq(
    (snap.nodes[panel].row_index, snap.nodes[list].row_index),
    (first, color),
  )

  let packet = rt.encode_next_ax_packet(snap, nbax_v3=true)
  let both = rt.encode_next_ax_packet(snap, nbax_v2=true, nbax_v3=true)
  assert_eq(both.bytes[4], b'\x03')
  let decoded = @element.decode_nbax_v3(packet.bytes).unwrap()
  assert_eq(
    decoded.nodes.map(node => {
      (node.role, node.label, node.parent_idx, node.row_index)
    }),
    snap.nodes.map(node => {
      (node.role, node.label, node.parent_idx, node.row_index)
    }),
  )
  assert_eq(decoded.nodes[color].inline_value, "Red")
  assert_eq(decoded.nodes[color].flags & 0x300U, 0x300U)
  assert_eq(decoded.nodes[check].flags & 0x40U, 0x40U)
  assert_eq(decoded.nodes[first].flags & 0x280U, 0x280U)
  assert_eq(decoded.nodes[red].flags & 0x480U, 0x80U)
  assert_eq(decoded.nodes[blue].flags & 0x480U, 0x400U)
}

///|
test "p51b3 Runtime applies explicit ComboBox targets against stale snapshots" {
  let rt = p51b3_runtime(false)
  let closed = p51b3_accept(rt, 1UL)
  let closed_color = p51b3_node_index(closed, "Color")
  let pk = closed.nodes[closed_color].packed_id
  assert_true(closed.focused_idx != closed_color)
  let wrong = closed.nodes[p51b3_node_index(closed, "Keep color")].packed_id
  let disabled = closed.nodes[p51b3_node_index(closed, "Disabled color")].packed_id
  let read_only = closed.nodes[p51b3_node_index(closed, "Read-only color")].packed_id
  for target in [wrong, disabled, read_only] {
    assert_false(rt.apply_ax_action(Expand(target)))
    assert_false(rt.apply_ax_action(Collapse(target)))
  }
  assert_eq(rt.state().open_changes, 0)

  assert_true(rt.apply_ax_action(Expand(pk)))
  ignore(rt.apply_ax_action(Expand(pk)))
  assert_true(rt.state().open)
  assert_eq(rt.state().open_changes, 1)
  assert_true(rt.apply_ax_action(Collapse(pk)))
  assert_false(rt.state().open)
  assert_eq(rt.state().open_changes, 2)
  assert_true(rt.apply_ax_action(Expand(pk)))
  let opened = p51b3_accept(rt, 2UL)
  let color = p51b3_node_index(opened, "Color")
  assert_eq(opened.nodes[color].packed_id, pk)
  assert_true(opened.nodes[color].role is ComboBox(true))
  assert_eq(opened.focused_idx, color)

  assert_true(rt.apply_ax_action(Collapse(pk)))
  ignore(rt.apply_ax_action(Collapse(pk)))
  assert_false(rt.state().open)
  assert_eq(rt.state().open_changes, 4)
  let closed_again = p51b3_accept(rt, 3UL)
  assert_true(
    closed_again.nodes[p51b3_node_index(closed_again, "Color")].role
    is ComboBox(false),
  )
}

///|
test "p51b3 Runtime Press selects tabs and options while retaining ComboBox focus" {
  let rt = p51b3_runtime(false)
  let closed = p51b3_accept(rt, 1UL)
  let pk = closed.nodes[p51b3_node_index(closed, "Color")].packed_id
  assert_true(rt.apply_ax_action(Focus(pk)))
  assert_true(rt.apply_ax_action(Press(pk)))
  assert_true(rt.state().open)

  let opened = p51b3_accept(rt, 2UL)
  let blue = opened.nodes[p51b3_node_index(opened, "Blue")].packed_id
  let second = opened.nodes[p51b3_node_index(opened, "Second tab")].packed_id
  assert_true(rt.apply_ax_action(Press(blue)))
  assert_true(rt.apply_ax_action(Press(second)))
  let selected = p51b3_accept(rt, 3UL)
  let color = p51b3_node_index(selected, "Color")
  let active_tab = p51b3_node_index(selected, "Second tab")
  assert_eq(selected.focused_idx, color)
  assert_eq(selected.nodes[color].value, "Blue")
  assert_true(
    selected.nodes[p51b3_node_index(selected, "Blue")].role
    is ListOption(true, true),
  )
  assert_true(
    selected.nodes[p51b3_node_index(selected, "Red")].role
    is ListOption(false, false),
  )
  assert_true(selected.nodes[active_tab].role is Tab(true))
  assert_true(
    selected.nodes[p51b3_node_index(selected, "First tab")].role is Tab(false),
  )
  assert_eq(
    selected.nodes[p51b3_node_index(selected, "Panel")].row_index,
    active_tab,
  )
  assert_true(rt.apply_ax_action(Press(pk)))
  assert_false(rt.state().open)
}

///|
test "p51b3 window session checks v3 for accepted roles independently of AX capture" {
  let app : @element.App[Bool, Bool] = {
    update: fn(_, needs_v3) { needs_v3 },
    view: fn(needs_v3) {
      let role = if needs_v3 {
        @element.AxRole::ComboBox(false)
      } else {
        Button
      }
      @element.div().key(1UL).w_pt(160.0).h_pt(100.0).ax(role~, label="Choice")
    },
    on_host: fn(_) { None },
  }
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icons = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clipboard = @element.MemoryClipboard::new()
  let render = fn(
    session : @element.WindowSession[Bool, Bool],
    now_ns : UInt64,
    result : @engine.SubmitResult,
  ) raise {
    session.render(
      now_ns,
      shaper,
      icons,
      host,
      clipboard,
      fn(_, _) { result },
      fn() { None },
    )
  }

  for caps in [0U, @element.shell_cap_nbax_v2] {
    let rt = @element.Runtime::new(app, true, 160.0, 100.0, 1.0)
    rt.set_shell_caps(caps)
    let session = @element.WindowSession::new(rt, 1U)
    let rejected = Ok(render(session, 1UL, Accepted)) catch { err => Err(err) }
    assert_true(
      rejected
      is Err(@element.HostProtocolError::ProtocolMismatch("NBAX", 3U, _)),
    )
  }

  let rt = @element.Runtime::new(app, false, 160.0, 100.0, 1.0)
  rt.set_shell_caps(@element.shell_cap_nbax_v2 | @element.shell_cap_nbax_v3)
  let session = @element.WindowSession::new(rt, 1U)
  assert_eq(render(session, 1UL, Accepted), Some(Accepted))
  assert_eq((rt.requires_nbax_v3(), rt.requires_nbax_v2()), (false, false))

  rt.dispatch_msg(true)
  assert_eq(render(session, 2UL, Retry), Some(Retry))
  assert_eq((rt.requires_nbax_v3(), rt.requires_nbax_v2()), (false, false))
  assert_eq(render(session, 3UL, Accepted), Some(Accepted))
  assert_eq((rt.requires_nbax_v3(), rt.requires_nbax_v2()), (true, true))

  rt.dispatch_msg(false)
  assert_eq(render(session, 4UL, Retry), Some(Retry))
  assert_eq((rt.requires_nbax_v3(), rt.requires_nbax_v2()), (true, true))
  assert_eq(render(session, 5UL, Accepted), Some(Accepted))
  assert_eq((rt.requires_nbax_v3(), rt.requires_nbax_v2()), (false, false))
}

///|
test "p51b3 Runtime tracks focusability changes on the same accepted ComboBox" {
  let app : @element.App[Bool, Bool] = {
    update: fn(_, focusable) { focusable },
    view: fn(focusable) {
      let combo = @element.div()
        .key(1UL)
        .w_pt(160.0)
        .h_pt(24.0)
        .on_click(false)
        .ax(role=ComboBox(false), label="Color")
      if focusable {
        combo.focusable()
      } else {
        combo
      }
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, false, 160.0, 100.0, 1.0)
  rt.set_ax_capture(true)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let accept = fn(now_ns : UInt64) raise {
    assert_eq(rt.frame([], now_ns, shaper, fn(_) { Accepted }), Some(Accepted))
    rt.capture_ax_snapshot().unwrap()
  }

  let initial = accept(1UL)
  let combo = initial.nodes[p51b3_node_index(initial, "Color")]
  let pk = combo.packed_id
  assert_true(combo.role is ComboBox(false))
  assert_eq(rt.ax_focusable_ids(initial), [])

  rt.dispatch_msg(true)
  let focusable = accept(2UL)
  let combo = focusable.nodes[p51b3_node_index(focusable, "Color")]
  assert_eq(combo.packed_id, pk)
  assert_true(combo.role is ComboBox(false))
  assert_eq(rt.ax_focusable_ids(focusable), [pk])

  rt.dispatch_msg(false)
  let restored = accept(3UL)
  let combo = restored.nodes[p51b3_node_index(restored, "Color")]
  assert_eq(combo.packed_id, pk)
  assert_true(combo.role is ComboBox(false))
  assert_eq(rt.ax_focusable_ids(restored), [])
}
