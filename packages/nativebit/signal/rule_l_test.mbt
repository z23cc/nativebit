///|
/// Rule L regression tests: a valid focus handover from a
/// composing plain field commits the composition once before the new control
/// acts, whatever route moves focus (mouse, Tab, AX); late IME of the old
/// session is refused; and pointer presses position the caret by the accepted
/// frame's glyph geometry. Coordinates for glyph clicks are measured from the
/// accepted caret rects, never from a hand-set selection.

///|
fn rule_l_mount_field(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
  scope : @signal.Scope,
  key : UInt64,
  buffer : @signal.TextBuffer,
) -> @signal.NodeHandle {
  driver
  .mount_text_field(
    scope,
    root,
    key,
    buffer,
    layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
  )
  .unwrap()
}

///|
fn rule_l_click(
  driver : @signal.SceneDriver,
  node : @signal.NodeHandle,
) -> Unit {
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + r.w - 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + r.w - 2.0, r.y + 2.0, Up)
}

///|
/// The viewport x of the caret boundary at UTF-16 `target`, read from the last
/// accepted frame after walking the caret there with the keyboard, then back
/// to the end. A measuring aid only: the behaviour under test is the pointer.
fn rule_l_x_for_offset(
  driver : @signal.SceneDriver,
  shaper : @engine.DeterministicMetricsShaper,
  buffer : @signal.TextBuffer,
  target : Int32,
) -> Float raise {
  let (n, n2) = buffer.selection()
  assert_eq((n, n2), (buffer.text().length(), buffer.text().length()))
  let (w, h) = driver.viewport()
  let step = (sel : UInt32) => {
    driver.push_key(@signal.KeyInput::selector(sel)) |> ignore
    assert_true(
      driver.begin_frame(w, h, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
      is Staged(_),
    )
    driver.on_submit_result(Accepted)
  }
  let end = buffer.text().length()
  for _ in target..<end {
    step(@engine.sel_move_left)
  }
  let (off, rect) = driver.ime_caret_rect().unwrap()
  assert_eq(off, target)
  let x = rect.x
  for _ in target..<end {
    step(@engine.sel_move_right)
  }
  let (back, _) = driver.ime_caret_rect().unwrap()
  assert_eq(back, end)
  x
}

///|
fn rule_l_focus_at_end(
  driver : @signal.SceneDriver,
  shaper : @engine.DeterministicMetricsShaper,
  node : @signal.NodeHandle,
) -> Unit raise {
  rule_l_click(driver, node)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.scene().focused_id(), node.id())
}

///|
test "L mouse handover to a button commits the composition before the button acts" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope, initial="pre-")
  let field = rule_l_mount_field(driver, root, scope, 0x1111UL, buf)
  let button = @signal.NodeHandle::text(
    scope,
    driver.scene(),
    0x1112UL,
    "Search",
  )
  assert_true(root.append(button))
  assert_true(
    driver.scene().set_control_flags(button.id(), @engine.ctrl_focusable),
  )
  assert_true(driver.register_action(button, 90))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("同步", session~))
  assert_true(buf.is_composing())
  assert_eq(buf.text(), "pre-")
  driver.take_actions() |> ignore

  let r = driver.scene().abs_rect(button.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  // The press alone is the handover: by the time the new control can act on
  // Up, the old field holds the committed composition, exactly once.
  assert_eq(buf.text(), "pre-同步")
  assert_false(buf.is_composing())
  assert_eq(buf.commits(), 1)
  assert_eq(buf.discard_requests(), 0)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  let actions = driver.take_actions()
  assert_true(actions.iter().any(a => a is Invoke(90, _, _)))
  assert_eq(actions.filter(a => a is DiscardIme(_)).length(), 1)
  assert_false(driver.push_ime_commit("late", session~))
  assert_false(driver.push_ime_marked("late", session~))
  assert_eq(buf.text(), "pre-同步")
}

