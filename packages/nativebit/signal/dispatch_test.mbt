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
test "a plain field keeps only 100 steps and 256 KiB of changes" {
  let (_, b, _) = field_fixture(initial="")
  b.keep_history()
  for _ in 0..<101 {
    b.set_marked("n") |> ignore
    b.commit("你") |> ignore
  }
  for _ in 0..<100 {
    assert_true(b.undo())
  }
  assert_false(b.undo())
  assert_eq(b.text(), "你")
  let huge = String::make(131073, 'x')
  b.set_text(huge) |> ignore
  b.select_all() |> ignore
  b.delete_selection() |> ignore
  assert_false(b.can_undo())
}

///|
test "field history groups typing and IME but separates paste, pause, navigation and deletion" {
  let (d, b, n) = field_fixture(initial="")
  b.keep_history()
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  assert_true(d.focus_id(n.id()))
  let type_text = s => d.push_key(@signal.KeyInput::text(s)) |> ignore
  let undo = () => {
    d.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'z')) |> ignore
  }
  type_text("a ")
  type_text("b")
  d.set_frame_time_ns(1000000000UL)
  type_text("c")
  undo()
  assert_eq(b.text(), "a b")
  undo()
  assert_eq(b.text(), "")
  for mods in [@engine.mod_meta | @engine.mod_shift, @engine.mod_ctrl] {
    d.push_key(
      @signal.KeyInput::chord(
        mods,
        if mods == @engine.mod_ctrl {
          'y'
        } else {
          'z'
        },
      ),
    )
    |> ignore
  }
  assert_eq(b.text(), "a bc")
  type_text("x")
  b.apply_selector(@engine.sel_move_left) |> ignore
  b.apply_selector(@engine.sel_move_right) |> ignore
  type_text("y")
  d.push_paste("p") |> ignore
  type_text("q")
  b.apply_selector(@engine.sel_delete_backward) |> ignore
  for text in ["a bcxypq", "a bcxyp", "a bcxy", "a bcx"] {
    undo()
    assert_eq(b.text(), text)
  }
  b.select_all() |> ignore
  b.set_marked("n") |> ignore
  b.set_marked("ni") |> ignore
  assert_false(b.undo())
  b.commit("你") |> ignore
  undo()
  assert_eq(b.selected_text(), "a bcx")
  b.set_text("app") |> ignore
  assert_false(b.can_undo() || b.can_redo())
}

///|
test "select on entry distinguishes Tab and focus_id from a pointer" {
  let (d, b, n) = field_fixture()
  b.select_all_on_focus()
  let other = d
    .mount_text_field(
      d.root_scope(),
      d.root().unwrap(),
      44UL,
      @signal.TextBuffer::new(d.root_scope()),
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  assert_true(d.focus_id(n.id()))
  assert_eq(b.selected_text(), "ab")
  assert_true(d.focus_id(other.id()))
  let r = d.scene().abs_rect(n.id()).unwrap()
  d.push_pointer(r.x + 2, r.y + 4, Down)
  d.push_pointer(r.x + 2, r.y + 4, Up)
  assert_eq(b.selected_text(), "")
  assert_true(d.focus_id(other.id()))
  d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_eq(b.selected_text(), "ab")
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
test "SceneDriver replays input in order against the accepted action table after Retry" {
  let (driver, buf, node) = field_fixture()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let scope = driver.root_scope()
  let payload = scope.signal("accepted")
  let action = @signal.NodeHandle::text(scope, driver.scene(), 200UL, "Click")
  assert_true(driver.root().unwrap().append(action))
  assert_true(driver.register_action(action, 55, payload=() => payload.get()))
  assert_true(driver.frame(shaper) is Staged(_))
  payload.set("next")
  let r = driver.scene().abs_rect(action.id()).unwrap()
  let click = () => {
    driver.push_pointer(r.x + 1.0, r.y + 1.0, Down)
    driver.push_pointer(r.x + 1.0, r.y + 1.0, Up)
  }
  let refused = driver.frame(shaper, viewport_w=300, viewport_h=400, submit=bytes => {
    try! assert_true(driver.is_in_frame())
    try! assert_eq(driver.staged_packet().unwrap(), bytes)
    click()
    try! assert_eq(driver.take_actions(), [])
    Retry
  })
  assert_true(refused is Staged(Retry))
  let dropped = driver.staged_packet() is None
  assert_eq(driver.take_actions(), [Invoke(55, "accepted", action.key())])
  assert_true(driver.scene().try_restore_focus(node.id(), 300.0, 400.0))
  let edited = driver.frame(shaper, submit=_ => {
    try! assert_eq(driver.push_key(@signal.KeyInput::text("c")), Queued)
    try! assert_eq(
      driver.push_key(@signal.KeyInput::selector(@engine.sel_move_left)),
      Queued,
    )
    try! assert_eq(driver.push_key(@signal.KeyInput::text("d")), Queued)
    try! assert_eq(driver.pending_input(), 3)
    try! assert_eq(buf.text(), "ab")
    Retry
  })
  assert_true(edited is Staged(Retry))
  assert_eq(driver.pending_input(), 0)
  assert_eq(buf.text(), "abdc")
  assert_eq(driver.take_actions(), [
    TextEdited(node.key()),
    TextEdited(node.key()),
  ])
  assert_true(
    action.write_layout(@engine.LayoutStyle::default().with_h(Pt(80.0))),
  )
  assert_true(driver.frame(shaper) is Staged(Accepted))
  assert_eq(buf.text(), "abdc")
  click()
  assert_eq(driver.take_actions(), [Invoke(55, "next", action.key())])
  assert_true(driver.register_action(action, 56))
  assert_true(driver.frame(shaper) is Staged(Accepted))
  click()
  assert_eq(driver.take_actions(), [Invoke(56, "", action.key())])
  assert_true(dropped)
}

///|
fn secret_selection(blur : Bool) -> Unit raise {
  let (d, _, other) = field_fixture()
  let secret = @signal.SecretBuffer::new(d.root_scope())
  let field = d
    .mount_secret_field(
      d.root_scope(),
      d.root().unwrap(),
      19UL,
      secret,
      layout=@engine.LayoutStyle::default().with_w(Pt(180)).with_h(Pt(32)),
    )
    .unwrap()
  secret.insert_text("abc") |> ignore
  d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_true(d.focus_id(field.id()))
  d.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'a')) |> ignore
  if blur {
    assert_true(d.focus_id(other.id()))
    d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
    assert_true(d.scene().focused_id() == field.id())
  } else {
    let r = d.scene().abs_rect(field.id()).unwrap()
    d.push_pointer(r.x + 10, r.y + 5, Down)
    d.push_pointer(r.x + 10, r.y + 5, Up)
  }
  d.push_key(@signal.KeyInput::text("x")) |> ignore
  assert_eq(secret.with_plaintext(s => s), "abcx")
}

