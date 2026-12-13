///|
fn p51b4_status_app() -> @element.App[Bool, Bool] {
  {
    update: fn(_, visible) { visible },
    view: fn(visible) {
      let content = @element.div()
        .w_pt(240.0)
        .h_pt(180.0)
        .ax(role=Group, label="Content")
      let layers = if visible {
        [
          @element.overlay_entry(
            20UL,
            @element.div()
            .key(21UL)
            .w_pt(120.0)
            .h_pt(24.0)
            .ax(role=Status, label="Changes saved"),
            placement=ViewportOffset(1000.0, 1000.0),
          ),
        ]
      } else {
        []
      }
      @element.layer_stack(content, layers)
    },
    on_host: fn(_) { None },
  }
}

///|
test "p51b4 Runtime selects NBAX version by opt-in and encodes Status" {
  let rt = @element.Runtime::new(p51b4_status_app(), false, 240.0, 180.0, 1.0)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(rt.frame([], 1UL, shaper, fn(_) { Accepted }), Some(Accepted))
  let snap = rt.capture_ax_snapshot().unwrap()
  assert_eq(rt.encode_next_ax_packet(snap).bytes[4], b'\x01')
  assert_eq(rt.encode_next_ax_packet(snap, nbax_v2=true).bytes[4], b'\x02')
  assert_eq(
    rt.encode_next_ax_packet(snap, nbax_v2=true, nbax_v3=true).bytes[4],
    b'\x03',
  )
  rt.dispatch_msg(true)
  assert_eq(rt.frame([], 2UL, shaper, fn(_) { Accepted }), Some(Accepted))
  let snap = rt.capture_ax_snapshot().unwrap()
  let v4 = rt.encode_next_ax_packet(snap, nbax_v4=true)
  let all = rt.encode_next_ax_packet(
    snap,
    nbax_v2=true,
    nbax_v3=true,
    nbax_v4=true,
  )
  assert_eq(all.bytes[4], b'\x04')
  let decoded = @element.decode_nbax_v4(v4.bytes).unwrap()
  let statuses = decoded.nodes.filter(node => node.role is Status)
  assert_eq(statuses.map(node => node.label), ["Changes saved"])
  assert_eq(statuses[0].flags, 1U)
  assert_eq(decoded.focused_idx, -1)
}

///|
test "p51b4 WindowSession requires v4 caps for accepted roles without capture" {
  let app = p51b4_status_app()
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

  let v2 = @element.shell_cap_nbax_v2
  let v3 = @element.shell_cap_nbax_v3
  let v4 = @element.shell_cap_nbax_v4
  for
    (caps, available) in [
      (0U, 1U),
      (v2, 2U),
      (v2 | v3, 3U),
      (v2 | v4, 2U),
      (v3 | v4, 1U),
    ] {
    let rt = @element.Runtime::new(app, true, 240.0, 180.0, 1.0)
    rt.set_shell_caps(caps)
    assert_false(rt.is_ax_capture())
    let session = @element.WindowSession::new(rt, 1U)
    assert_eq(render(session, 1UL, Retry), Some(Retry))
    assert_false(rt.requires_nbax_v4())
    let rejected = Ok(render(session, 2UL, Accepted)) catch { err => Err(err) }
    guard rejected
      is Err(@element.HostProtocolError::ProtocolMismatch("NBAX", 4U, got)) else {
      fail("Expected NBAX v4 protocol mismatch for caps \{caps}")
    }
    assert_eq(got, available)
  }

  let rt = @element.Runtime::new(app, false, 240.0, 180.0, 1.0)
  rt.set_shell_caps(v2 | v3 | v4)
  let session = @element.WindowSession::new(rt, 1U)
  let required = () => {
    (rt.requires_nbax_v2(), rt.requires_nbax_v3(), rt.requires_nbax_v4())
  }
  assert_eq(render(session, 1UL, Accepted), Some(Accepted))
  assert_eq(required(), (false, false, false))

  rt.dispatch_msg(true)
  assert_eq(render(session, 2UL, Retry), Some(Retry))
  assert_eq(required(), (false, false, false))
  assert_eq(render(session, 3UL, Accepted), Some(Accepted))
  assert_eq(required(), (true, true, true))

  rt.dispatch_msg(false)
  assert_eq(render(session, 4UL, Retry), Some(Retry))
  assert_eq(required(), (true, true, true))
  assert_eq(render(session, 5UL, Accepted), Some(Accepted))
  assert_eq(required(), (false, false, false))
}

