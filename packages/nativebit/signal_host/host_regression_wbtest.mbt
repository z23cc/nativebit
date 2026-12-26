///|
fn refocus_window(
  sig : SignalHost,
  shaper : @engine.DeterministicMetricsShaper,
) -> Unit raise {
  sig.handle_events([Signal(1U, 0UL, WindowFocusChanged(false))])
  assert_eq(sig.step(shaper), 0)
  sig.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  assert_eq(sig.step(shaper), 0)
}

///|
test "A08: a refocused secret field keeps IME disabled and types unstamped keys" {
  let (sig, win, plain, _, shaper) = ime_fixture()
  let driver = sig.host().driver()
  let root = driver.root().unwrap()
  let secret = @signal.SecretBuffer::new(root.scope())
  let field = driver
    .mount_secret_field(
      root.scope(),
      root,
      41UL,
      secret,
      layout=@engine.LayoutStyle::default().with_h(Pt(24.0)),
    )
    .unwrap()
  assert_eq(sig.step(shaper), 0)
  assert_true(win.models.last().unwrap().0)
  ime_click(sig, field)
  settle_ime(sig, shaper)
  assert_eq(driver.scene().focused_id(), field.id())
  assert_false(win.models.last().unwrap().0)
  sig.handle_events([mac_key(0U, "p")])
  settle_ime(sig, shaper)
  sig.handle_events([
    Signal(1U, 0UL, WindowFocusChanged(false)),
    mac_key(0U, "x"),
  ])
  assert_eq(sig.step(shaper), 0)
  sig.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  assert_eq(sig.step(shaper), 0)
  assert_false(win.models.last().unwrap().0)
  sig.handle_events([mac_key(0U, "4")])
  settle_ime(sig, shaper)
  assert_true(secret.with_plaintext(text => text == "p4"))
  assert_eq(plain.text(), "")
  assert_false(win.models.last().unwrap().0)
}

///|
test "A08/A12: stamped Cmd chords read a pending copy then the system clipboard after a cut" {
  let (mac, win, field, first, _) = mac_two_fields()
  let before = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  refocus_window(mac, shaper)
  let session = win.session
  assert_eq(session, before + 2U)
  let cmd = key => mac_key(session, key, mods=@engine.mod_meta)
  mac.handle_events([typed(session, 1UL, "a"), typed(session, 2UL, "b")])
  settle_ime(mac, shaper)
  win.clipboard = "old"
  mac.handle_events([cmd("a"), cmd("c"), cmd("v")])
  // Paste reads the copy of its own batch; the copy reaches the system
  // clipboard once the batch is through.
  assert_eq(win.clipboard, "ab")
  assert_eq(field.text(), "ab")
  assert_eq(field.selected_text(), "")
  win.clipboard = "other"
  mac.handle_events([cmd("a"), cmd("x")])
  assert_eq(field.text(), "")
  assert_eq(win.clipboard, "ab")
  // A different application replaces the clipboard between polls.
  win.clipboard = "new"
  mac.handle_events([cmd("v")])
  settle_ime(mac, shaper)
  assert_eq(field.text(), "new")
}

///|
test "A08: AltGr inserts the interpreted character even when the physical chord names q" {
  let (sig, win, field, _, shaper) = ime_fixture()
  let session = win.models.last().unwrap().1
  assert_true(session > 0U)
  sig.handle_events([
    Key(
      1U,
      0UL,
      12U,
      @engine.mod_ctrl | @engine.mod_alt,
      Down,
      false,
      false,
      session,
      1UL,
      "q",
      [InsertText(-1, 0, "@")],
    ),
  ])
  settle_ime(sig, shaper)
  assert_eq(field.text(), "@")
  assert_eq(win.models.last().unwrap().2, 1UL)
}

