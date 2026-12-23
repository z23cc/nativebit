///|
fn catch_err(f : () -> Unit raise) -> Error? {
  try {
    f()
    None
  } catch {
    e => Some(e)
  }
}

///|
/// A configurable test bundle for observing mount failures, dispatched actions and host closes.
priv struct ProbeBundle {
  host : @runtime_abi.RuntimeHost
  mount_rc : Int32
  actions : Array[String]
  closes : Ref[Int32]
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn load(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn mount(self, scope, root) {
  if self.mount_rc != 0 {
    return self.mount_rc
  }
  let box = self.host.nb_rt_create_box(scope, root, 0x20, 0, 0)
  guard box > 0 else { return box }
  let text = self.host.nb_rt_create_text(scope, box, 0x21, 0, "probe", 0)
  guard text > 0 else { return text }
  let act = self.host.nb_rt_register_action(scope, box, "press")
  if act < 0 {
    act
  } else {
    0
  }
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn dispatch(
  self,
  action,
  _,
  _,
) {
  self.actions.push(action)
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn flush(_) {
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn drain(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn dispose(_, _) {
  0
}

///|
impl @runtime_abi.BundlePort for ProbeBundle with fn close(self) {
  self.closes.val += 1
  0
}

///|
fn probe_host(
  mount_rc~ : Int32 = 0,
  actions? : Array[String],
  closes? : Ref[Int32],
) -> @runtime_abi.RuntimeHost raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="t@1", platform="test"),
  )
  let bundle : ProbeBundle = {
    host,
    mount_rc,
    actions: actions.unwrap_or([]),
    closes: closes.unwrap_or(Ref(0)),
  }
  guard host.load_static(bundle) == 0 else { fail("probe load failed") }
  host
}

///|
fn pack_node_id(id : @engine.StableId) -> UInt64 {
  (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
}

///|
fn publish_ax_and_pack(sig : @signal_host.SignalHost, key : UInt64) -> UInt64 {
  let d = sig.host().driver()
  ignore(d.encode_ax_publish_packet_v5(1U))
  d.ax_published()
  let id = d.scene().find_by_key(key)
  pack_node_id(id)
}

///|
test "MW-1: zero, duplicate and decreasing window ids raise InvalidWindowId and clean up once" {
  let backend = @signal_desktop.HeadlessWindows::new()
  // `None` keeps HeadlessWindows' own id (matching `port.window_id()`); `Some(id)` overrides it
  // to inject zero, duplicate, or decreasing ids.
  let overrides : Array[UInt32?] = [Some(0U), None, Some(2U), Some(1U)]
  let idx = Ref(0)
  let destroys : Array[UInt32] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      let base = backend.create(req)
      let id = overrides[idx.val].unwrap_or(base.window_id)
      idx.val += 1
      {
        ..base,
        window_id: id,
        destroy: () => {
          destroys.push(id)
          (base.destroy)()
        },
      }
    },
    cancel_quit=_ => (),
  )

  // Window id 0 is rejected.
  let closes0 = Ref(0)
  let mut host0 : @runtime_abi.RuntimeHost? = None
  let r0 = catch_err(() => {
    group.turn(m => {
      m.open(() => {
        let h = probe_host(closes=closes0)
        host0 = Some(h)
        h
      })
      |> ignore
    })
  })
  assert_true(r0 is Some(@signal_desktop.InvalidWindowId(0U)))
  assert_eq(closes0.val, 1)
  assert_true(host0.unwrap().state() is Closed)
  assert_eq(destroys, [0U])
  assert_eq(group.ids(), [])

  // Valid id 2 opens cleanly.
  let mut opened = 0U
  group.turn(m => opened = m.open(one_text))
  assert_eq(opened, 2U)
  assert_eq(group.ids(), [2U])

  // Duplicate id 2 is rejected.
  let closes_dup = Ref(0)
  let mut host_dup : @runtime_abi.RuntimeHost? = None
  let r_dup = catch_err(() => {
    group.turn(m => {
      m.open(() => {
        let h = probe_host(closes=closes_dup)
        host_dup = Some(h)
        h
      })
      |> ignore
    })
  })
  assert_true(r_dup is Some(@signal_desktop.InvalidWindowId(2U)))
  assert_eq(closes_dup.val, 1)
  assert_true(host_dup.unwrap().state() is Closed)
  assert_eq(destroys, [0U, 2U])
  assert_eq(group.ids(), [2U])

  // Decreasing id 1 is rejected.
  let closes_dec = Ref(0)
  let mut host_dec : @runtime_abi.RuntimeHost? = None
  let r_dec = catch_err(() => {
    group.turn(m => {
      m.open(() => {
        let h = probe_host(closes=closes_dec)
        host_dec = Some(h)
        h
      })
      |> ignore
    })
  })
  assert_true(r_dec is Some(@signal_desktop.InvalidWindowId(1U)))
  assert_eq(closes_dec.val, 1)
  assert_true(host_dec.unwrap().state() is Closed)
  assert_eq(destroys, [0U, 2U, 1U])
  assert_eq(group.ids(), [2U])

  group.finish()
}

///|
test "MW-1: fail_next_create closes the host and leaves no window" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  backend.fail_next_create()
  let closes = Ref(0)
  let mut created_host : @runtime_abi.RuntimeHost? = None
  let res = catch_err(() => {
    group.turn(m => {
      m.open(() => {
        let h = probe_host(closes~)
        created_host = Some(h)
        h
      })
      |> ignore
    })
  })
  assert_true(res is Some(@signal_desktop.CreateRefused))
  assert_eq(closes.val, 1)
  assert_true(created_host.unwrap().state() is Closed)
  assert_eq(group.ids(), [])
  assert_eq(group.live_count(), 0)
  assert_true(backend.window(1U) is None)

  // A subsequent open succeeds normally.
  let mut id = 0U
  group.turn(m => id = m.open(one_text))
  assert_eq(id, 1U)
  assert_eq(group.ids(), [1U])
  group.finish()
}

///|
test "MW-1: first-frame MountFailed tears down once, without hooks, and excludes the window" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let closes = Ref(0)
  let closing_calls = Ref(0)
  let done_calls = Ref(0)
  let mut broken_host : @runtime_abi.RuntimeHost? = None
  let res = catch_err(() => {
    group.turn(m => {
      m.open(
        () => {
          let h = probe_host(mount_rc=-13, closes~)
          broken_host = Some(h)
          h
        },
        on_closing=() => closing_calls.val += 1,
        on_close_done=() => done_calls.val += 1,
      )
      |> ignore
    })
  })
  assert_true(res is Some(@signal_host.MountFailed(-13)))
  assert_eq(closes.val, 1)
  assert_true(broken_host.unwrap().state() is Closed)
  // The app never got this window: its hooks do not run.
  assert_eq(closing_calls.val, 0)
  assert_eq(done_calls.val, 0)
  assert_true(backend.window(1U).unwrap().destroyed())
  assert_eq(group.ids(), [])
  assert_eq(group.live_count(), 0)
  let destroy_count = backend
    .log()
    .filter(entry => entry == "1:destroy")
    .length()
  assert_eq(destroy_count, 1)

  // Finishing the group must not tear down the failed window again.
  group.finish()
  assert_eq(closing_calls.val, 0)
  assert_eq(done_calls.val, 0)
  assert_eq(backend.log().filter(entry => entry == "1:destroy").length(), 1)
}

