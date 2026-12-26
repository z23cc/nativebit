///|
test "r3 a message has secondary actions with stable targets and no extra Tab stops" {
  let f = fx()
  let row = @signal.NodeHandle::box(
    f.scope,
    f.scene(),
    17UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(40)),
  )
  assert_true(f.root.append(row))
  row.bind_control_flags(() => @engine.ctrl_focusable)
  ignore(f.driver.set_ax_label(row, "Inbox"))
  let sent = []
  let next = @signal.NodeHandle::box(
    f.scope,
    f.scene(),
    18UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(40)),
  )
  assert_true(f.root.append(next))
  next.bind_control_flags(() => @engine.ctrl_focusable)
  let archive = f.scope.signal(true)
  assert_true(
    f.driver.on_ax_actions(row, () => {
      let a = [@signal.AxAction::new(1UL, "Pin", () => sent.push(1))]
      if archive.get() {
        a.push(@signal.AxAction::new(2UL, "Archive", () => sent.push(2)))
      }
      a
    }),
  )
  f.frame()
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(row))
  f.step_key(@engine.vk_tab)
  assert_true(f.is_focused(next))
  let bytes = f.driver.encode_ax_publish_packet_v7(1U).unwrap().bytes
  f.driver.ax_published()
  let rows = ax_view(bytes)
  let target = rows.filter(r => r.label == "Archive")[0]
  assert_true(f.driver.push_ax_action_packed(1, target.packed, rev=1U))
  assert_eq(sent, [2])
  archive.set(false)
  assert_false(f.driver.push_ax_action_packed(1, target.packed, rev=1U))
  f.frame()
  assert_false(f.driver.push_ax_action_packed(1, target.packed, rev=1U))
  assert_eq(sent, [2])
}

///|
test "g15 the command name stays while its active shortcut changes" {
  let f = fx()
  let row = @signal.NodeHandle::box(
    f.scope,
    f.scene(),
    19UL,
    layout=@engine.LayoutStyle::default().with_h(Pt(40)),
  )
  assert_true(f.root.append(row))
  row.bind_control_flags(() => @engine.ctrl_focusable)
  let fired = []
  let key = f.scope.signal('p')
  ignore(f.driver.set_ax_label(row, "Print"))
  ignore(
    f.driver.on_keys(row, () => {
      [
        (
          @engine.chord_char(@engine.mod_ctrl, key.get()),
          () => fired.push(key.get()),
        ),
      ]
    }),
  )
  assert_true(f.ui.expose_shortcuts(row))
  for k in ['p', 'q'] {
    key.set(k)
    f.frame()
    assert_eq(f.ax_of(row).label, "Print")
    assert_true(f.driver.focus_id(row.id()))
    for ch in ['p', 'q'] {
      ignore(f.driver.push_key(@signal.KeyInput::chord(@engine.mod_ctrl, ch)))
    }
    assert_eq(fired, [k])
    fired.clear()
    f.frame()
    let bytes = f.driver.encode_ax_packet_v7(1U).unwrap()
    let pool = ax_i32(bytes, 20)
    assert_true((ax_view(bytes)[1].flags & 0x100000U) != 0U)
    assert_eq(
      ax_utf16(bytes, pool + ax_i32(bytes, pool - 8), ax_i32(bytes, pool - 4)),
      "Control+" + k.to_ascii_uppercase().to_string(),
    )
  }
}

///|
test "action sets are bounded and reject duplicate identities; reordering keeps the target" {
  let f = fx()
  let a = f.scope.signal([1UL, 2UL])
  let selected = []
  assert_true(
    f.driver.on_ax_actions(f.root, () => {
      a
      .get()
      .map(id => {
        @signal.AxAction::new(id, "Action \{id}", () => selected.push(id))
      })
    }),
  )
  f.frame()
  let first = f.driver.encode_ax_publish_packet_v7(1U).unwrap().bytes
  f.driver.ax_published()
  let rows = ax_view(first)
  let actions = rows.filter(r => r.label.has_prefix("Action "))
  assert_eq(actions.length(), 2)
  let second = actions.filter(r => r.label == "Action 2")[0]
  a.set([2UL, 1UL])
  f.frame()
  ignore(f.driver.encode_ax_publish_packet_v7(2U))
  f.driver.ax_published()
  assert_true(f.driver.push_ax_action_packed(1, second.packed, rev=1U))
  assert_eq(selected, [2UL])
  for items in [[2UL, 2UL], Array::makei(17, i => i.to_uint64()), []] {
    a.set(items)
    f.frame()
    let invalid = ax_view(f.driver.encode_ax_packet_v7(3U).unwrap())
    assert_eq(invalid.length(), rows.length() - actions.length())
    assert_false(invalid.any(r => r.label.has_prefix("Action ")))
    assert_false(f.driver.push_ax_action_packed(1, second.packed, rev=1U))
  }
}
