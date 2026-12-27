///|
test "daily publishes named editors and routes press and focus from accepted NBAX v7 frames" {
  let (_, host) = load().unwrap()
  let driver = host.driver()
  let text = @engine.DeterministicMetricsShaper::new()
  assert_eq(host.mount(), 0)
  fn flush(rev : UInt32) -> @host.DecodedNbax raise {
    assert_true(
      host.flush(text, viewport_w=354, viewport_h=640, scale=1.0)
      is Frame(Staged(Accepted)),
    )
    @host.decode_nbax_v7(driver.encode_ax_packet_v7(rev).unwrap()).unwrap()
  }
  fn named(
    frame : @host.DecodedNbax,
    role : @host.AxRole,
    label : String,
  ) -> @host.DecodedNbaxNode raise {
    guard frame.nodes.filter(n => n.role == role && n.label == label) is [node] else {
      fail("expected one AX node named \{label} with the requested role")
    }
    node
  }
  let initial = flush(1U)
  assert_eq(named(initial, Heading, "今日清单").row_index, 1)
  assert_eq(initial.nodes.filter(n => n.role is TextField).length(), 4)
  for
    (label, value) in [
      ("任务 1", "晨间散步   🌿"),
      ("任务 2", "整理 Design 笔记"),
      ("任务 3", "去 café 读书"),
      ("随手记", "给今天留一点空白"),
    ] {
    let field = named(initial, TextField, label)
    assert_eq(field.inline_value, value)
    assert_true((field.flags & @host.ax_node_flag_settable) != 0U)
  }
  let counter = named(initial, Button, "专注 0 次  ＋")
  assert_true((counter.flags & @host.ax_node_flag_press) != 0U)
  let press = 1
  assert_true(
    driver.push_ax_action_packed(press, counter.packed_id, rev=initial.rev),
  )
  let updated = flush(2U)
  assert_eq(
    named(updated, Button, "专注 1 次  ＋").packed_id,
    counter.packed_id,
  )
  let note = named(updated, TextField, "随手记")
  let focus = 2
  assert_true(
    driver.push_ax_action_packed(focus, note.packed_id, rev=updated.rev),
  )
  let focused = flush(3U)
  assert_true(focused.focused_idx >= 0)
  assert_eq(focused.nodes[focused.focused_idx].packed_id, note.packed_id)
  assert_eq(host.close(), 0)
}
