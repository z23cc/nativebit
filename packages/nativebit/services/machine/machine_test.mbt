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
