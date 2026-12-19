///|
fn field_fixture(
  initial~ : String = "ab",
  filter~ : @signal.InputFilterSpec = @signal.InputFilterSpec::default(),
) -> (@signal.SceneDriver, @signal.TextBuffer, @signal.NodeHandle) {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let buf = @signal.TextBuffer::new(driver.root_scope(), initial~, filter~)
  let node = driver
    .mount_text_field(
      driver.root_scope(),
      root,
      0xF1E1DUL,
      buf,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  (driver, buf, node)
}

///|
test "composition consumes every key at L1 and never asks the host to discard" {
  let (driver, buf, node) = field_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scene = driver.scene()
  let root = driver.root().unwrap()
  let shortcut = @signal.KeyInput::chord(@engine.mod_meta, 'k')
  assert_true(scene.set_action(root.id(), 0, 90))
  assert_true(
    scene.set_keymap(root.id(), [@engine.chord_char(@engine.mod_meta, 'k')], [
      22U,
    ]),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(driver.scene().focused_id(), node.id())
  assert_eq(driver.push_key(shortcut), L3)
  assert_true(driver.take_actions() == [Command(22U, 0, 90)])
  assert_true(driver.push_ime_marked("ni", session=driver.ime_session()))
  assert_true(buf.is_composing())
  assert_false(buf.is_dirty())
  let log = driver.dispatch_log()
  // Rule L1: Tab is not consumed by a live composition — it traverses
  // (L4), and only an effective handoff commits. This fixture's one field
  // keeps focus under Tab, so the composition survives it.
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_true(buf.is_composing())
  log.reset()
  for
    ev in [
      @signal.KeyInput::key(@engine.vk_space),
      @signal.KeyInput::key(@engine.vk_up),
      @signal.KeyInput::key(@engine.vk_down),
      @signal.KeyInput::key(@engine.vk_left),
      @signal.KeyInput::key(@engine.vk_right),
      @signal.KeyInput::key(@engine.vk_escape),
      @signal.KeyInput::chord(@engine.mod_meta, 'c'),
      shortcut,
      @signal.KeyInput::selector(@engine.sel_cancel_operation),
    ] {
    assert_eq(driver.push_key(ev), L1)
  }
  assert_eq(log.non_ime_dispatches(), 0)
  assert_true(driver.push_ime_marked("你好", session=driver.ime_session()))
  assert_true(driver.push_ime_commit("你好", session=driver.ime_session()))
  // Rule L3: the opening click at +2pt placed the caret at offset 0, so
  // the composition committed at the front of "ab".
  assert_eq(buf.text(), "你好ab")
  assert_true(buf.is_dirty())
  assert_eq(buf.discard_requests(), 0)
  let actions = driver.take_actions()
  assert_false(actions.iter().any(a => a is DiscardIme(_)))
  assert_true(actions.contains(TextEdited(0xF1E1DUL)))
}

///|
test "IME marks bypass the filter, caret moves stay clean, and focus loss commits" {
  let (driver, digits, field) = field_fixture(initial="12", filter={
    max_utf16_len: 4,
    allow: AsciiDigits,
    drop_rejected: true,
  })
  let scope = driver.root_scope()
  let root = driver.root().unwrap()
  let next_field = driver
    .mount_text_field(
      scope,
      root,
      0xF1E2DUL,
      @signal.TextBuffer::new(scope),
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  let label = @signal.NodeHandle::text(
    scope,
    driver.scene(),
    0x1ABE1UL,
    "Label",
  )
  assert_true(root.append(label))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let scene = driver.scene()
  let first = scene.abs_rect(field.id()).unwrap()
  driver.push_pointer(first.x + 2.0, first.y + 2.0, Down)
  driver.push_pointer(first.x + 2.0, first.y + 2.0, Up)
  for sel in [@engine.sel_move_left, @engine.sel_move_right] {
    assert_eq(driver.push_key(@signal.KeyInput::selector(sel)), L1)
  }
  assert_false(digits.is_dirty())
  assert_eq(driver.take_actions(), [])
  let s = driver.ime_session()
  assert_true(driver.push_ime_marked("abc", session=s))
  assert_true(driver.push_ime_marked("3a4b5中", session=s))
  assert_eq(digits.marked(), "3a4b5中")
  assert_eq(digits.rejected(), 0)
  assert_false(digits.is_dirty())
  assert_eq(driver.take_actions(), [])
  assert_true(driver.push_ime_commit("3a", session=s))
  // Rule L3: the opening click at +2pt placed the caret at offset 0, so
  // the committed "3" lands after the first digit, not at the end.
  assert_eq(digits.text(), "132")
  assert_true(driver.push_ime_marked("4b5", session=s))
  assert_eq(digits.marked(), "4b5")
  assert_true(driver.push_ime_unmark(session=s))
  assert_eq(digits.text(), "1342")
  assert_true(digits.rejected() > 0)
  assert_eq(digits.discard_requests(), 0)
  assert_eq(driver.take_actions(), [
    TextEdited(field.key()),
    TextEdited(field.key()),
  ])
  assert_true(driver.push_ime_marked("中", session=s))
  let session = driver.ime_session()
  driver.push_pointer(first.x + 2.0, first.y + 2.0, Down)
  driver.push_pointer(first.x + 2.0, first.y + 2.0, Up)
  assert_true(digits.is_composing())
  assert_eq(driver.take_actions(), [])
  let label_rect = scene.abs_rect(label.id()).unwrap()
  let (lx, ly) = (label_rect.x + 2.0, label_rect.y + 2.0)
  assert_eq(scene.hit_test_accepted(lx, ly, require_action=false), label.id())
  driver.push_pointer(lx, ly, Down)
  driver.push_pointer(lx, ly, Up)
  assert_eq(scene.focused_id(), field.id())
  assert_eq(digits.marked(), "中")
  assert_eq(digits.discard_requests(), 0)
  assert_eq(driver.take_actions(), [])
  let next = scene.abs_rect(next_field.id()).unwrap()
  for _ in 0..<2 {
    driver.push_pointer(next.x + 2.0, next.y + 2.0, Down)
    driver.push_pointer(next.x + 2.0, next.y + 2.0, Up)
  }
  assert_eq(scene.focused_id(), next_field.id())
  assert_false(digits.is_composing())
  assert_eq(digits.text(), "1342")
  // Rule L1: the handoff to the next field commits the composition
  // instead of discarding it; the digits filter refuses "中", so the
  // committed value is unchanged and no discard was requested — but the
  // host session still ends under its old number.
  assert_eq(digits.discard_requests(), 0)
  assert_eq(driver.take_actions(), [DiscardIme(session)])
}

///|
test "disposing a composing field asks the host to discard its session once" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope().child()
  let buf = @signal.TextBuffer::new(owner)
  let field = driver
    .mount_text_field(
      owner,
      root,
      0xF1E3DUL,
      buf,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let r = driver.scene().abs_rect(field.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_true(driver.push_ime_marked("中", session=driver.ime_session()))
  let session = driver.ime_session()
  assert_eq(driver.take_actions(), [])
  owner.dispose()
  assert_eq(driver.take_actions(), [DiscardIme(session)])
  assert_eq(driver.ime_model(), None)
}

///|
test "SceneDriver holds retry bytes, keeps the accepted action table and replays input in order" {
  let (driver, buf, node) = field_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scope = driver.root_scope()
  let payload = scope.signal("accepted")
  let action = @signal.NodeHandle::text(scope, driver.scene(), 200UL, "Click")
  assert_true(driver.root().unwrap().append(action))
  assert_true(driver.register_action(action, 55, payload=() => payload.get()))
  assert_true(driver.frame(shaper) is Staged(_))
  let stage = () => {
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
  }
  payload.set("next")
  assert_true(stage() is Staged(_))
  let bytes = driver.staged_packet().unwrap().copy()
  let r = driver.scene().abs_rect(action.id()).unwrap()
  let click = () => {
    driver.push_pointer(r.x + 1.0, r.y + 1.0, Down)
    driver.push_pointer(r.x + 1.0, r.y + 1.0, Up)
  }
  driver.on_submit_result(Retry)
  assert_true(driver.phase() is InFlight)
  assert_true(driver.graph().is_write_gate_closed())
  assert_false(driver.register_action(action, 56))
  assert_false(
    action.write_layout(@engine.LayoutStyle::default().with_h(Pt(80.0))),
  )
  click()
  assert_eq(driver.take_actions(), [])
  assert_true(stage() is HeldForRetry)
  assert_eq(driver.staged_packet().unwrap(), bytes)
  driver.on_submit_result(NeedFull)
  assert_eq(driver.take_actions(), [Invoke(55, "accepted", action.key())])
  assert_true(driver.scene().try_restore_focus(node.id(), 300.0, 400.0))
  assert_true(stage() is Staged(_))
  driver.on_submit_result(Retry)
  assert_eq(driver.push_key(@signal.KeyInput::text("c")), Queued)
  assert_eq(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_left)),
    Queued,
  )
  assert_eq(driver.push_key(@signal.KeyInput::text("d")), Queued)
  assert_eq(driver.pending_input(), 3)
  assert_eq(buf.text(), "ab")
  driver.on_submit_result(Accepted)
  assert_eq(driver.pending_input(), 0)
  assert_eq(buf.text(), "abdc")
  assert_eq(driver.take_actions(), [
    TextEdited(node.key()),
    TextEdited(node.key()),
  ])
  click()
  assert_eq(driver.take_actions(), [Invoke(55, "next", action.key())])
}

///|
test "a secret field shows only its mask and refuses composition and copy" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let secret = @signal.SecretBuffer::new(driver.root_scope())
  let node = driver
    .mount_secret_field(
      driver.root_scope(),
      root,
      0x5EC7UL,
      secret,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  driver.scene().try_restore_focus(node.id(), 300.0, 400.0) |> ignore
  assert_eq(driver.push_key(@signal.KeyInput::text("hunter2")), L1)
  assert_false(driver.push_ime_marked("x", session=driver.ime_session()))
  assert_true(
    driver.push_key(@signal.KeyInput::selector(@engine.sel_move_left)) is L1,
  )
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'c')), L2)
  let actions = driver.take_actions()
  assert_false(actions.iter().any(a => a is ClipboardWrite(_)))
  let model = driver.ime_model().unwrap()
  assert_false(model.active)
  assert_eq(model.text, "•••••••")
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(secret.with_plaintext(s => s), "hunter2")
}