///|
test "MW-1: opening a host already driven by a live window raises DriverInUse without closing it" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let closes = Ref(0)
  let live_host = probe_host(closes~)
  let mut id1 = 0U
  group.turn(m => id1 = m.open(() => live_host))
  assert_eq(id1, 1U)

  let res = catch_err(() => group.turn(m => m.open(() => live_host) |> ignore))
  assert_true(res is Some(@signal_host.DriverInUse))
  assert_eq(closes.val, 0)
  assert_true(live_host.state() is Mounted)
  assert_eq(group.ids(), [1U])
  assert_false(backend.window(1U).unwrap().destroyed())
  // The host is refused before any native window is made for it.
  assert_true(backend.window(2U) is None)

  group.finish()
  assert_eq(closes.val, 1)
}

///|
test "MW-1: invalid window size fails before create and GroupStopped rejects open after quit" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let create_calls = Ref(0)
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      create_calls.val += 1
      backend.create(req)
    },
    cancel_quit=_ => (),
  )
  let bad_w = catch_err(() => {
    group.turn(m => m.open(one_text, width=0, height=200) |> ignore)
  })
  assert_true(bad_w is Some(@signal_host.InvalidWindowSize(0, 200)))
  let bad_h = catch_err(() => {
    group.turn(m => m.open(one_text, width=200, height=-5) |> ignore)
  })
  assert_true(bad_h is Some(@signal_host.InvalidWindowSize(200, -5)))
  assert_eq(create_calls.val, 0)

  let stopped_open = catch_err(() => {
    group.turn(m => {
      m.open(one_text) |> ignore
      assert_true(m.request_quit())
      m.open(one_text) |> ignore
    })
  })
  assert_true(stopped_open is Some(@signal_desktop.GroupStopped))
  group.finish()
}