///|
test "a primary press ends password select all" {
  secret_selection(false)
}

///|
test "blur ends password select all before returning by Tab" {
  secret_selection(true)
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
  let chord = c => driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, c))
  assert_eq(chord('a'), L2)
  assert_eq(chord('x'), L2)
  assert_eq(chord('c'), L2)
  assert_false(driver.take_actions().iter().any(a => a is ClipboardWrite(_)))
  assert_eq(secret.with_plaintext(s => s), "hunter2")
  assert_eq(driver.push_key(@signal.KeyInput::text("new")), L1)
  assert_eq(secret.with_plaintext(s => s), "new")
  assert_eq(chord('a'), L2)
  assert_true(secret.apply_selector(@engine.sel_delete_forward))
  assert_false(secret.has_value())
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

///|
test "Backspace editing has priority, then only the empty field's own binding can run" {
  let event = {
    ..@signal.KeyInput::selector(@engine.sel_delete_backward),
    key_code: @engine.vk_backspace,
  }
  for bound in [false, true] {
    let (d, b, node) = field_fixture(initial="a")
    let hits = []
    let chord = @engine.chord_key(0U, @engine.vk_backspace)
    assert_true(
      d.on_keys(d.root().unwrap(), () => [(chord, () => hits.push("root"))]),
    )
    if bound {
      assert_true(d.on_keys(node, () => [(chord, () => hits.push("field"))]))
    }
    watch_frame(d, 1UL)
    assert_true(d.focus_id(node.id()))
    assert_eq(d.push_key(event), L1)
    assert_eq(b.text(), "")
    // The command alone carries no physical key for a chord binding.
    assert_eq(
      d.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward)),
      L1,
    )
    assert_true(hits.is_empty())
    let tier : @signal.KeyTier = if bound { L3 } else { L1 }
    assert_eq(d.push_key(event), tier)
    assert_eq(d.push_key({ ..event, repeat: true, }), tier)
    assert_eq(hits, if bound { ["field"] } else { [] })
  }
}

///|
test "key capture swallows ancestor and unbound keys but permits both Tab directions and Escape" {
  let (d, node, sc) = native_fixture()
  let root = d.root().unwrap()
  let other = @signal.NodeHandle::box(
    sc,
    d.scene(),
    42UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(40.0)).with_h(Pt(20.0)),
  )
  other.bind_control_flags(() => @engine.ctrl_focusable)
  assert_true(root.append(other))
  let active = sc.signal(true)
  let hits = []
  assert_true(
    d.on_keys(root, () => {
      [
        (@engine.chord_key(0U, @engine.vk_f1), () => hits.push("F1")),
        (@engine.chord_key(0U, @engine.vk_escape), () => hits.push("Escape")),
      ]
    }),
  )
  assert_true(d.capture_keys(node, () => active.get()))
  watch_frame(d, 1UL)
  assert_true(d.focus_id(node.id()))
  let press = (code : UInt32) => d.push_key(@signal.KeyInput::key(code))
  assert_eq(press(@engine.vk_f1), L3)
  assert_eq(press(@engine.vk_f2), L3)
  assert_true(hits.is_empty())
  assert_eq(press(@engine.vk_escape), L3)
  assert_eq(hits, ["Escape"])
  for mods in [0U, @engine.mod_shift] {
    d.focus_id(node.id()) |> ignore
    assert_eq(d.push_key(@signal.KeyInput::key(@engine.vk_tab, mods~)), L4)
    assert_eq(d.scene().focused_id(), other.id())
  }
  active.set(false)
  assert_true(d.focus_id(node.id()))
  assert_eq(press(@engine.vk_f1), L3)
  assert_eq(press(@engine.vk_f2), Unhandled)
  assert_eq(hits, ["Escape", "F1"])
}