///|
fn p51b4_tooltip_app() -> @element.App[Int32, Int32] {
  {
    update: fn(total, increment) { total + increment },
    view: fn(_) {
      let content = @element.div()
        .col()
        .w_pt(240.0)
        .h_pt(180.0)
        .ax(role=Group, label="Content")
        .keymap([(@engine.chord_key(0U, 53U), 1U)], fn(_) { 1 })
        .children([
          @element.div()
          .key(32UL)
          .w_pt(80.0)
          .h_pt(24.0)
          .focusable()
          .on_click(0)
          .ax(role=Button, label="Review changes"),
          @element.div()
          .key(33UL)
          .w_pt(80.0)
          .h_pt(24.0)
          .focusable()
          .ax(role=Button, label="Other"),
        ])
      let tooltip = @element.div()
        .key(35UL)
        .w_pt(96.0)
        .h_pt(24.0)
        .ax(role=Tooltip, label="Preview before saving", owner_key=32UL)
      @element.layer_stack(content, [
        @element.overlay_entry(
          34UL,
          tooltip,
          anchor_key=32UL,
          placement=BottomStart,
        ),
      ])
    },
    on_host: fn(_) { None },
  }
}

///|
fn p51b4_key(now_ns : UInt64, key : UInt32) -> @engine.HostEvent {
  Key(1U, now_ns, key, 0U, Down, false, false, 0U, 0UL, "", [])
}

///|
test "p51b4 Tooltip resolves its owner and Escape suppresses until focus and hover leave" {
  let rt = @element.Runtime::new(p51b4_tooltip_app(), 0, 240.0, 180.0, 1.0)
  rt.set_ax_capture(true)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let accept = fn(events : Array[@engine.HostEvent], now_ns : UInt64) raise {
    ignore(rt.frame(events, now_ns, shaper, fn(_) { Accepted }))
    rt.capture_ax_snapshot().unwrap()
  }
  let tooltips = (snap : @element.AxSnapshot) => {
    snap.nodes.filter(node => node.role is Tooltip)
  }

  let initial = accept([], 1UL)
  assert_true(tooltips(initial).is_empty())
  let focused = accept([p51b4_key(2UL, 48U)], 2UL)
  let owner = focused.focused_idx
  assert_true(owner >= 0)
  assert_eq(focused.nodes[owner].label, "Review changes")
  let tips = tooltips(focused)
  assert_eq(tips.map(node => (node.label, node.row_index)), [
    ("Preview before saving", owner),
  ])
  assert_false(tips[0].focused)
  assert_false(tips[0].pressable)
  assert_false(tips[0].settable)
  assert_false(rt.ax_focusable_ids(focused).contains(tips[0].packed_id))

  let packet = rt.encode_next_ax_packet(focused, nbax_v4=true)
  let decoded = @element.decode_nbax_v4(packet.bytes).unwrap()
  let tips = decoded.nodes.filter(node => node.role is Tooltip)
  assert_eq(tips.map(node => (node.label, node.row_index)), [
    ("Preview before saving", owner),
  ])
  assert_eq(
    decoded.nodes[tips[0].row_index].packed_id,
    focused.nodes[owner].packed_id,
  )

  let hover = fn(now_ns : UInt64) -> @engine.HostEvent {
    Pointer(1U, now_ns, 1U, Move, Primary, 0U, 8.0, 8.0)
  }
  let leave = fn(now_ns : UInt64) -> @engine.HostEvent {
    Pointer(1U, now_ns, 1U, Move, Primary, 0U, 160.0, 100.0)
  }
  ignore(accept([hover(3UL)], 3UL))
  assert_eq(rt.scene().hovered_id(), rt.scene().find_by_key(32UL))
  let escaped = accept([p51b4_key(4UL, 53U)], 4UL)
  assert_true(tooltips(escaped).is_empty())
  assert_eq(escaped.nodes[escaped.focused_idx].label, "Review changes")
  assert_eq(rt.state(), 0)

  assert_true(tooltips(accept([leave(5UL)], 5UL)).is_empty())
  assert_true(tooltips(accept([hover(6UL)], 6UL)).is_empty())
  let other = accept([p51b4_key(7UL, 48U)], 7UL)
  assert_eq(other.nodes[other.focused_idx].label, "Other")
  assert_true(tooltips(other).is_empty())
  assert_true(tooltips(accept([leave(8UL)], 8UL)).is_empty())
  let hovered = accept([hover(9UL)], 9UL)
  assert_eq(tooltips(hovered).length(), 1)
  assert_eq(hovered.nodes[hovered.focused_idx].label, "Other")
  assert_true(tooltips(accept([leave(10UL)], 10UL)).is_empty())
  ignore(accept([p51b4_key(11UL, 53U)], 11UL))
  assert_eq(rt.state(), 1)
}

