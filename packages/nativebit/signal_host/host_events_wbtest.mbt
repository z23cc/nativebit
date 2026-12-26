///|
/// Focuses the first field of `mac_two_fields` with a click and returns the
/// IME session the window now holds.
fn focus_first(
  mac : SignalHost,
  win : RecordingWindow,
  first : @signal.NodeHandle,
) -> UInt32 raise {
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let r = mac.host().driver().scene().abs_rect(first.id()).unwrap()
  mac.handle_events([
    Pointer(1U, 0UL, 1U, Down, Primary, 0U, r.x + 2.0, r.y + 2.0),
    Pointer(1U, 0UL, 1U, Up, Primary, 0U, r.x + 2.0, r.y + 2.0),
  ])
  assert_eq(mac.step(shaper), 0)
  assert_true(win.session != 0U)
  win.session
}

///|
test "A08: a window blur ends the IME session; keys from before it stay out" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = mac.host().driver()
  mac.handle_events([
    Signal(1U, 0UL, WindowFocusChanged(false)),
    typed(s, 1UL, "x"),
  ])
  // The blur is an owner change, as in Elm: a frame, a new session, no IME.
  assert_eq(mac.step(shaper), 0)
  assert_eq(a.text(), "")
  assert_true(driver.ime_model() is None)
  let blurred = win.session
  assert_true(blurred > s)
  mac.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  assert_eq(mac.step(shaper), 0)
  let refocused = win.session
  assert_true(refocused > blurred)
  assert_eq(driver.ime_model().map(m => m.active), Some(true))
  // A key the window stamped before the blur is refused, a new one types.
  mac.handle_events([typed(s, 2UL, "y")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "")
  mac.handle_events([typed(refocused, 1UL, "z")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "z")
  assert_eq(driver.scene().focused_id(), first.id())
}

///|
test "A08: a window blur commits the composition once" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  mac.handle_events(mac_ime_events(s, [SetMarkedText(-1, 0, 2, 0, "ni", [])]))
  mac.step(shaper) |> ignore
  assert_true(a.is_composing())
  mac.handle_events([Signal(1U, 0UL, WindowFocusChanged(false))])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "ni")
  assert_false(a.is_composing())
  assert_eq(win.discards, 1)
  // The host's own late commit quotes the ended session and is dropped.
  mac.handle_events(mac_ime_events(s, [InsertText(-1, 0, "ni")]))
  mac.handle_events([Signal(1U, 0UL, WindowFocusChanged(true))])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "ni")
  mac.handle_events([typed(win.session, 1UL, "!")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "ni!")
}

///|
test "A08: during submit only keys before blur land" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  win.answer = Retry
  mac.handle_events([Scroll(1U, 0UL, None, None, true, 0U, 1.0, 1.0, 0.0, 1.0)])
  retry_with_input(mac, win.during, shaper, () => {
    mac.handle_events([
      typed(s, 1UL, "a"),
      Signal(1U, 0UL, WindowFocusChanged(false)),
      typed(s, 2UL, "b"),
    ])
    assert_eq(a.text(), "")
  })
  assert_eq(a.text(), "a")
  win.answer = Accepted
  mac.step(shaper) |> ignore
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "a")
}

///|
test "A08: a host edit sequence already applied is not applied again" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  mac.handle_events([typed(s, 1UL, "X")])
  mac.step(shaper) |> ignore
  mac.handle_events([typed(s, 1UL, "X")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "X")
  win.answer = Retry
  mac.handle_events([Scroll(1U, 0UL, None, None, true, 0U, 1.0, 1.0, 0.0, 1.0)])
  retry_with_input(mac, win.during, shaper, () => {
    mac.handle_events([typed(s, 2UL, "Y"), typed(s, 2UL, "Y")])
    assert_eq(a.text(), "X")
  })
  assert_eq(a.text(), "XY")
  win.answer = Accepted
  mac.step(shaper) |> ignore
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "XY")
}

