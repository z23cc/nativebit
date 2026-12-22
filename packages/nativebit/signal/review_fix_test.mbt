///|
fn field_layout() -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(24.0))
}

///|
fn click_node(driver : @signal.SceneDriver, node : @signal.NodeHandle) -> Unit {
  let r = driver.scene().abs_rect(node.id()).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
}

///|
/// Two plain fields under the root, after one accepted frame.
fn two_fields() -> (
  @signal.SceneDriver,
  @signal.TextBuffer,
  @signal.NodeHandle,
  @signal.TextBuffer,
  @signal.NodeHandle,
) raise {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let a = @signal.TextBuffer::new(scope)
  let b = @signal.TextBuffer::new(scope)
  let na = driver
    .mount_text_field(scope, root, 0xA1UL, a, layout=field_layout())
    .unwrap()
  let nb = driver
    .mount_text_field(scope, root, 0xB1UL, b, layout=field_layout())
    .unwrap()
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  (driver, a, na, b, nb)
}

///|
/// P0-3: an IME event lands only under the session the host was given, and
/// only on the plain field that owns it.
test "IME events of an earlier session are dropped, not applied to the new owner" {
  let (driver, a, na, b, nb) = two_fields()
  click_node(driver, na)
  let s = driver.ime_session()
  // Unstamped and future sessions are not the current one either.
  assert_false(driver.push_ime_marked("x", session=0U))
  assert_false(driver.push_ime_commit("x", session=s + 1U))
  assert_true(driver.push_ime_marked("ni", session=s))
  assert_eq(a.marked(), "ni")
  click_node(driver, nb)
  assert_true(driver.ime_session() != s)
  // Rule L1: clicking the other field commits "ni" into `a` (one edit)
  // and ends the old host session; a late event for it is still stale.
  assert_eq(driver.take_actions(), [TextEdited(na.key()), DiscardIme(s)])
  let stale = driver.dispatch_log().stale_ime()
  // The `compositionend` of the field just left arrives late.
  assert_false(driver.push_ime_commit("你", session=s))
  assert_false(driver.push_ime_marked("hao", session=s))
  assert_false(driver.push_ime_unmark(session=s))
  assert_eq(driver.dispatch_log().stale_ime(), stale + 3)
  // The late events changed nothing: `a` holds exactly the text the
  // handoff committed, and none of it landed in `b`.
  assert_eq(a.text(), "ni")
  assert_eq(b.text(), "")
  assert_false(b.is_composing())
  assert_eq(driver.take_actions(), [])
  assert_true(driver.push_ime_commit("好", session=driver.ime_session()))
  assert_eq(b.text(), "好")
}

///|
test "a secret field never takes an IME commit, even under the current session" {
  let (_, driver) = sig_driver()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let secret = @signal.SecretBuffer::new(driver.root_scope())
  let node = driver
    .mount_secret_field(
      driver.root_scope(),
      root,
      0x5EC8UL,
      secret,
      layout=field_layout(),
    )
    .unwrap()
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  click_node(driver, node)
  assert_eq(driver.scene().focused_id(), node.id())
  assert_false(driver.push_ime_commit("pw", session=driver.ime_session()))
  assert_false(driver.push_ime_unmark(session=driver.ime_session()))
  assert_false(secret.has_value())
  assert_eq(driver.take_actions(), [])
}

///|
test "a stale IME key is dropped at L0 while a stale plain key still types" {
  let (driver, a, na, b, nb) = two_fields()
  click_node(driver, na)
  let s = driver.ime_session()
  click_node(driver, nb)
  let ime_key : @signal.KeyInput = {
    ..@signal.KeyInput::key(@engine.vk_return),
    synthetic_ime: true,
    ime_session: s,
  }
  assert_eq(driver.push_key(ime_key), L0)
  assert_eq(driver.dispatch_log().stale_ime(), 1)
  // The host stamps every key; one typed right after the click, under the
  // session it last saw, belongs to the field now focused.
  assert_eq(
    driver.push_key({ ..@signal.KeyInput::text("z"), ime_session: s, }),
    L1,
  )
  assert_eq(a.text(), "")
  assert_eq(b.text(), "z")
}

