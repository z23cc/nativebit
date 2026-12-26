///|
/// A bundle whose `press` action runs `on_press`, as app code ending its own window would.
priv struct PressBundle {
  host : @runtime_abi.RuntimeHost
  on_press : Ref[() -> Unit]
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn mount(self, scope, root) {
  let box = self.host.nb_rt_create_box(scope, root, 0x20, 0, 0)
  guard box > 0 else { return box }
  let text = self.host.nb_rt_create_text(scope, box, 0x21, 0, "press", 0)
  guard text > 0 else { return text }
  let act = self.host.nb_rt_register_action(scope, box, "press")
  if act < 0 {
    act
  } else {
    0
  }
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn dispatch(self, _, _, _) {
  (self.on_press.val)()
  0
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for PressBundle with fn close(_) {
  0
}

///|
fn press_host(on_press : Ref[() -> Unit]) -> @runtime_abi.RuntimeHost raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
  )
  guard host.load_static(PressBundle::{ host, on_press, }) == 0 else {
    fail("press load failed")
  }
  host
}

///|
test "R2-P1-1: a quit waiting behind a close vote meets the unsaved input that arrived before it" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let confirmed = []
  let group = headless_group(backend, cancelled~, confirmed~)
  let actions3 : Array[String] = []
  let sig3 : Ref[@signal_host.SignalHost?] = Ref(None)
  group.turn(m => {
    let owner = m.open(one_text)
    m.open(one_text, role=AuxPanel(owner), on_close=() => true) |> ignore
    // Window 3 has unsaved work once its input landed.
    let w3 = m.open(() => probe_host(actions=actions3), on_close=() => {
      actions3.is_empty()
    })
    sig3.val = m.host(w3)
  })
  let pk3 = publish_ax_and_pack(sig3.val.unwrap(), 0x20UL)
  during_submit(group, 2U, () => {
    group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => {
      ()
    })
    group.dispatch(
      batch([AxAction(3U, Press(pk3), rev=0U), Command(AppQuitRequested(9UL))]),
      _ => (),
    )
    // A second token while one waits goes straight back.
    group.dispatch(batch([Command(AppQuitRequested(10UL))]), _ => ())
    assert_eq(cancelled, [10UL])
    assert_eq(group.quit_state(), Pending(0UL))
  })
  group.step_all()
  group.advance()
  assert_eq(actions3, ["press"])
  assert_eq(group.quit_state(), Idle)
  assert_eq(group.ids(), [3U])
  assert_eq(cancelled, [10UL, 9UL])
  group.finish()
  assert_eq(confirmed, [])
}

///|
test "R2-P1-1: a quit waiting behind a vote that closed every window is accepted" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let confirmed = []
  let group = headless_group(backend, cancelled~, confirmed~)
  group.turn(m => {
    m.open(one_text, primary=true) |> ignore
    m.open(one_text, on_close=() => true) |> ignore
  })
  during_submit(group, 2U, () => {
    group.dispatch(batch([Events(1U, [Signal(1U, 0UL, CloseRequested)])]), _ => {
      ()
    })
    group.dispatch(batch([Command(AppQuitRequested(9UL))]), _ => ())
    assert_eq(group.quit_state(), Pending(0UL))
  })
  group.step_all()
  group.advance()
  assert_eq(group.quit_state(), Accepted(9UL))
  group.finish()
  assert_eq(confirmed, [9UL])
  assert_eq(cancelled, [])
}

///|
test "R2-P1-1: a run ending during a close vote hands the waiting quit token back" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let cancelled = []
  let confirmed = []
  let group = headless_group(backend, cancelled~, confirmed~)
  group.turn(m => {
    m.open(one_text, primary=true) |> ignore
    m.open(one_text, on_close=() => true) |> ignore
  })
  during_submit(group, 2U, () => {
    group.dispatch(
      batch([
        Events(1U, [Signal(1U, 0UL, CloseRequested)]),
        Command(AppQuitRequested(9UL)),
      ]),
      _ => (),
    )
    assert_eq(group.quit_state(), Pending(0UL))
  })
  group.finish()
  assert_eq(cancelled, [9UL])
  assert_eq(confirmed, [])
}

///|
/// An unguarded primary gets a window menu command during submit, an
/// application menu command and a toolbar action, then `trigger`; only window 2 is guarded.
/// Returns what had run by the time window 2 was asked, and what ran in the end.
fn unguarded_primary_commands(
  trigger : @host.DispatchItem,
) -> (Array[String], Array[String], @signal_desktop.SignalWindowGroup) raise {
  let backend = @signal_desktop.HeadlessWindows::new()
  let ran : Array[String] = []
  let at_ask : Array[String] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      let base = backend.create(req)
      { ..base, toolbar_action: Some(idx => ran.push("toolbar:\{idx}")), }
    },
    cancel_quit=_ => (),
    on_app_menu=(_, item) => ran.push("app:\{item}"),
  )
  group.turn(m => {
    m.open(one_text, primary=true, on_menu_command=(_, item) => {
      ran.push("save:\{item}")
    })
    |> ignore
    m.open(one_text, on_close=() => {
      at_ask.append(ran)
      true
    })
    |> ignore
  })
  during_submit(group, 1U, () => {
    group.dispatch(
      batch([
        Command(MenuCommand(1U, 1UL, 10U)),
        Command(MenuCommand(0U, 2UL, 20U)),
        Command(ToolbarAction(1U, 3U)),
        trigger,
      ]),
      _ => (),
    )
    // Window 2 is ready, but the primary still owes its commands.
    assert_eq(at_ask, [])
  })
  group.step_all()
  group.advance()
  (at_ask, ran, group)
}

