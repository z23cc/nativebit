///|
test "session edges stay ordered and state watches detach with the window" {
  let s = @machine.Source::new(desktop=true)
  let sc = @signal.Scope::root(@signal.Graph::new())
  let w = s.watch(sc)
  let edges = []
  sc.on_cleanup(
    (s.events().listen)(event => {
      match event {
        Sleep | Wake => edges.push(s.snapshot().session.unwrap().sleeping)
        _ => ()
      }
    }),
  )
  for code in [1, 2, 1, 2, 3, 5, 256 + 127, 31] {
    s.accept(code, "")
  }
  sc.graph().flush() |> ignore
  assert_eq(edges, [true, false, true, false])
  assert_true(
    w.session.get()
    is Some({ sleeping: false, screen_on: false, active: false, }),
  )
  assert_true(
    w.power.get()
    is Some({ percent: None, on_battery: false, low_power: false, }),
  )
  assert_true(
    w.network.get()
    is Some({ online: true, expensive: Some(true), constrained: Some(true), }),
  )
  for code in [4, 6, 256 + 128 + 512 + 81, 16] {
    s.accept(code, "")
  }
  sc.graph().flush() |> ignore
  assert_true(
    w.session.get() is Some({ sleeping: false, screen_on: true, active: true, }),
  )
  assert_true(
    w.power.get()
    is Some({ percent: Some(81), on_battery: true, low_power: true, }),
  )
  assert_true(
    w.network.get()
    is Some({ online: false, expensive: None, constrained: None, }),
  )
  sc.dispose()
  s.publish(Sleep)
  assert_eq(edges.length(), 4)
}

///|
test "physical key legends update with the layout and malformed packets do not replace it" {
  let s = @machine.Source::new()
  let layouts = []
  let off = (s.events().listen)(x => {
    if x is Keyboard(k) {
      layouts.push(k.name)
    }
  })
  s.accept(9, "us\nUS\na" + "\n".repeat(35))
  s.accept(9, "fr\nFrench\nq" + "\n".repeat(35))
  s.accept(9, "bad")
  let k = s.snapshot().layout.unwrap()
  assert_eq(k.printed('A'), Some("q"))
  assert_eq(k.printed('a'), Some("q"))
  assert_eq(k.printed('B'), None)
  assert_eq(k.printed('!'), None)
  assert_eq(layouts, ["US", "French"])
  off()
}

///|
test "lease release, scope exit and shutdown each release once, a late wake cannot resurrect one" {
  let calls = []
  let s = @machine.Source::new(acquire=(_, reason) => {
    Ok(() => calls.push(reason))
  })
  let sc = @signal.Scope::root(@signal.Graph::new())
  assert_true(s.keep_awake(sc, System, " ") is Err(Invalid))
  let a = s.keep_awake(sc, Display, "download").unwrap()
  assert_eq(a.state.get(), Pending)
  for
    (i, expected) in [
      (-1, @machine.Held),
      (-2, Suspended),
      (-1, Held),
      (-3, Denied),
    ] {
    s.accept(i, "")
    sc.graph().flush() |> ignore
    assert_eq(a.state.get(), expected)
  }
  (a.release)()
  (a.release)()
  s.accept(-1, "")
  sc.graph().flush() |> ignore
  assert_eq(a.state.get(), Released)
  s.keep_awake(sc, Display, "presentation") |> ignore
  sc.dispose()
  let root = @signal.Scope::root(@signal.Graph::new())
  let b = s.keep_awake(root, Display, "video").unwrap()
  s.close()
  (b.release)()
  assert_true(s.keep_awake(root, System, "busy") is Err(Closed))
  root.dispose()
  assert_eq(calls, ["download", "presentation", "video"])
}

///|
test "the absent port and the Web never report a visibility change as system sleep" {
  let s = @machine.Source::new()
  let sc = @signal.Scope::root(@signal.Graph::new())
  s.accept(1, "")
  assert_eq(s.snapshot().session, None)
  assert_true(s.keep_awake(sc, System, "run") is Err(Absent(Unsupported)))
  sc.dispose()
}