///|
test "pointer events of another numbered sequence neither move nor end a drag" {
  let (driver, node, _) = native_fixture()
  let log = drag_log(driver, node)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down, seq_id=7U)
  driver.push_pointer(r.x + 40.0, r.y + 40.0, Move, seq_id=8U)
  driver.push_pointer(r.x + 40.0, r.y + 40.0, Up, seq_id=8U)
  driver.push_pointer(r.x + 40.0, r.y + 40.0, Cancel, seq_id=8U)
  assert_true(driver.dragging())
  assert_true(drag_phases(log) == [Down])
  // Unnumbered events still belong to whatever session is open.
  driver.push_pointer(r.x + 20.0, r.y + 20.0, Move)
  driver.push_pointer(r.x + 30.0, r.y + 30.0, Move, seq_id=7U)
  driver.push_pointer(r.x + 30.0, r.y + 30.0, Up, seq_id=7U)
  assert_false(driver.dragging())
  assert_true(drag_phases(log) == [Down, Move, Move, Up])
  assert_eq(log.val[2].x, r.x + 30.0)
  // An unnumbered press opens a session any numbered event may end.
  log.val.clear()
  driver.push_pointer(r.x + 4.0, r.y + 4.0, Down)
  driver.push_pointer(r.x + 6.0, r.y + 6.0, Up, seq_id=9U)
  assert_true(drag_phases(log) == [Down, Up])
}