///|
test "R2-P1-2: an unguarded primary's commands run before a quit is decided" {
  let (at_ask, ran, group) = unguarded_primary_commands(
    Command(AppQuitRequested(5UL)),
  )
  assert_eq(at_ask, ["save:10", "app:20", "toolbar:3"])
  assert_eq(ran, ["save:10", "app:20", "toolbar:3"])
  assert_eq(group.quit_state(), Accepted(5UL))
  group.finish()
}

///|
test "R2-P1-2: an unguarded primary's commands run before its close is decided" {
  let (at_ask, ran, group) = unguarded_primary_commands(
    Events(1U, [Signal(1U, 0UL, CloseRequested)]),
  )
  assert_eq(at_ask, ["save:10", "app:20", "toolbar:3"])
  assert_eq(ran, ["save:10", "app:20", "toolbar:3"])
  assert_eq(group.ids(), [])
  group.finish()
}

///|
test "R2-P1-3: application menu commands queued by a closing window move on in order" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let app_menus = []
  let group = headless_group(backend, on_app_menu=(rev, item) => {
    app_menus.push((rev, item))
  })
  group.turn(m => {
    m.open(one_text) |> ignore
    m.open(one_text) |> ignore
  })
  during_submit(group, 1U, () => {
    group.dispatch(
      batch([
        Command(MenuCommand(0U, 3UL, 4U)),
        Command(MenuCommand(0U, 5UL, 6U)),
      ]),
      _ => (),
    )
    assert_eq(app_menus, [])
  })
  group.turn(m => assert_true(m.close(1U)))
  group.advance()
  assert_eq(app_menus, [(3UL, 4U), (5UL, 6U)])
  assert_eq(group.ids(), [2U])
  group.finish()
}

///|
test "R2-P1-3: application menu commands are dropped with the last window" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let app_menus = []
  let group = headless_group(backend, on_app_menu=(rev, item) => {
    app_menus.push((rev, item))
  })
  group.turn(m => m.open(one_text) |> ignore)
  during_submit(group, 1U, () => {
    group.dispatch(batch([Command(MenuCommand(0U, 3UL, 4U))]), _ => ())
  })
  group.turn(m => assert_true(m.close(1U)))
  group.advance()
  group.flush()
  assert_eq(app_menus, [])
  assert_eq(group.ids(), [])
  group.finish()
}

///|
test "R2-P1-4: a menu command after input that ended its window does not run there" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let menus = []
  let app_menus = []
  let group = headless_group(backend, on_app_menu=(rev, item) => {
    app_menus.push((rev, item))
  })
  let on_press : Ref[() -> Unit] = Ref(() => ())
  let sig1 : Ref[@signal_host.SignalHost?] = Ref(None)
  group.turn(m => {
    let w1 = m.open(() => press_host(on_press), on_menu_command=(rev, item) => {
      menus.push((rev, item))
    })
    m.open(one_text) |> ignore
    sig1.val = m.host(w1)
  })
  let s1 = sig1.val.unwrap()
  on_press.val = () => s1.request_exit()
  let pk1 = publish_ax_and_pack(s1, 0x20UL)
  group.dispatch(
    batch([
      AxAction(1U, Press(pk1), rev=0U),
      Command(MenuCommand(1U, 7UL, 8U)),
      Command(MenuCommand(0U, 9UL, 10U)),
    ]),
    _ => (),
  )
  group.advance()
  assert_eq(menus, [])
  // The application menu command runs in the window application menus moved to.
  assert_eq(app_menus, [(9UL, 10U)])
  assert_eq(group.ids(), [2U])
  group.finish()
}

///|
test "R2-P1-4: an application menu command whose window input ended moves to the next window" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let app_menus = []
  let group = headless_group(backend, on_app_menu=(rev, item) => {
    app_menus.push((rev, item))
  })
  let on_press : Ref[() -> Unit] = Ref(() => ())
  let sig1 : Ref[@signal_host.SignalHost?] = Ref(None)
  group.turn(m => {
    sig1.val = m.host(m.open(() => press_host(on_press)))
    m.open(one_text) |> ignore
  })
  let s1 = sig1.val.unwrap()
  on_press.val = () => s1.request_exit()
  let pk1 = publish_ax_and_pack(s1, 0x20UL)
  // Window 1 runs application menus until its own input, landing first, ends it.
  group.dispatch(
    batch([AxAction(1U, Press(pk1), rev=0U), Command(MenuCommand(0U, 9UL, 10U))]),
    _ => (),
  )
  group.advance()
  assert_eq(app_menus, [(9UL, 10U)])
  assert_eq(group.ids(), [2U])
  group.finish()
}