///|
test "L mouse handover to another field commits the old field and refuses its late session" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let first = @signal.TextBuffer::new(scope, initial="")
  let second = @signal.TextBuffer::new(scope, initial="B")
  let fa = rule_l_mount_field(driver, root, scope, 0x1113UL, first)
  let fb = rule_l_mount_field(driver, root, scope, 0x1114UL, second)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, fa)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("同步", session~))
  assert_true(first.is_composing())

  rule_l_click(driver, fb)
  assert_eq(driver.scene().focused_id(), fb.id())
  assert_eq(first.text(), "同步")
  assert_false(first.is_composing())
  assert_eq(first.discard_requests(), 0)
  assert_true(driver.ime_session() > session)
  assert_false(driver.push_ime_commit("late", session~))
  assert_false(driver.push_ime_marked("late", session~))
  assert_eq(second.text(), "B")
  assert_eq(driver.push_key(@signal.KeyInput::text("!")), L1)
  assert_eq(second.text(), "B!")
  assert_eq(first.text(), "同步")
}

///|
test "L Tab handover commits the composition and moves focus" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let first = @signal.TextBuffer::new(scope)
  let second = @signal.TextBuffer::new(scope, initial="B")
  let fa = rule_l_mount_field(driver, root, scope, 0x1115UL, first)
  let fb = rule_l_mount_field(driver, root, scope, 0x1116UL, second)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, fa)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("同步", session~))
  assert_true(first.is_composing())

  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_tab)), L4)
  assert_eq(driver.scene().focused_id(), fb.id())
  assert_eq(first.text(), "同步")
  assert_false(first.is_composing())
  assert_eq(first.commits(), 1)
  assert_eq(first.discard_requests(), 0)
  assert_false(driver.push_ime_commit("late", session~))
  assert_eq(second.text(), "B")
}

///|
test "L AX focus handover commits the composition" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let first = @signal.TextBuffer::new(scope)
  let second = @signal.TextBuffer::new(scope, initial="B")
  let fa = rule_l_mount_field(driver, root, scope, 0x1117UL, first)
  let fb = rule_l_mount_field(driver, root, scope, 0x1118UL, second)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, fa)
  assert_true(driver.encode_ax_packet_v7(1U) is Some(_))
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("同步", session~))
  assert_true(first.is_composing())

  assert_true(driver.push_ax_action(2, fb.key()))
  assert_eq(driver.scene().focused_id(), fb.id())
  assert_eq(first.text(), "同步")
  assert_false(first.is_composing())
  assert_eq(first.commits(), 1)
  assert_eq(first.discard_requests(), 0)
  assert_false(driver.push_ime_commit("late", session~))
  assert_eq(second.text(), "B")
}

///|
test "L click in the middle folds a select-all and inserts at that glyph boundary" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope, initial="Ada")
  let field = rule_l_mount_field(driver, root, scope, 0x1119UL, buf)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let after_a = rule_l_x_for_offset(driver, shaper, buf, 1)
  let r = driver.scene().abs_rect(field.id()).unwrap()

  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'a')), L2)
  assert_eq(buf.selection(), (0, 3))
  driver.push_pointer(after_a + 1.0, r.y + 2.0, Down)
  assert_eq(buf.selection(), (1, 1))
  driver.push_pointer(after_a + 1.0, r.y + 2.0, Up)
  assert_eq(buf.selection(), (1, 1))
  assert_eq(driver.push_key(@signal.KeyInput::text("!")), L1)
  assert_eq(buf.text(), "A!da")
}

///|
test "L drag from the first glyph to the end selects the whole word" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope, initial="Ada")
  let field = rule_l_mount_field(driver, root, scope, 0x111AUL, buf)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let start = rule_l_x_for_offset(driver, shaper, buf, 0)
  let end = rule_l_x_for_offset(driver, shaper, buf, 3)
  let r = driver.scene().abs_rect(field.id()).unwrap()

  driver.push_pointer(start + 1.0, r.y + 2.0, Down)
  assert_eq(buf.selection(), (0, 0))
  driver.push_pointer(end + 2.0, r.y + 2.0, Move)
  driver.push_pointer(end + 2.0, r.y + 2.0, Up)
  assert_eq(buf.selection(), (0, 3))
  assert_eq(buf.selected_text(), "Ada")
  assert_eq(driver.push_key(@signal.KeyInput::text("X")), L1)
  assert_eq(buf.text(), "X")
}