///|
test "MW-1: Events, AxAction, ToolbarAction and FilesDropped route by wid and drop unknown or closed targets" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let toolbar_hits : Array[(UInt32, UInt32)] = []
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => {
      let base = backend.create(req)
      let wid = base.window_id
      { ..base, toolbar_action: Some(idx => toolbar_hits.push((wid, idx))), }
    },
    cancel_quit=_ => (),
  )
  let actions1 : Array[String] = []
  let actions2 : Array[String] = []
  let drops1 : Array[Array[String]] = []
  let drops2 : Array[Array[String]] = []
  let mut sig1 : @signal_host.SignalHost? = None
  let mut sig2 : @signal_host.SignalHost? = None
  group.turn(m => {
    let w1 = m.open(
      () => probe_host(actions=actions1),
      role=Peer,
      domain=Shared,
    )
    let w2 = m.open(
      () => probe_host(actions=actions2),
      role=AuxPanel(w1),
      domain=Isolated,
    )
    assert_eq(m.role(w1), Some(Peer))
    assert_eq(m.domain(w1), Some(Shared))
    assert_eq(m.role(w2), Some(AuxPanel(w1)))
    assert_eq(m.domain(w2), Some(Isolated))
    assert_true(m.host(99U) is None)
    assert_true(m.role(99U) is None)
    assert_true(m.domain(99U) is None)
    sig1 = m.host(w1)
    sig2 = m.host(w2)
  })
  let s1 = sig1.unwrap()
  let s2 = sig2.unwrap()
  let d1 = s1.host().driver()
  let d2 = s2.host().driver()
  assert_true(d1.on_files_dropped(d1.root_scope(), p => drops1.push(p)))
  assert_true(d2.on_files_dropped(d2.root_scope(), p => drops2.push(p)))
  let pk1 = publish_ax_and_pack(s1, 0x20UL)
  let pk2 = publish_ax_and_pack(s2, 0x20UL)

  // Route each kind to a specific live window, plus unknown wid 99.
  group.dispatch(
    batch([
      Events(1U, [Signal(1U, 0UL, AppearanceChanged(true))]),
      Events(99U, [Signal(99U, 0UL, AppearanceChanged(true))]),
      AxAction(2U, Press(pk2), rev=0U),
      AxAction(99U, Press(pk1), rev=0U),
      Command(ToolbarAction(1U, 3U)),
      Command(ToolbarAction(99U, 7U)),
      Command(FilesDropped(2U, 0.0, 0.0, ["two.txt"])),
      Command(FilesDropped(99U, 0.0, 0.0, ["ghost.txt"])),
    ]),
    _ => (),
  )
  group.step_all()
  assert_true(d1.dark_appearance())
  assert_false(d2.dark_appearance())
  assert_eq(actions1, [])
  assert_eq(actions2, ["press"])
  assert_eq(toolbar_hits, [(1U, 3U)])
  assert_eq(drops1, [])
  assert_eq(drops2, [["two.txt"]])

  // Close window 2: commands while closing (before flush) and after flush are dropped.
  group.turn(m => {
    assert_true(m.close(2U))
    assert_true(m.host(2U) is None)
    assert_true(m.role(2U) is None)
    assert_true(m.domain(2U) is None)
  })
  group.dispatch(
    batch([
      Events(2U, [Signal(2U, 0UL, AppearanceChanged(true))]),
      AxAction(2U, Press(pk2), rev=0U),
      Command(ToolbarAction(2U, 5U)),
      Command(FilesDropped(2U, 0.0, 0.0, ["closing.txt"])),
    ]),
    _ => (),
  )
  group.flush()
  group.dispatch(
    batch([
      Events(2U, [Signal(2U, 0UL, AppearanceChanged(true))]),
      AxAction(2U, Press(pk2), rev=0U),
      Command(ToolbarAction(2U, 6U)),
      Command(FilesDropped(2U, 0.0, 0.0, ["closed.txt"])),
    ]),
    _ => (),
  )
  group.step_all()
  assert_false(d2.dark_appearance())
  assert_eq(actions2, ["press"])
  assert_eq(toolbar_hits, [(1U, 3U)])
  assert_eq(drops2, [["two.txt"]])
  assert_eq(actions1, [])
  assert_eq(drops1, [])
  group.finish()
}