///|
/// TSF starts a marked range and then replaces its two UTF-16 units on commit.
fn mark_ni(session : UInt32, seq : UInt64) -> @engine.HostEvent {
  Key(
    1U,
    0UL,
    @engine.key_code_synthetic_ime,
    0U,
    Down,
    false,
    true,
    session,
    seq,
    "",
    [SetMarkedText(0, 0, 2, 0, "ni", [])],
  )
}

///|
fn commit_ni(session : UInt32, seq : UInt64) -> @engine.HostEvent {
  Key(
    1U,
    0UL,
    @engine.key_code_synthetic_ime,
    0U,
    Down,
    true,
    true,
    session,
    seq,
    "",
    [InsertText(0, 2, "你")],
  )
}

///|
fn add_plain_field(
  sig : SignalHost,
) -> (@signal.TextBuffer, @signal.NodeHandle) {
  let root = sig.host().driver().root().unwrap()
  let second = @signal.TextBuffer::new(root.scope())
  let node = sig
    .host()
    .driver()
    .mount_text_field(
      root.scope(),
      root,
      42UL,
      second,
      layout=@engine.LayoutStyle::default().with_h(Pt(24.0)),
    )
    .unwrap()
  (second, node)
}

///|
test "A08: composition advances the edit sequence and a new field starts again at one" {
  let (sig, win, first, _, shaper) = ime_fixture()
  let (second, node) = add_plain_field(sig)
  assert_eq(sig.step(shaper), 0)
  let session = win.models.last().unwrap().1
  sig.handle_events([mark_ni(session, 1UL)])
  settle_ime(sig, shaper)
  assert_eq(first.marked(), "ni")
  assert_eq(win.models.last().unwrap().2, 1UL)
  sig.handle_events([commit_ni(session, 2UL), typed(session, 3UL, "a")])
  settle_ime(sig, shaper)
  assert_eq(first.marked(), "")
  assert_eq(first.text(), "你a")
  assert_eq(win.models.last().unwrap().2, 3UL)
  ime_click(sig, node)
  settle_ime(sig, shaper)
  let (active, next, seq, _, _) = win.models.last().unwrap()
  assert_true(active && next > session)
  assert_eq(seq, 0UL)
  sig.handle_events([typed(next, 1UL, "b")])
  settle_ime(sig, shaper)
  assert_eq(second.text(), "b")
  assert_eq(win.models.last().unwrap().2, 1UL)
}

///|
test "A08: repeated blur commits once and a late TSF replacement cannot overwrite it" {
  let (sig, win, field, _, shaper) = ime_fixture()
  let driver = sig.host().driver()
  let session = win.models.last().unwrap().1
  sig.handle_events([mark_ni(session, 1UL)])
  settle_ime(sig, shaper)
  assert_eq(field.marked(), "ni")
  let blur = @engine.HostEvent::Signal(1U, 0UL, WindowFocusChanged(false))
  sig.handle_events([blur, blur])
  assert_eq(driver.ime_session(), session + 1U)
  assert_true(driver.ime_model() is None)
  assert_true(
    driver.has_pending_action(action => action == DiscardIme(session)),
  )
  settle_ime(sig, shaper)
  assert_eq(sig.discards, 1)
  assert_eq(field.text(), "ni")
  assert_false(field.is_composing())
  assert_eq(win.models.last().unwrap(), (false, session + 1U, 0UL, "", 0))
  // TSF may finish replacing the marked range after the window has regained focus.
  sig.handle_events([
    Signal(1U, 0UL, WindowFocusChanged(true)),
    commit_ni(session, 2UL),
  ])
  settle_ime(sig, shaper)
  let next = session + 2U
  assert_eq(win.models.last().unwrap(), (true, next, 0UL, "ni", 2))
  sig.handle_events([typed(next, 1UL, "a")])
  settle_ime(sig, shaper)
  assert_eq(field.text(), "nia")
}