///|
test "L glyph click after a wide character uses UTF-16 offsets, not columns" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope, initial="a中b")
  let field = rule_l_mount_field(driver, root, scope, 0x111BUL, buf)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let after_wide = rule_l_x_for_offset(driver, shaper, buf, 2)
  let r = driver.scene().abs_rect(field.id()).unwrap()

  driver.push_pointer(after_wide + 1.0, r.y + 2.0, Down)
  driver.push_pointer(after_wide + 1.0, r.y + 2.0, Up)
  assert_eq(buf.selection(), (2, 2))
  assert_eq(driver.push_key(@signal.KeyInput::text("!")), L1)
  assert_eq(buf.text(), "a中!b")
}

///|
test "L a press on no focusable target leaves focus and the composition alone" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope, initial="ab")
  let field = rule_l_mount_field(driver, root, scope, 0x111CUL, buf)
  let label = @signal.NodeHandle::text(scope, driver.scene(), 0x111DUL, "Label")
  assert_true(root.append(label))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("中", session~))
  let lr = driver.scene().abs_rect(label.id()).unwrap()
  assert_eq(
    driver
    .scene()
    .hit_test_accepted(lr.x + 2.0, lr.y + 2.0, require_action=false),
    label.id(),
  )

  driver.push_pointer(lr.x + 2.0, lr.y + 2.0, Down)
  driver.push_pointer(lr.x + 2.0, lr.y + 2.0, Up)
  assert_eq(driver.scene().focused_id(), field.id())
  assert_true(buf.is_composing())
  assert_eq(buf.marked(), "中")
  assert_eq(buf.discard_requests(), 0)
  assert_true(driver.push_ime_commit("中", session~))
  assert_eq(buf.text(), "ab中")
}

///|
test "L cancelling the press after a handover fires no action and commits once" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope)
  let field = rule_l_mount_field(driver, root, scope, 0x111EUL, buf)
  let button = @signal.NodeHandle::text(
    scope,
    driver.scene(),
    0x111FUL,
    "Search",
  )
  assert_true(root.append(button))
  assert_true(
    driver.scene().set_control_flags(button.id(), @engine.ctrl_focusable),
  )
  assert_true(driver.register_action(button, 91))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("同步", session~))
  driver.take_actions() |> ignore

  let r = driver.scene().abs_rect(button.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Cancel)
  assert_eq(buf.text(), "同步")
  assert_eq(buf.commits(), 1)
  assert_false(buf.is_composing())
  let actions = driver.take_actions()
  assert_false(actions.iter().any(a => a is Invoke(91, _, _)))
  assert_false(driver.push_ime_commit("late", session~))
  assert_eq(buf.text(), "同步")
}

///|
test "L hiding the composing field keeps the cancel semantics, not a commit" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope, initial="ab")
  let field = rule_l_mount_field(driver, root, scope, 0x1120UL, buf)
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("中", session~))
  driver.take_actions() |> ignore

  assert_true(driver.set_hidden(field, true))
  assert_false(buf.is_composing())
  assert_eq(buf.text(), "ab")
  assert_eq(buf.commits(), 0)
  assert_eq(buf.discard_requests(), 1)
  assert_false(driver.push_ime_commit("中", session~))
  assert_eq(buf.text(), "ab")
}

///|
test "L mouse handover to a secret field commits the plain field" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let buf = @signal.TextBuffer::new(scope)
  let field = rule_l_mount_field(driver, root, scope, 0x1121UL, buf)
  let secret = @signal.SecretBuffer::new(scope)
  let secret_node = driver
    .mount_secret_field(
      scope,
      root,
      0x1122UL,
      secret,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0)),
    )
    .unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(driver.frame(shaper) is Staged(_))
  rule_l_focus_at_end(driver, shaper, field)
  let session = driver.ime_session()
  assert_true(driver.push_ime_marked("同步", session~))

  rule_l_click(driver, secret_node)
  assert_eq(driver.scene().focused_id(), secret_node.id())
  assert_eq(buf.text(), "同步")
  assert_false(buf.is_composing())
  assert_eq(buf.discard_requests(), 0)
  assert_false(driver.push_ime_commit("late", session~))
  assert_eq(secret.with_plaintext(s => s), "")
}