///|
test "A08: unmodified chars of an interpreted key name a chord, not text" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  // The window interpreted the key for the field and inserted nothing.
  mac.handle_events([mac_key(s, "x")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "")
  // A key the window did not interpret (no session) still types.
  mac.handle_events([mac_key(0U, "q")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "q")
  // Chords still read their unmodified characters.
  mac.handle_events([mac_key(s, "a", mods=@engine.mod_meta)])
  mac.handle_events([typed(s, 1UL, "z")])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "z")
}

///|
test "A12: a paste after a cut in the same batch pastes what was cut" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  mac.handle_events([typed(s, 1UL, "X")])
  mac.step(shaper) |> ignore
  win.clipboard = "OLD"
  mac.handle_events([
    mac_key(s, "a", mods=@engine.mod_meta),
    mac_key(s, "x", mods=@engine.mod_meta),
    mac_key(s, "v", mods=@engine.mod_meta),
    mac_key(s, "v", mods=@engine.mod_meta),
  ])
  mac.step(shaper) |> ignore
  assert_eq(a.text(), "XX")
  assert_eq(win.clipboard, "X")
}

///|
fn list_host(
  id~ : UInt32 = 1U,
  driver~ : @signal.SceneDriver = @signal.SceneDriver::new(@signal.Graph::new()),
  on_close? : () -> Bool,
  cancel_quit? : (UInt64) -> Unit,
  on_toolbar_action? : (UInt32) -> Unit,
) -> (SignalHost, RecordingWindow, @runtime_abi.RuntimeHost) raise {
  let host = @runtime_abi.RuntimeHost::new(
    driver,
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let tpl =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,
    #| "slots":[{"slot_id":"t","kind":"text","field":"title"}]}]}
  assert_eq(host.load(bundle, tpl), 0)
  let win : RecordingWindow = {
    id,
    drop_changes: [],
    submits: 0,
    discards: 0,
    ime_models: 0,
    session: 0U,
    clipboard: "",
    answer: Accepted,
    ax_on: false,
    ax_accepts: true,
    ax_packets: [],
    now: 1_000_000_000UL,
    tick: 0UL,
    expire: false,
    during: Ref(() => ()),
  }
  let desktop = SignalHost::new(
    host,
    win,
    width_pt=300.0,
    height_pt=500.0,
    on_close?,
    cancel_quit?,
    on_toolbar_action?,
  )
  (desktop, win, host)
}

///|
fn list_offset(host : @runtime_abi.RuntimeHost) -> Double {
  let scene = host.driver().scene()
  scene.scroll_offset_d(scene.find_by_key(11UL)).unwrap().1
}

///|
test "A11: a discrete wheel glides on the frame clock, one tick per frame" {
  let (mac, win, host) = list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(mac.step(shaper), 0)
  let scene = host.driver().scene()
  let r = scene.abs_rect(scene.find_by_key(11UL)).unwrap()
  mac.handle_events([
    Scroll(1U, win.now, None, None, false, 0U, r.x + 5.0, r.y + 5.0, 0.0, 40.0),
  ])
  assert_eq(mac.step(shaper), 0)
  let after_wheel = list_offset(host)
  assert_true(after_wheel > 0.0)
  // The glide keeps the loop awake and moves the list on each later frame.
  assert_true(mac.needs_frame())
  win.now = win.now + 50_000_000UL
  assert_eq(mac.step(shaper), 0)
  let glided = list_offset(host)
  assert_true(glided > after_wheel)
  // It comes to rest, and the loop goes idle.
  let mut frames = 0
  while mac.needs_frame() && frames < 200 {
    win.now = win.now + 16_000_000UL
    mac.step(shaper) |> ignore
    frames = frames + 1
  }
  assert_true(frames < 200)
  assert_false(mac.needs_frame())
}

///|
test "A07: after UnsupportedFeature nothing is resubmitted until something changes" {
  let (mac, win, a, first, _) = mac_two_fields()
  let s = focus_first(mac, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = mac.host().driver()
  // A structural change leaves hit-table work behind the refused frame.
  driver.set_hidden(first, true) |> ignore
  driver.set_hidden(first, false) |> ignore
  mac.handle_events([typed(s, 1UL, "x")])
  win.answer = UnsupportedFeature
  assert_eq(mac.step(shaper), 2)
  let refused = win.submits
  win.answer = Accepted
  for _ in 0..<3 {
    assert_false(mac.needs_frame())
    mac.step(shaper) |> ignore
  }
  assert_eq(win.submits, refused)
  // Input ends the halt, but one that changes nothing sends nothing (rule I3).
  let before = driver.scene().hovered_id()
  mac.handle_events([Pointer(1U, 0UL, 0U, Move, Primary, 0U, -1.0, -1.0)])
  assert_eq(driver.scene().hovered_id(), before)
  assert_false(mac.needs_frame())
  assert_eq(mac.step(shaper), -2)
  assert_eq(win.submits, refused)
  // Input that changes what the window shows is drawn, with the refused edit.
  mac.handle_events([typed(s, 2UL, "y")])
  assert_true(mac.needs_frame())
  assert_eq(mac.step(shaper), 0)
  assert_eq(win.submits, refused + 1)
  assert_eq(a.text(), "xy")
}

///|
test "A07: a hover after UnsupportedFeature is drawn when it shows, and only then" {
  for shows in [false, true] {
    let (mac, win, _, first, _) = mac_two_fields()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let driver = mac.host().driver()
    if shows {
      first.bind_style_deltas(() => {
        [
          {
            mask: @engine.StateMask::hover(),
            patch: @engine.patch().opacity(0.5),
          },
        ]
      })
    }
    let s = focus_first(mac, win, first)
    mac.handle_events([Pointer(1U, 0UL, 0U, Move, Primary, 0U, 290.0, 490.0)])
    mac.step(shaper) |> ignore
    mac.handle_events([typed(s, 1UL, "x")])
    win.answer = UnsupportedFeature
    assert_eq(mac.step(shaper), 2)
    let refused = win.submits
    win.answer = Accepted
    let r = driver.scene().abs_rect(first.id()).unwrap()
    let hover = () => {
      mac.handle_events([
        Pointer(1U, 0UL, 0U, Move, Primary, 0U, r.x + 2.0, r.y + 2.0),
      ])
    }
    hover()
    assert_eq(driver.scene().hovered_id(), first.id())
    assert_eq(mac.needs_frame(), shows)
    assert_eq(mac.step(shaper), if shows { 0 } else { -2 })
    let expected = refused + (if shows { 1 } else { 0 })
    assert_eq(win.submits, expected)
    hover()
    assert_false(mac.needs_frame())
    assert_eq(mac.step(shaper), -2)
    assert_eq(win.submits, expected)
  }
}

///|
test "A09: an app reading the window appearance follows AppearanceChanged" {
  let (mac, win, _, _, _) = mac_two_fields()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = mac.host().driver()
  assert_eq(mac.step(shaper), 0)
  // No one reads it yet: the signal draws nothing.
  let submits = win.submits
  mac.handle_events([Signal(1U, 0UL, AppearanceChanged(true))])
  assert_false(mac.needs_frame())
  assert_eq(win.submits, submits)
  let seen = []
  driver.root_scope().effect(() => seen.push(driver.dark_appearance()))
  driver.graph().flush() |> ignore
  let layouts = driver.layout_runs()
  for dark in [false, true, false] {
    mac.handle_events([Signal(1U, 0UL, AppearanceChanged(dark))])
    mac.step(shaper) |> ignore
  }
  assert_eq(seen, [true, false, true, false])
  assert_eq(driver.layout_runs(), layouts)
  assert_eq(win.discards, 0)
}