///|
/// P1-5: a press focuses the nearest focusable ancestor, so a row click hands
/// keyboard navigation to its list.
test "clicking a VirtualList row focuses the list for arrow keys" {
  let (driver, list, _) = virtual_list_fixture()
  let scene = driver.scene()
  assert_true(scene.set_control_flags(list.id(), @engine.ctrl_focusable))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  let row = list.row_id(3).unwrap()
  let r = scene.abs_rect(row).unwrap()
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  driver.push_pointer(r.x + 2.0, r.y + 2.0, Up)
  assert_eq(scene.focused_id(), list.id())
  assert_eq(driver.push_key(@signal.KeyInput::key(@engine.vk_down)), L1a)
}

///|
test "clipboard chords belong to a focused field only and match exactly" {
  let (driver, buf, node) = field_fixture(initial="hello")
  let scene = driver.scene()
  let root = driver.root().unwrap()
  let copy = @engine.chord_char(@engine.mod_meta, 'c')
  let shift_copy = @engine.chord_char(@engine.mod_meta | @engine.mod_shift, 'c')
  assert_true(scene.set_action(root.id(), 0, 91))
  assert_true(scene.set_keymap(root.id(), [copy, shift_copy], [31U, 32U]))
  driver.set_clipboard_reader(Some(() => " world"))
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  // No field focused: primary-mod C is the app's to bind.
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'c')), L3)
  assert_true(driver.take_actions() == [Command(31U, 0, 91)])
  click_node(driver, node)
  assert_eq(scene.focused_id(), node.id())
  // With Shift added it is no clipboard chord either.
  let shifted = @signal.KeyInput::chord(
    @engine.mod_meta | @engine.mod_shift,
    'c',
  )
  assert_eq(driver.push_key(shifted), L3)
  assert_true(driver.take_actions() == [Command(32U, 0, 91)])
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'a')), L2)
  assert_eq(buf.selected_text(), "hello")
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'c')), L2)
  assert_eq(driver.take_actions(), [ClipboardWrite("hello")])
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'v')), L2)
  assert_eq(buf.text(), " world")
  assert_eq(driver.take_actions(), [TextEdited(node.key())])
}

///|
/// P1-6, as amended by rule L1: a focus scope that moves focus off a
/// composing field is a valid handoff, so it commits; only hiding or
/// disposing the field itself discards.
test "a focus scope that moves focus off a composing field commits it" {
  let (_, driver) = sig_driver()
  let scene = driver.scene()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let owner = driver.root_scope()
  let buf = @signal.TextBuffer::new(owner)
  let field = driver
    .mount_text_field(owner, root, 0xF3UL, buf, layout=field_layout())
    .unwrap()
  let show = owner.signal(false)
  @signal.show_in(owner, root, () => show.get(), sc => {
    let n = @signal.NodeHandle::box(sc, scene, 0xD1UL, layout=field_layout())
    scene.set_control_flags(n.id(), @engine.ctrl_focusable) |> ignore
    scene.set_focus_scope(n.id(), @engine.scope_trap | @engine.scope_autofocus)
    |> ignore
    n
  })
  assert_true(driver.frame(shaper) is Staged(_))
  click_node(driver, field)
  let s = driver.ime_session()
  assert_true(driver.push_ime_marked("ni", session=s))
  show.set(true)
  assert_true(driver.frame(shaper) is Staged(_))
  assert_true(scene.focused_id() != field.id())
  assert_false(buf.is_composing())
  assert_true(driver.ime_session() != s)
  assert_eq(buf.text(), "ni")
  assert_eq(buf.discard_requests(), 0)
  assert_eq(driver.take_actions(), [TextEdited(field.key()), DiscardIme(s)])
  assert_eq(driver.ime_model(), None)
}

///|
test "hiding a composing field discards it and blocks typing into it" {
  let (driver, buf, node) = field_fixture(initial="")
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  click_node(driver, node)
  let s = driver.ime_session()
  assert_true(driver.push_ime_marked("ni", session=s))
  assert_true(driver.set_hidden(node, true))
  assert_false(buf.is_composing())
  assert_eq(driver.take_actions(), [DiscardIme(s)])
  assert_eq(driver.push_key(@signal.KeyInput::text("x")), Unhandled)
  assert_false(driver.push_ime_commit("x", session=driver.ime_session()))
  driver.encode_ax_packet_v5(1U) |> ignore
  assert_false(driver.push_ax_action(3, node.key(), value="x"))
  assert_eq(buf.text(), "")
  assert_true(driver.set_hidden(node, false))
  assert_eq(driver.push_key(@signal.KeyInput::text("y")), L1)
  assert_eq(buf.text(), "y")
}