///|
test "A08: Retry replays a marked key before blur and rejects its duplicate host commit" {
  let (mac, win, field, first, _) = mac_two_fields()
  let session = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  mac.handle_events([typed(session, 1UL, "a")])
  win.answer = Retry
  let driver = mac.host().driver()
  retry_with_input(mac, win.during, shaper, () => {
    mac.handle_events([
      Key(1U, 0UL, 45U, 0U, Down, false, false, session, 2UL, "n", [
        SetMarkedText(-1, 0, 1, 0, "n", []),
      ]),
      Signal(1U, 0UL, WindowFocusChanged(false)),
      Key(
        1U,
        0UL,
        @engine.key_code_synthetic_ime,
        0U,
        Down,
        true,
        true,
        session,
        3UL,
        "",
        [InsertText(-1, 0, "n")],
      ),
    ])
    assert_eq(driver.ime_session(), session)
    assert_eq(field.text(), "a")
    assert_false(field.is_composing())
  })
  assert_eq(field.text(), "an")
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  settle_ime(mac, shaper)
  assert_eq(win.session, session + 1U)
  assert_eq(win.discards, 1)
  assert_eq(field.text(), "an")
  assert_false(field.is_composing())
  assert_true(driver.ime_model() is None)
}

///|
test "A08: Retry replays blur and refocus before an old stamped key, then allows Tab and typing" {
  let (mac, win, field, first, second) = mac_two_fields()
  let session = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  mac.handle_events([typed(session, 1UL, "a")])
  win.answer = Retry
  retry_with_input(mac, win.during, shaper, () => {
    mac.handle_events([
      Signal(1U, 0UL, WindowFocusChanged(false)),
      Signal(1U, 0UL, WindowFocusChanged(true)),
      typed(session, 2UL, "b"),
    ])
    assert_eq(mac.host().driver().ime_session(), session)
  })
  assert_eq(mac.host().driver().ime_session(), session + 2U)
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  settle_ime(mac, shaper)
  assert_eq(field.text(), "a")
  let current = win.session
  assert_eq(current, session + 2U)
  // Tab moves the field owner, but the window stamps this entire batch alike.
  mac.handle_events([
    mac_key(current, "", interps=[Selector(@engine.sel_insert_tab)]),
    typed(current, 1UL, "c"),
  ])
  settle_ime(mac, shaper)
  assert_eq(field.text(), "a")
  assert_eq(second.text(), "c")
}

///|
test "A08: a click while blurred focuses a field but IME waits for window focus" {
  let (sig, win, first, _, shaper) = ime_fixture()
  let driver = sig.host().driver()
  let (second, node) = add_plain_field(sig)
  assert_eq(sig.step(shaper), 0)
  let session = win.models.last().unwrap().1
  sig.handle_events([
    Signal(1U, 0UL, WindowFocusChanged(false)),
    mark_ni(session, 1UL),
  ])
  assert_false(first.is_composing())
  sig.handle_events([commit_ni(session, 2UL)])
  assert_eq(first.text(), "")
  ime_click(sig, node)
  settle_ime(sig, shaper)
  assert_eq(driver.scene().focused_id(), node.id())
  assert_true(driver.ime_model() is None)
  assert_false(win.models.last().unwrap().0)
  sig.handle_events([mac_key(0U, "a")])
  assert_eq(second.text(), "")
  sig.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  assert_eq(sig.step(shaper), 0)
  let (active, next, seq, _, _) = win.models.last().unwrap()
  assert_true(active && next > session)
  assert_eq(seq, 0UL)
  sig.handle_events([mark_ni(next, 1UL), commit_ni(next, 2UL)])
  settle_ime(sig, shaper)
  assert_eq(second.text(), "你")
  assert_eq(first.text(), "")
}