///|
test "only function keys work alone and late messages cannot activate a replacement" {
  let s = @machine.Source::new()
  let sc = @signal.Scope::root(@signal.Graph::new())
  let next = @signal.Scope::root(@signal.Graph::new())
  let ids : Array[UInt64] = []
  let calls : Array[Int32] = []
  let letter = @engine.chord_char(@engine.mod_ctrl, 'a')
  let f = @engine.chord_key(0U, @engine.vk_f8)
  assert_true(s.shortcut(sc, 1UL, f) is Err(Failure(Absent(Unsupported))))
  s.controls(
    bind=(ticket, chord) => {
      if chord == letter {
        return 1
      }
      calls.push(if chord == 0U { -ticket } else { ticket })
      0
    },
    login=_ => 3,
  )
  next.on_cleanup(
    (s.events().listen)(e => if e is Shortcut(id) { ids.push(id) }),
  )
  assert_true(s.shortcut(sc, 1UL, 0U) is Err(Failure(Invalid)))
  assert_true(
    s.shortcut(sc, 1UL, @engine.chord_char(0U, 'd')) is Err(NeedsModifier),
  )
  assert_true(
    s.shortcut(sc, 1UL, @engine.chord_key(0U, @engine.vk_left))
    is Err(NeedsModifier),
  )
  assert_true(s.shortcut(sc, 1UL, letter) is Err(Taken))
  guard s.shortcut(sc, 1UL, f) is Ok(release) else { fail("F key") }
  assert_true(s.shortcut(sc, 2UL, f) is Err(Taken))
  s.accept(1025, "")
  sc.dispose()
  release()
  assert_true(s.shortcut(sc, 1UL, f) is Err(Failure(Closed)))
  assert_true(s.shortcut(next, 2UL, f) is Ok(_))
  s.accept(1025, "")
  s.accept(1026, "")
  assert_eq(ids, [1UL, 2UL])
  s.close()
  next.dispose()
  assert_eq(calls, [1, -1, 2, -2])
}

///|
test "login reads do not opt in, approval, unavailable and errors stay distinct" {
  let s = @machine.Source::new()
  assert_true(s.login(Read) is Ok(Unavailable))
  assert_true(s.login(Set(true)) is Err(Absent(Unsupported)))
  let calls = []
  s.controls(bind=(_, _) => 1, login=op => {
    calls.push(op)
    match calls.length() {
      1 => 0
      2 => 2
      3 => 1
      4 => -42
      _ => 3
    }
  })
  assert_true(calls.is_empty())
  assert_true(s.login(Read) is Ok(Off))
  assert_true(s.login(Set(true)) is Ok(NeedsApproval))
  assert_true(s.login(OpenSettings) is Ok(On))
  assert_true(s.login(Set(false)) is Err(Os(-42)))
  assert_true(s.login(Read) is Ok(Unavailable))
  s.close()
  assert_true(s.login(Set(true)) is Err(Closed))
  assert_eq(calls, [0, 2, 3, 1, 0])
}

///|
test "hold gets one up, even on overflow, disposal or shutdown" {
  let s = @machine.Source::new(desktop=true)
  s.controls(bind=(_, _) => 0, login=_ => 3)
  let sc = @signal.Scope::root(@signal.Graph::new())
  let edges = []
  guard s.shortcut_hold(sc, 1UL, @engine.chord_key(0U, @engine.vk_f8), v => {
      edges.push(v)
    })
    is Ok(_) else {
    fail("bind")
  }
  for code in [1025, 1025, 65537, 65537, 1025, 10, 65537, 1025] {
    s.accept(code, "")
  }
  sc.dispose()
  s.accept(1025, "")
  assert_eq(edges, [true, false, true, false, true, false])
  let seen = []
  let stop = (s.changes().listen)(value => seen.push(value))
  for code in [0x1234567, 0x1234567, 11, 12, 14] {
    s.accept(code, "")
  }
  assert_eq(s.accent(), Some(0x234567U))
  stop()
  s.accept(13, "")
  assert_eq(s.accent(), None)
  assert_true(
    seen
    is [
      Accent(Some(0x234567U)),
      MemoryPressure(critical=false),
      MemoryPressure(critical=true),
      SpaceChanged,
    ],
  )
}

///|
test "reason is scoped to an attached machine" {
  let source = @machine.Source::new()
  assert_true(source.quit_reason() is None)
  let code = Ref(0)
  source.controls(bind=(_, _) => 0, login=_ => 3, reason=() => code.val)
  assert_true(source.quit_reason() is Some(Interactive))
  code.val = 3
  assert_true(source.quit_reason() is Some(Restart))
  source.close()
  assert_true(source.quit_reason() is None)
}

///|
test "modifier pairs use scoped shortcut tickets, decline without permission, and ignore stale pairs" {
  let s = @machine.Source::new()
  let sc = @signal.Scope::root(@signal.Graph::new())
  assert_true(
    s.double_tap(sc, 42, Control) is Err(Failure(Absent(Unsupported))),
  )
  let result = Ref(2)
  let calls = []
  let ids = []
  let off = (s.events().listen)(event => {
    if event is Shortcut(id) {
      ids.push(id)
    }
  })
  defer off()
  s.controls(
    bind=(t, c) => {
      calls.push((t, c))
      result.val
    },
    login=_ => 3,
  )
  assert_true(s.double_tap(sc, 42, Control) is Err(Failure(Blocked)))
  result.val = 3
  assert_true(
    s.double_tap(sc, 42, Control) is Err(Failure(Absent(Unsupported))),
  )
  result.val = 0
  assert_true(s.double_tap(sc, 42, Control) is Ok(_))
  assert_true(s.double_tap(sc, 43, Control) is Err(Taken))
  assert_true(s.double_tap(sc, 42, Shift) is Err(Taken))
  s.accept(1025, "")
  sc.dispose()
  s.accept(1025, "")
  assert_eq(ids, [42UL])
  assert_eq(calls.last(), Some((1, 0U)))
}