///|
test "an AX SetValue over a composition discards it and moves the session" {
  let (driver, buf, node) = field_fixture(initial="ab")
  assert_true(
    driver.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_),
  )
  driver.encode_ax_packet_v5(1U) |> ignore
  click_node(driver, node)
  let s = driver.ime_session()
  assert_true(driver.push_ime_marked("ni", session=s))
  assert_true(driver.push_ax_action(3, node.key(), value="typed"))
  assert_eq(buf.text(), "typed")
  assert_false(buf.is_composing())
  assert_true(driver.ime_session() != s)
  assert_eq(driver.take_actions(), [DiscardIme(s), TextEdited(node.key())])
  // The composition's late commit cannot land on the new text.
  assert_false(driver.push_ime_commit("你", session=s))
  assert_eq(buf.text(), "typed")
}

///|
/// P0-4: whether a frame is owed is read off the driver's state.
test "needs_frame reports in-flight frames, queued input, actions and effects" {
  let (_, driver) = sig_driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_false(driver.needs_frame())
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let label = scope.signal("a")
  let node = @signal.NodeHandle::text(scope, driver.scene(), 0x7EUL, "a")
  assert_true(root.append(node))
  node.bind_text(() => label.get())
  assert_true(driver.register_action(node, 3))
  assert_true(driver.needs_frame())
  assert_true(driver.frame(shaper) is Staged(_))
  assert_false(driver.needs_frame())
  // A changed source the frame has not drawn yet.
  label.set("b")
  assert_true(driver.needs_frame())
  assert_true(
    driver.begin_frame(300.0, 400.0, 1.0, @nb.Color::rgb(0, 0, 0), shaper)
    is Staged(_),
  )
  // In flight, then input queued behind a Retry.
  assert_true(driver.needs_frame())
  driver.on_submit_result(Retry)
  click_node(driver, node)
  assert_true(driver.pending_input() > 0)
  assert_true(driver.needs_frame())
  // The replayed click leaves an action the host has not taken.
  driver.on_submit_result(Accepted)
  assert_eq(driver.pending_input(), 0)
  assert_true(driver.needs_frame())
  assert_eq(driver.take_actions(), [Invoke(3, "", node.key())])
  assert_false(driver.needs_frame())
  // A structural write.
  let more = @signal.NodeHandle::text(scope, driver.scene(), 0x7FUL, "c")
  assert_true(root.append(more))
  assert_true(driver.needs_frame())
}

///|
/// P1-9: a `batch` runs the payload and keymap effects before the frame, so
/// the frame sees no effect run; it must still stage the newer tables.
test "batch-flushed payloads and keymaps are staged, not skipped as unchanged" {
  let (graph, driver) = sig_driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.mount_root(1UL, layout=sig_root_layout()).unwrap()
  let scope = driver.root_scope()
  let payload = scope.signal("old")
  let chord = @engine.chord_char(@engine.mod_meta, 'k')
  let cmd = scope.signal(40U)
  root.bind_keymap(() => ([chord], [cmd.get()]), action=(0, 92)) |> ignore
  let action = @signal.NodeHandle::text(scope, driver.scene(), 0x80UL, "Go")
  assert_true(root.append(action))
  assert_true(driver.register_action(action, 7, payload=() => payload.get()))
  assert_true(driver.frame(shaper) is Staged(_))
  // Each table on its own: neither may hide behind the other's change.
  graph.batch(() => payload.set("new"))
  assert_true(driver.frame(shaper) is Staged(_))
  click_node(driver, action)
  assert_eq(driver.take_actions(), [Invoke(7, "new", action.key())])
  graph.batch(() => cmd.set(41U))
  assert_true(driver.frame(shaper) is Staged(_))
  assert_eq(driver.push_key(@signal.KeyInput::chord(@engine.mod_meta, 'k')), L3)
  assert_true(driver.take_actions() == [Command(41U, 0, 92)])
}