///|
test "A08: a stamped F5 types nothing and a Ctrl chord reaches the keymap" {
  let (mac, win, field, first, _) = mac_two_fields()
  let driver = mac.host().driver()
  assert_true(
    driver
    .root()
    .unwrap()
    .bind_keymap(
      () => ([@engine.chord_char(@engine.mod_ctrl, 'g')], [17U]),
      action=(0, 7),
    ),
  )
  let before = focus_first(mac, win, first)
  refocus_window(mac, @engine.DeterministicMetricsShaper::new())
  let session = win.session
  assert_eq(session, before + 2U)
  mac.handle_events([mac_key(before, "g", mods=@engine.mod_ctrl)])
  assert_true(driver.take_actions().is_empty())
  mac.handle_events([
    Key(
      1U,
      0UL,
      @engine.vk_f5,
      0U,
      Down,
      false,
      false,
      session,
      0UL,
      "\uF708",
      [],
    ),
    mac_key(session, "g", mods=@engine.mod_ctrl),
  ])
  assert_eq(driver.take_actions(), [Command(17U, 0, 7)])
  assert_eq(field.text(), "")
}

///|
test "A09/A08: Ctrl chords observe queued appearance in order after Retry without layout" {
  let (mac, win, field, first, _) = mac_two_fields()
  let driver = mac.host().driver()
  let root = driver.root().unwrap()
  let seen = []
  let chord = @engine.chord_char(@engine.mod_ctrl, 'n')
  assert_true(
    driver.on_keys(root, () => {
      [(chord, () => seen.push(driver.dark_appearance()))]
    }),
  )
  root.bind_paint(() => {
    if driver.dark_appearance() {
      Some(@engine.PaintStyle::default())
    } else {
      None
    }
  })
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  mac.handle_events([typed(s, 1UL, "a")])
  let mut layouts = 0
  retry_with_input(mac, win.during, shaper, () => {
    layouts = driver.layout_runs()
    let ctrl_n = mac_key(s, "n", mods=@engine.mod_ctrl)
    mac.handle_events([ctrl_n, Signal(1U, 0UL, AppearanceChanged(true)), ctrl_n])
    assert_true(seen.is_empty())
    assert_false(driver.dark_appearance())
  })
  assert_eq(seen, [false, true])
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  assert_eq(seen, [false, true])
  assert_eq(field.text(), "a")
  assert_true(driver.dark_appearance())
  assert_eq(mac.step(shaper), -2)
  assert_eq(driver.layout_runs(), layouts)
}

///|
fn scroll_list(
  mac : SignalHost,
  win : RecordingWindow,
  precise~ : Bool = false,
) -> Unit {
  let scene = mac.host().driver().scene()
  let r = scene.abs_rect(scene.find_by_key(11UL)).unwrap()
  mac.handle_events([
    Scroll(
      1U,
      win.now,
      None,
      None,
      precise,
      0U,
      r.x + 5.0,
      r.y + 5.0,
      0.0,
      40.0,
    ),
  ])
}

///|
test "A11: precise scrolling settles after one frame without engine inertia" {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  scroll_list(mac, win, precise=true)
  assert_eq(mac.step(shaper), 0)
  assert_true(list_offset(host) > 0.0)
  assert_false(mac.needs_frame())
}

///|
test "A11: occlusion pauses a live glide and lets the host sleep" {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  scroll_list(mac, win)
  assert_eq(mac.step(shaper), 0)
  let offset = list_offset(host)
  assert_true(mac.needs_frame())
  mac.handle_events([Signal(1U, win.now, WindowOccluded)])
  win.now += 16_000_000UL
  assert_false(mac.needs_frame())
  assert_eq(mac.step(shaper), -2)
  assert_eq(list_offset(host), offset)
  mac.handle_events([Signal(1U, win.now, WindowExposed)])
  assert_eq(mac.step(shaper), 0)
  assert_true(list_offset(host) > offset)
}