///|
test "p51b4 Runtime keeps Status passive despite interactive element attributes" {
  let app : @element.App[Int32, Int32] = {
    update: fn(total, increment) { total + increment },
    view: fn(_) {
      @element.div()
      .col()
      .w_pt(240.0)
      .h_pt(180.0)
      .children([
        @element.div()
        .key(41UL)
        .w_pt(100.0)
        .h_pt(24.0)
        .focusable()
        .on_click(100)
        .ax(role=Status, label="Changes saved", value="Ignored value"),
        @element.div()
        .key(42UL)
        .w_pt(100.0)
        .h_pt(24.0)
        .focusable()
        .on_click(1)
        .ax(role=Button, label="Continue"),
      ])
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, 0, 240.0, 180.0, 1.0)
  rt.set_ax_capture(true)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(rt.frame([], 1UL, shaper, fn(_) { Accepted }), Some(Accepted))
  ignore(rt.frame([p51b4_key(2UL, 48U)], 2UL, shaper, fn(_) { Accepted }))
  let snap = rt.capture_ax_snapshot().unwrap()
  let packet = rt.encode_next_ax_packet(snap, nbax_v4=true)
  let decoded = @element.decode_nbax_v4(packet.bytes).unwrap()
  let statuses = decoded.nodes.filter(node => node.role is Status)
  assert_eq(statuses.map(node => node.label), ["Changes saved"])
  let status = statuses[0]
  assert_eq(status.flags, 1U)
  assert_eq(status.inline_value, "")
  let buttons = decoded.nodes.filter(node => node.role is Button)
  assert_eq(buttons.map(node => node.label), ["Continue"])
  let button = buttons[0]
  assert_eq(snap.nodes[snap.focused_idx].packed_id, button.packed_id)
  assert_false(rt.ax_focusable_ids(snap).contains(status.packed_id))
  assert_false(rt.apply_ax_action(Focus(status.packed_id)))
  assert_false(rt.apply_ax_action(Press(status.packed_id)))
  assert_false(rt.apply_ax_action(SetValue(status.packed_id, "Replacement")))
  assert_eq(rt.state(), 0)
  assert_true(rt.apply_ax_action(Focus(button.packed_id)))
  assert_true(rt.apply_ax_action(Press(button.packed_id)))
  assert_eq(rt.state(), 1)
}
