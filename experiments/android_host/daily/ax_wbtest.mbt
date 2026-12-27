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

///|
test "mobile AX bounds follow the accepted viewport inside system insets" {
  let (app, host) = load().unwrap()
  let text = @engine.DeterministicMetricsShaper::new()
  let d = host.driver()
  let scene = d.scene()
  app.insets(width_px=800, 2, 0, 24, 0, 336)
  assert_eq(host.mount(), 0)
  let flush = () => host.flush(text, viewport_w=400, viewport_h=300, scale=2.0)
  assert_true(flush() is Frame(Staged(Accepted)))
  let viewport = scene.window_rect(app.ui.unwrap().viewport.id()).unwrap()
  let field = scene.find_by_key(112UL)
  let before = scene.window_rect(field).unwrap()
  fn task(rev : UInt32, clipped : Bool) -> @nb.Rect raise {
    let packet = d
      .encode_ax_publish_packet_v7(rev, visible_bounds=clipped)
      .unwrap()
    let tree = @host.decode_nbax_v7(packet.bytes).unwrap()
    guard tree.nodes.iter().find_first(n => n.label == "任务 1") is Some(node) else {
      fail("missing task")
    }
    d.ax_published()
    node.rect
  }
  assert_true(app.scroll(before.y - viewport.y + before.h - 10))
  assert_true(flush() is Frame(Staged(Accepted)))
  let part = task(1U, true)
  assert_true((part.y - viewport.y).abs() < 0.01)
  assert_true((part.h - 10).abs() < 0.01)
  assert_true(app.scroll(14))
  assert_true(flush() is Frame(Staged(Accepted)))
  let full = task(2U, false)
  assert_true(full.y + full.h > 12 && full.y + full.h < viewport.y)
  let hidden = task(3U, true)
  assert_true(hidden.h == 0 || hidden.w == 0)
  assert_eq(host.close(), 0)
}