///|
test "MW-1: DialogCompleted routes by req_id across windows and cleans up on cancel and teardown" {
  let backend = @signal_desktop.HeadlessWindows::new()
  let group = @signal_desktop.SignalWindowGroup::new(
    create=req => backend.create(req),
    cancel_quit=_ => (),
  )
  let mut sig1 : @signal_host.SignalHost? = None
  let mut sig2 : @signal_host.SignalHost? = None
  group.turn(m => {
    let w1 = m.open(one_text)
    let w2 = m.open(one_text)
    sig1 = m.host(w1)
    sig2 = m.host(w2)
  })
  let d1 = sig1.unwrap().host().driver()
  let d2 = sig2.unwrap().host().driver()
  let res1 : Array[@host.DialogResult] = []
  let res2 : Array[@host.DialogResult] = []

  let req1 = d1
    .begin_file_dialog(
      d1.root_scope(),
      1U,
      OpenOne,
      @host.FileDialogSpec::new(),
      r => res1.push(r),
    )
    .unwrap()
  let req2 = d2
    .begin_file_dialog(d2.root_scope(), 2U, Save, @host.FileDialogSpec::new(), r => {
      res2.push(r)
    })
    .unwrap()
  assert_true(req1 != req2)
  assert_eq(group.open_dialogs(), 2)

  // Completing req2 reaches only window 2.
  assert_true(backend.dialogs().complete_selected(req2, ["b.md"]))
  let cmds2 = backend.dialogs().drain_commands().map(c => @host.Command(c))
  group.dispatch(batch(cmds2), _ => ())
  assert_eq(res1, [])
  assert_eq(res2, [Selected(["b.md"])])
  assert_eq(group.open_dialogs(), 1)

  // Completing req1 reaches only window 1.
  assert_true(backend.dialogs().complete_selected(req1, ["a.md"]))
  let cmds1 = backend.dialogs().drain_commands().map(c => @host.Command(c))
  group.dispatch(batch(cmds1), _ => ())
  assert_eq(res1, [Selected(["a.md"])])
  assert_eq(res2, [Selected(["b.md"])])
  assert_eq(group.open_dialogs(), 0)

  // Cancelling via scope disposal removes the mapping from the group.
  let temp_scope = d1.root_scope().child()
  let req_cancel = d1
    .begin_file_dialog(temp_scope, 1U, OpenOne, @host.FileDialogSpec::new(), r => {
      res1.push(r)
    })
    .unwrap()
  assert_eq(group.open_dialogs(), 1)
  assert_true(backend.dialogs().is_pending(req_cancel))
  temp_scope.dispose()
  assert_eq(group.open_dialogs(), 0)
  assert_false(backend.dialogs().is_pending(req_cancel))
  // Late completion for a cancelled request is dropped.
  group.dispatch(
    batch([Command(DialogCompleted(req_cancel, Selected(["cancelled-late"])))]),
    _ => (),
  )
  assert_eq(res1, [Selected(["a.md"])])

  // Closing window 2 removes its pending dialog mapping and drops late completions.
  let req_teardown = d2
    .begin_file_dialog(
      d2.root_scope(),
      2U,
      OpenMany,
      @host.FileDialogSpec::new(),
      r => res2.push(r),
    )
    .unwrap()
  assert_eq(group.open_dialogs(), 1)
  group.turn(m => assert_true(m.close(2U)))
  group.flush()
  assert_eq(group.open_dialogs(), 0)
  assert_false(backend.dialogs().is_pending(req_teardown))
  group.dispatch(
    batch([Command(DialogCompleted(req_teardown, Selected(["late"])))]),
    _ => (),
  )
  assert_eq(res2, [Selected(["b.md"])])
  assert_eq(res1, [Selected(["a.md"])])
  group.finish()
}