///|
fn ax_replace_text(
  d : @signal.SceneDriver,
  node : @signal.NodeHandle,
  value : String,
) -> Unit raise {
  d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
  assert_true(d.encode_ax_packet_v7(1U) is Some(_))
  let id = node.id()
  let packed = (id.gen.to_uint64() << 32) | id.idx.to_uint64()
  assert_true(d.push_ax_action_packed(3, packed, value~))
}

///|
test "typed and composed replacements remember the original selection, AX replaces all" {
  for ime in [false, true] {
    let (d, b, node) = field_fixture(initial="abcd")
    watch_frame(d, 1UL)
    assert_true(d.focus_id(node.id()))
    for
      sel in [
        @engine.sel_move_left, @engine.sel_move_left_and_modify_selection, @engine.sel_move_left_and_modify_selection,
      ] {
      d.push_key(@signal.KeyInput::selector(sel)) |> ignore
    }
    assert_eq(b.selected_text(), "bc")
    if ime {
      let session = d.ime_session()
      assert_true(d.push_ime_marked("xy", session~))
      assert_true(d.push_ime_commit("X", session~))
    } else {
      d.push_key(@signal.KeyInput::text("X")) |> ignore
    }
    assert_eq(b.text(), "aXd")
    assert_eq(b.replaced(), Some((1, 3)))
    ax_replace_text(d, node, "12345")
    assert_eq(b.text(), "12345")
    assert_eq(b.replaced(), Some((0, 3)))
    d.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward))
    |> ignore
    assert_eq(b.text(), "1234")
    assert_true(b.replaced() is None)
    d.push_key(@signal.KeyInput::text("X")) |> ignore
    assert_eq(b.replaced(), Some((4, 4)))
    assert_true(b.set_text("reset"))
    assert_true(b.replaced() is None)
  }
}

///|
test "secret replacements distinguish insertion, AX replacement and deletion at the locked end" {
  let (d, root) = watch_fx()
  let secret = @signal.SecretBuffer::new(root.scope(), end_only=true)
  let node = d
    .mount_secret_field(
      root.scope(),
      root,
      12UL,
      secret,
      layout=@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(30.0)),
    )
    .unwrap()
  watch_frame(d, 1UL)
  assert_true(d.focus_id(node.id()))
  d.push_key(@signal.KeyInput::text("12")) |> ignore
  assert_eq(secret.replaced(), Some((0, 0)))
  d.push_key(@signal.KeyInput::text("3")) |> ignore
  assert_eq(secret.replaced(), Some((2, 2)))
  ax_replace_text(d, node, "987654")
  assert_eq(secret.replaced(), Some((0, 3)))
  for sel in [@engine.sel_move_to_beginning_of_line, @engine.sel_move_left] {
    d.push_key(@signal.KeyInput::selector(sel)) |> ignore
    assert_eq(secret.caret(), 6)
  }
  d.push_key(@signal.KeyInput::selector(@engine.sel_delete_backward)) |> ignore
  assert_eq(secret.with_plaintext(s => s), "98765")
  assert_true(secret.replaced() is None)
  d.push_key(@signal.KeyInput::text("4")) |> ignore
  assert_eq(secret.replaced(), Some((5, 5)))
  secret.clear()
  assert_true(secret.replaced() is None)
}

///|
test "a Web modifier between strokes is consumed without finishing the sequence" {
  for
    code in [
      0x100U,
      @engine.key_code_synthetic_ime,
      @signal.key_position("ControlLeft").unwrap(),
      @signal.key_position("ShiftRight").unwrap(),
    ] {
    let (d, b, node) = field_fixture(initial="")
    let hits = []
    let ctrl = @engine.mod_ctrl
    let first = @engine.chord_char(ctrl, 'k')
    let root = d.root().unwrap()
    let wait = () => d.continue_keys(root.scope(), chord => hits.push(chord))
    assert_true(d.on_keys(root, () => [(first, wait)]))
    watch_frame(d, 1UL)
    assert_true(d.focus_id(node.id()))
    assert_eq(d.push_key(@signal.KeyInput::chord(ctrl, 'k')), L3)
    assert_eq(d.push_key(@signal.KeyInput::key(code, mods=ctrl)), L3)
    assert_true(hits.is_empty())
    assert_eq(d.push_key(@signal.KeyInput::chord(ctrl, 'c')), L3)
    assert_eq(hits, [@engine.chord_char(ctrl, 'c')])
    assert_eq(b.text(), "")
  }
}