///|
test "A11: a wheel timestamp alone cannot drive inertia without a frame clock" {
  let (_, _, host) = list_host()
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(host.mount(), 0)
  assert_true(driver.frame(shaper) is Staged(_))
  let scene = driver.scene()
  let r = scene.abs_rect(scene.find_by_key(11UL)).unwrap()
  assert_true(
    driver.push_scroll(
      r.x + 5.0,
      r.y + 5.0,
      0.0,
      40.0,
      now_ns=1_000_000_000UL,
      precise=false,
    ),
  )
  assert_true(driver.frame(shaper) is Staged(_))
  let offset = list_offset(host)
  assert_true(offset > 0.0)
  assert_false(driver.needs_frame())
  assert_true(driver.frame(shaper) is Unchanged)
  assert_eq(list_offset(host), offset)
}

///|
test "A11: wheel motion advances once per staged frame across Retry" {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  scroll_list(mac, win)
  win.answer = Retry
  assert_eq(mac.step(shaper), 1)
  let first = list_offset(host)
  assert_true(first > 0.0)
  win.now += 16_000_000UL
  assert_eq(mac.step(shaper), 1)
  let second = list_offset(host)
  assert_true(second > first)
  win.now += 16_000_000UL
  win.answer = Accepted
  assert_eq(mac.step(shaper), 0)
  let third = list_offset(host)
  assert_true(third > second)
  win.now += 16_000_000UL
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_true(list_offset(host) > third)
}

///|
test "A07: a view signal wakes a halted host while frame tasks wait for rendering to resume" {
  let (mac, win, _, _, _) = mac_two_fields()
  let driver = mac.host().driver()
  let root = driver.root().unwrap()
  let scope = root.scope()
  let painted = scope.signal(false)
  root.bind_paint(() => {
    if painted.get() {
      Some(@engine.PaintStyle::default())
    } else {
      None
    }
  })
  let work = @signal_work.FrameWork::install(driver).unwrap()
  let mut runs = 0
  assert_true(work.on_frame(scope, () => true, () => runs += 1))
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = UnsupportedFeature
  assert_eq(mac.step(shaper), 2)
  assert_eq(runs, 1)
  let submits = win.submits
  win.answer = Accepted
  assert_false(mac.needs_frame())
  assert_eq(mac.step(shaper), -2)
  assert_eq(win.submits, submits)
  assert_eq(runs, 1)
  painted.set(true)
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.submits, submits + 1)
  assert_true(mac.needs_frame())
  mac.step(shaper) |> ignore
  assert_eq(runs, 2)
}

///|
test "A07: viewport change and re-exposure each resubmit a halted frame" {
  let (mac, win, _, _, _) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = UnsupportedFeature
  assert_eq(mac.step(shaper), 2)
  assert_false(mac.needs_frame())
  let submits = win.submits
  mac.handle_events([Signal(1U, 0UL, ViewportChanged(640, 960, 2.0))])
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 2)
  assert_eq(win.submits, submits + 1)
  assert_eq(mac.host().driver().viewport(), (320.0, 480.0))
  mac.handle_events([Signal(1U, 0UL, WindowOccluded)])
  assert_false(mac.needs_frame())
  win.answer = Accepted
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.submits, submits + 2)
  assert_false(mac.needs_frame())
}

///|
test "A07: a layered scene with an open dialog stays idle after UnsupportedFeature" {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let main = driver.mount_layered_root(500UL).unwrap()
  assert_true(
    driver.dialog(
      main.scope(),
      () => true,
      501UL,
      "Confirm?",
      (_, _) => (),
      (_, _) => (),
      _ => (),
    ),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(
    driver.frame(shaper, viewport_w=300.0, viewport_h=500.0, submit=_ => {
      UnsupportedFeature
    })
    is Staged(UnsupportedFeature),
  )
  for _ in 0..<3 {
    assert_false(driver.needs_frame())
    assert_true(driver.frame(shaper) is Unchanged)
  }
}

///|
/// Windows also reports exposure on SIZE_RESTORED without a preceding minimize.
test "A07: WindowExposed alone resubmits a halted frame" {
  let (mac, win, _, _, _) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = UnsupportedFeature
  assert_eq(mac.step(shaper), 2)
  assert_false(mac.needs_frame())
  win.answer = Accepted
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
}
