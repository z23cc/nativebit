///|
priv struct ExtRecordingWindow {
  mut hover : ((Float, Float, String) -> Bool)?
  base : RecordingWindow
  can_ext : Bool
  gen : UInt32
  ext_submits : Array[(FixedArray[Byte], FixedArray[Byte], UInt32, UInt32)]
}

///|
fn ExtRecordingWindow::new(
  can_ext~ : Bool = true,
  gen~ : UInt32 = 5U,
) -> ExtRecordingWindow {
  {
    hover: None,
    base: {
      id: 1U,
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
    },
    can_ext,
    gen,
    ext_submits: [],
  }
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn set_file_hover(self, cb) {
  self.hover = cb
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn window_id(self) {
  self.base.id
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn set_file_drop(
  self,
  enabled,
) {
  self.base.drop_changes.push(enabled)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn submit(self, bytes) {
  SignalWindowPort::submit(self.base, bytes)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn sync_ime_model(
  self,
  active,
  session,
  text,
  s,
  e,
  ms,
  me,
  ml,
) {
  SignalWindowPort::sync_ime_model(
    self.base,
    active,
    session,
    text,
    s,
    e,
    ms,
    me,
    ml,
  )
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  SignalWindowPort::sync_ime_geometry(self.base, session, caret, rect)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn discard_ime(self, session) {
  SignalWindowPort::discard_ime(self.base, session)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn write_clipboard(self, text) {
  SignalWindowPort::write_clipboard(self.base, text)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn read_clipboard(self) {
  SignalWindowPort::read_clipboard(self.base)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn ax_active(self) {
  SignalWindowPort::ax_active(self.base)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn ax_expire(self, rev) {
  SignalWindowPort::ax_expire(self.base, rev)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn now_ns(self) {
  SignalWindowPort::now_ns(self.base)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn publish_ax(
  self,
  bytes,
  rev,
) {
  SignalWindowPort::publish_ax(self.base, bytes, rev)
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn supports_ext(self) {
  self.can_ext
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn submit_ext(
  self,
  base,
  sidecar,
  required_caps,
  metrics_gen,
) {
  self.ext_submits.push((base, sidecar, required_caps, metrics_gen))
  self.base.answer
}

///|
impl SignalWindowPort for ExtRecordingWindow with fn metrics_gen(self) {
  self.gen
}

///|
fn ext_list_host(
  can_ext~ : Bool = true,
) -> (SignalHost, ExtRecordingWindow, @runtime_abi.RuntimeHost) raise {
  let host = @runtime_abi.RuntimeHost::new(
    @signal.SceneDriver::new(@signal.Graph::new()),
    @runtime_abi.HostConfig::new(contract_version="c@1", platform="macos"),
  )
  let bundle : ListBundle = { host: Some(host), calls: 0, dispatched: [], }
  let tpl =
    #|{"version":1,"contract_version":"c@1","templates":[{"id":"row","row_height_pt":20,
    #| "slots":[{"slot_id":"t","kind":"text","field":"title"}]}]}
  assert_eq(host.load(bundle, tpl), 0)
  let win = ExtRecordingWindow::new(can_ext~)
  let desktop = SignalHost::new(host, win, width_pt=300.0, height_pt=500.0)
  (desktop, win, host)
}

///|
test "SignalWindowPort default ext methods report unsupported and enable_extended_packets refuses" {
  let (mac, win, _) = list_host()
  let port : &SignalWindowPort = win
  assert_false(port.supports_ext())
  assert_eq(port.metrics_gen(), 0U)
  assert_eq(
    port.submit_ext([b'B'], [b'S'], 1U, 1U),
    @engine.SubmitResult::UnsupportedFeature,
  )
  assert_false(mac.enable_extended_packets())
  assert_eq(mac.shutdown(), 0)
}

///|
test "SignalHost rebuilds sidecars after Retry and routes extended and plain submits" {
  let (mac, win, host) = ext_list_host(can_ext=true)
  assert_true(mac.enable_extended_packets())
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()

  let need = Ref(false)
  let with_sidecar = Ref(true)
  let live_gen = Ref(win.gen)
  let base_bytes : FixedArray[Byte] = [b'B', b'A', b'S', b'E']
  let sidecar_bytes : FixedArray[Byte] = [b'S', b'I', b'D', b'E']
  let results : Array[@engine.SubmitResult] = []
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(
          needs_frame=() => need.val,
          encode=(_, _, _, _) => {
            if with_sidecar.val {
              Some(
                @signal.StagedExtPacket::new(
                  base_bytes,
                  sidecar=sidecar_bytes,
                  required_caps=0xAU,
                  metrics_gen=live_gen.val,
                ),
              )
            } else {
              Some(@signal.StagedExtPacket::new(base_bytes))
            }
          },
          on_submit=res => results.push(res),
        ),
      ),
    ),
  )

  // First step with sidecar answered Retry routes to submit_ext, never submit.
  win.base.answer = Retry
  let r1 = mac.step_report(shaper)
  assert_eq(r1.code, 1)
  assert_eq(r1.submitted, Some(Retry))
  assert_eq(win.base.submits, 0)
  assert_eq(win.ext_submits, [(base_bytes, sidecar_bytes, 0xAU, 5U)])

  live_gen.val = 88U
  win.base.answer = Accepted
  let r2 = mac.step_report(shaper)
  assert_eq(r2.code, 0)
  assert_eq(r2.submitted, Some(Accepted))
  assert_eq(win.base.submits, 0)
  assert_eq(win.ext_submits.length(), 2)
  assert_eq(win.ext_submits[1], (base_bytes, sidecar_bytes, 0xAU, 88U))
  assert_eq(results, [Retry, Accepted])

  // SignalHost::needs_frame includes ext_needs_frame, except while occluded.
  assert_false(mac.needs_frame())
  need.val = true
  assert_true(mac.needs_frame())
  mac.handle_events([Signal(1U, 0UL, WindowOccluded)])
  assert_false(mac.needs_frame())
  mac.handle_events([Signal(1U, 0UL, WindowExposed)])
  assert_true(mac.needs_frame())

  // A staged packet without a sidecar routes to window.submit, not submit_ext.
  with_sidecar.val = false
  let r3 = mac.step_report(shaper)
  assert_eq(r3.code, 0)
  assert_eq(r3.submitted, Some(Accepted))
  assert_eq(win.base.submits, 1)
  assert_eq(win.ext_submits.length(), 2)
  assert_eq(mac.shutdown(), 0)
}

///|
test "SignalHost refuses sidecar with UnsupportedFeature without falling back to submit(base)" {
  for can_ext in [false, true] {
    let (mac, win, host) = ext_list_host(can_ext~)
    if !can_ext {
      assert_false(mac.enable_extended_packets())
    }
    let driver = host.driver()
    let shaper = @engine.DeterministicMetricsShaper::new()
    let seen_results : Array[@engine.SubmitResult] = []
    assert_true(
      driver.set_frame_ext(
        Some(
          @signal.FrameExtHook::new(
            encode=(_, _, _, _) => {
              Some(
                @signal.StagedExtPacket::new(
                  [b'B', b'A', b'S', b'E'],
                  sidecar=[b'S', b'I', b'D', b'E'],
                  required_caps=1U,
                  metrics_gen=1U,
                ),
              )
            },
            on_submit=res => seen_results.push(res),
          ),
        ),
      ),
    )

    let report = mac.step_report(shaper)
    assert_eq(report.code, 2)
    assert_eq(report.submitted, Some(UnsupportedFeature))
    // Neither submit(base) nor submit_ext was ever called.
    assert_eq(win.base.submits, 0)
    assert_eq(win.ext_submits.length(), 0)
    assert_eq(seen_results, [UnsupportedFeature])
    assert_eq(mac.unaccepted_submits(), 1)
    assert_eq(mac.last_unaccepted(), Some(UnsupportedFeature))
    // Driver halted: a clean follow-up step submits nothing.
    assert_false(mac.needs_frame())
    let next = mac.step_report(shaper)
    assert_eq(next.submitted, None)
    assert_eq(win.base.submits, 0)
    assert_eq(win.ext_submits.length(), 0)
    assert_eq(mac.shutdown(), 0)
  }
}

///|
test "Retry -> input 'a' -> WindowOccluded -> CloseRequested lands 'a' before on_close and prepare_decision" {
  // Path A: single-window CloseRequested in SignalHost::handle_events.
  let seen_close = []
  let (desktop, win, field, first, _) = mac_two_fields(on_close=buf => {
    seen_close.push(buf.text())
    true
  })
  let session = focus_first(desktop, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = desktop.host.driver()
  win.answer = Retry
  desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  retry_with_input(desktop, win.during, shaper, () => {
    assert_true(driver.is_in_frame())
    desktop.handle_events([typed(session, 1UL, "a")])
    assert_eq(driver.pending_input(), 1)
    assert_eq(field.text(), "")
    assert_false(desktop.quit_ready())

    desktop.handle_events([
      Signal(1U, 0UL, WindowOccluded),
      Signal(1U, 0UL, CloseRequested),
    ])
    assert_true(seen_close.is_empty())
  })
  assert_eq(driver.pending_input(), 0)
  assert_eq(field.text(), "a")
  assert_eq(seen_close, ["a"])
  assert_true(desktop.exit_requested())
  assert_eq(desktop.shutdown(), 0)

  // Path B: window-group narrow API (WindowOccluded -> prepare_decision -> ask_close).
  let seen_group = []
  let (desktop2, win2, field2, first2, _) = mac_two_fields(on_close=buf => {
    seen_group.push(buf.text())
    true
  })
  let session2 = focus_first(desktop2, win2, first2)
  let driver2 = desktop2.host.driver()
  win2.answer = Retry
  desktop2.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  retry_with_input(desktop2, win2.during, shaper, () => {
    desktop2.handle_events([typed(session2, 1UL, "a")])
    assert_eq(driver2.pending_input(), 1)
    assert_false(desktop2.quit_ready())
    assert_eq(desktop2.prepare_decision(), @runtime_abi.ERR_REENTRANCY)

    desktop2.handle_events([Signal(1U, 0UL, WindowOccluded)])
  })
  assert_true(desktop2.quit_ready())
  assert_eq(driver2.pending_input(), 0)
  assert_eq(desktop2.prepare_decision(), 0)
  assert_eq(field2.text(), "a")
  assert_true(desktop2.ask_close())
  assert_eq(seen_group, ["a"])
  assert_false(desktop2.exit_requested())
  assert_eq(desktop2.shutdown(), 0)
}

///|
test "shutdown after Retry drops pending input and runs cleanup and teardown once in order" {
  let (desktop, win, field, first, _) = mac_two_fields()
  let session = focus_first(desktop, win, first)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let driver = desktop.host.driver()

  let log : Array[String] = []
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(
          on_submit=res => {
            let tag = match res {
              Accepted => "Accepted"
              Retry => "Retry"
              NeedFull => "NeedFull"
              _ => "Other"
            }
            log.push("on_submit:" + tag)
          },
          teardown=() => log.push("teardown"),
        ),
      ),
    ),
  )
  let mounted_scope = driver.root().unwrap().scope()
  mounted_scope.on_cleanup(() => log.push("root_cleanup"))
  let child = mounted_scope.child()
  let doomed = @signal.NodeHandle::text(child, driver.scene(), 91UL, "doomed")
  ignore(driver.root().unwrap().append(doomed))
  child.on_cleanup(() => log.push("child_cleanup"))

  let mut closed = None
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    driver.frame_ext(shaper, submit=_ => {
      driver.push_app_input(driver.root_scope(), () => {
        child.dispose()
        closed = Some(desktop.shutdown())
      })
      |> ignore
      desktop.handle_events([typed(session, 1UL, "a")])
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(closed, Some(0))
  assert_eq(field.text(), "")
  assert_eq(driver.pending_input(), 0)
  assert_false(driver.scene().is_valid(doomed.id()))
  assert_true(driver.frame_ext_hook() is None)
  assert_false(driver.is_in_frame())
  assert_eq(log, [
    "on_submit:Retry", "child_cleanup", "teardown", "root_cleanup",
  ])

  // Second shutdown is a no-op with zero side effects.
  assert_eq(desktop.shutdown(), 0)
  assert_eq(log, [
    "on_submit:Retry", "child_cleanup", "teardown", "root_cleanup",
  ])
}

///|
test "shutdown drops what still waits, for this window and the next" {
  let sh = @engine.DeterministicMetricsShaper::new()
  // Behind the shutdown in one queue.
  let (mac, _, host) = list_host()
  let d = host.driver()
  assert_eq(mac.step(sh), 0)
  let mut closed = None
  let mut late = 0
  d.scene().mark_dirty(@engine.dirty_paint)
  let result = d.frame_ext(sh, submit=_ => {
    d.push_app_input(d.root_scope(), () => closed = Some(mac.shutdown()))
    |> ignore
    d.push_app_input(d.root_scope(), () => late += 1) |> ignore
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(closed, Some(0))
  assert_eq(late, 0)
  // Left over by a turn that reached its limit.
  let (mac, _, host) = list_host()
  let d = host.driver()
  assert_eq(mac.step(sh), 0)
  let mut runs = 0
  letrec again = () => {
    runs += 1
    if runs < 5000 {
      d.push_app_input(d.root_scope(), again) |> ignore
    }
  }
  again()
  let before = runs
  assert_true(d.pending_input() > 0)
  assert_eq(mac.shutdown(), 0)
  assert_eq(d.pending_input(), 0)
  let (next, _, _) = reuse_driver_host(d, id=7U)
  next.step(sh) |> ignore
  assert_eq(runs, before)
}

///|
test "SignalHost narrow API: has_close_guard, quit_ready, prepare_decision, ask_close, unaccepted_submits, last_unaccepted" {
  let shaper = @engine.DeterministicMetricsShaper::new()

  // 1. Without on_close: has_close_guard is false; ask_close returns true without setting exit_requested.
  let (plain, plain_win, plain_host) = list_host()
  assert_false(plain.has_close_guard())
  assert_true(plain.quit_ready())
  assert_true(plain.ask_close())
  assert_false(plain.exit_requested())
  assert_eq(plain.unaccepted_submits(), 0)
  assert_eq(plain.last_unaccepted(), None)

  // Check unaccepted_submits and last_unaccepted across refusal results and reset on Accepted.
  assert_eq(plain.step_report(shaper).submitted, Some(Accepted))
  assert_eq(plain.unaccepted_submits(), 0)
  assert_eq(plain.last_unaccepted(), None)

  plain_host.driver().scene().mark_dirty(@engine.dirty_paint)
  plain_win.answer = Retry
  retry_with_input(plain, plain_win.during, shaper, () => {
    assert_false(plain.quit_ready())
    assert_eq(plain.prepare_decision(), @runtime_abi.ERR_REENTRANCY)
  })
  assert_eq(plain.unaccepted_submits(), 1)
  assert_eq(plain.last_unaccepted(), Some(Retry))
  assert_true(plain.quit_ready())
  assert_eq(plain.prepare_decision(), 0)

  plain_win.answer = NeedReshape
  assert_eq(plain.step_report(shaper).submitted, Some(NeedReshape))
  assert_eq(plain.unaccepted_submits(), 2)
  assert_eq(plain.last_unaccepted(), Some(NeedReshape))
  assert_true(plain.quit_ready())

  plain_host.driver().scene().mark_dirty(@engine.dirty_paint)
  plain_win.answer = Accepted
  assert_eq(plain.step_report(shaper).submitted, Some(Accepted))
  assert_eq(plain.unaccepted_submits(), 0)
  assert_eq(plain.last_unaccepted(), None)
  assert_eq(plain.shutdown(), 0)

  // 2. With on_close and FormPort: verify quit_ready purity, prepare_decision updates forms &
  //    platform actions, and ask_close never mutates exit_requested.
  let allow = Ref(false)
  let asks : Array[String] = []
  let (guarded, win, _, forms, _) = ax_form_host(on_close=form => {
    asks.push(form.title)
    allow.val
  })
  assert_true(guarded.has_close_guard())
  assert_eq(guarded.step(shaper), 0)

  // Focus the title form field and select-all so typing replaces it.
  let packet = last_ax(win)
  let title = packet.nodes[ax_node_by(packet, n => n.inline_value == "Fix login")]
  guarded.process(
    ax_batch([AxAction(1U, Focus(title.packed_id), rev=packet.rev)]),
  )
  |> ignore
  assert_eq(guarded.step(shaper), 0)
  guarded.handle_events([mac_key(win.session, "a", mods=@engine.mod_meta)])

  // Type "Updated" into the focused form field: form edit awaits prepare_decision/dispatch.
  guarded.handle_events([typed(win.session, 1UL, "Updated")])
  assert_true(guarded.quit_ready())
  // quit_ready is a pure query: it did not dispatch the pending form edit.
  assert_eq(forms.title, "Fix login")

  // Start a composition and blur the window so a DiscardIme platform action is queued,
  // verifying prepare_decision dispatches pending edits AND applies platform actions.
  let discards_before = win.discards
  guarded.handle_events([
    Key(1U, 0UL, 0U, 0U, Down, true, false, win.session, 2UL, "あ", [
      SetMarkedText(-1, 0, 1, 0, "あ", []),
    ]),
    Signal(1U, 0UL, WindowFocusChanged(false)),
  ])
  assert_eq(win.discards, discards_before)
  assert_eq(guarded.prepare_decision(), 0)
  assert_eq(forms.title, "Updatedあ")
  assert_eq(win.discards, discards_before + 1)

  // ask_close returns false when refused, and returns true when allowed — never touching exit_requested.
  assert_false(guarded.ask_close())
  assert_eq(asks, ["Updatedあ"])
  assert_false(guarded.exit_requested())

  allow.val = true
  assert_true(guarded.ask_close())
  assert_eq(asks, ["Updatedあ", "Updatedあ"])
  assert_false(guarded.exit_requested())

  win.answer = Retry
  guarded.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  retry_with_input(guarded, win.during, shaper, () => {
    guarded.process(ax_batch([Command(AppQuitRequested(99UL))])) |> ignore
    assert_false(guarded.quit_ready())
    assert_eq(guarded.prepare_decision(), @runtime_abi.ERR_REENTRANCY)
  })
  assert_eq(guarded.quit_token(), 99UL)

  // Group ends the run explicitly via request_exit().
  guarded.request_exit()
  assert_true(guarded.exit_requested())
  assert_eq(guarded.shutdown(), 0)
}

///|
test "halted SignalHost with active FrameExtHook.needs_frame does not stall and recovers on wake" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  // Case A: unsupported port refuses sidecar -> halts; active hook does not spin to SubmitStalled.
  {
    let (mac, win, host) = ext_list_host(can_ext=false)
    let driver = host.driver()
    assert_true(
      driver.set_frame_ext(
        Some(
          @signal.FrameExtHook::new(needs_frame=() => true, encode=(_, _, _, _) => {
            Some(
              @signal.StagedExtPacket::new(
                [b'B', b'A', b'S', b'E'],
                sidecar=[b'S', b'I', b'D', b'E'],
                required_caps=1U,
                metrics_gen=1U,
              ),
            )
          }),
        ),
      ),
    )
    let r1 = mac.step_report(shaper)
    assert_eq(r1.submitted, Some(UnsupportedFeature))
    assert_false(driver.ext_needs_frame())
    assert_false(mac.needs_frame())
    for _ in 0..<125 {
      let r = mac.step_report(shaper)
      assert_eq(r.submitted, None)
      mac.check_stall()
    }
    assert_eq(mac.unaccepted_submits(), 1)
    assert_eq(win.base.submits, 0)
    assert_eq(win.ext_submits.length(), 0)
    assert_eq(mac.shutdown(), 0)
  }
  // Case B: supported port answers UnsupportedFeature -> halts, then input wakes and recovers.
  let (mac, win, host) = ext_list_host(can_ext=true)
  assert_true(mac.enable_extended_packets())
  let driver = host.driver()
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(needs_frame=() => true, encode=(_, _, _, _) => {
          Some(
            @signal.StagedExtPacket::new(
              [b'B', b'A', b'S', b'E'],
              sidecar=[b'S', b'I', b'D', b'E'],
              required_caps=1U,
              metrics_gen=5U,
            ),
          )
        }),
      ),
    ),
  )
  win.base.answer = UnsupportedFeature
  let r1 = mac.step_report(shaper)
  assert_eq(r1.submitted, Some(UnsupportedFeature))
  assert_false(driver.ext_needs_frame())
  assert_false(mac.needs_frame())
  for _ in 0..<125 {
    let r = mac.step_report(shaper)
    assert_eq(r.submitted, None)
    mac.check_stall()
  }
  assert_eq(win.ext_submits.length(), 1)

  // Input wakes the driver and restores frame demand from the extension hook.
  win.base.answer = Accepted
  mac.handle_events([Pointer(1U, 10UL, 1U, Move, Primary, 0U, 10.0, 10.0)])
  assert_true(driver.ext_needs_frame())
  assert_true(mac.needs_frame())
  let r2 = mac.step_report(shaper)
  assert_eq(r2.code, 0)
  assert_eq(r2.submitted, Some(Accepted))
  assert_eq(mac.unaccepted_submits(), 0)
  assert_eq(win.ext_submits.length(), 2)
  assert_eq(mac.shutdown(), 0)
}

///|
test "SignalHost does not submit when FrameExtHook.encode raises PacketError and recovers next frame" {
  let (mac, win, host) = ext_list_host(can_ext=true)
  assert_true(mac.enable_extended_packets())
  let driver = host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let fail_encode = Ref(true)
  let hook_submits : Array[@engine.SubmitResult] = []
  let base_bytes : FixedArray[Byte] = [b'B', b'A', b'S', b'E']
  let sidecar_bytes : FixedArray[Byte] = [b'S', b'I', b'D', b'E']
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(
          encode=(_, _, _, c) => {
            if fail_encode.val {
              @engine.PacketEncoder::new(1U, 300, 500, 1.0, c).pop_clip()
              None
            } else {
              Some(
                @signal.StagedExtPacket::new(
                  base_bytes,
                  sidecar=sidecar_bytes,
                  required_caps=0x2U,
                  metrics_gen=5U,
                ),
              )
            }
          },
          on_submit=r => hook_submits.push(r),
        ),
      ),
    ),
  )

  let r1 = mac.step_report(shaper)
  assert_eq(r1.code, -2)
  assert_eq(r1.error, -2)
  assert_eq(r1.submitted, None)
  assert_eq(win.base.submits, 0)
  assert_eq(win.ext_submits.length(), 0)
  assert_true(driver.staged_packet() is None)
  assert_true(driver.staged_ext_packet() is None)
  assert_eq(hook_submits, [])

  // Next frame stages and submits normally once encode succeeds.
  fail_encode.val = false
  driver.scene().mark_dirty(@engine.dirty_paint)
  let r2 = mac.step_report(shaper)
  assert_eq(r2.code, 0)
  assert_eq(r2.error, 0)
  assert_eq(r2.submitted, Some(Accepted))
  assert_eq(win.base.submits, 0)
  assert_eq(win.ext_submits, [(base_bytes, sidecar_bytes, 0x2U, 5U)])
  assert_eq(hook_submits, [Accepted])
  assert_eq(mac.shutdown(), 0)
}

///|
test "shutdown after Retry removes disposed nodes and skips pending effects before close" {
  let (desktop, win, field, first, _) = mac_two_fields()
  let driver = desktop.host.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let root = driver.root().unwrap()
  // Attach a context-menu handler so the layered/context path is active.
  assert_true(driver.on_context_menu(root, (_, _) => ()))

  let sig = root.scope().signal(0)
  let effect_runs : Array[Int32] = []
  root.scope().effect(() => effect_runs.push(sig.get()))

  let child = root.scope().child()
  let doomed = @signal.NodeHandle::text(child, driver.scene(), 92UL, "doomed")
  ignore(root.append(doomed))

  let events : Array[String] = []
  assert_true(
    driver.set_frame_ext(
      Some(
        @signal.FrameExtHook::new(
          on_submit=res => {
            if res is Retry {
              let valid = driver.scene().is_valid(doomed.id())
              events.push(
                "on_submit:Retry:doomed=\{valid}:effects=\{effect_runs.length()}",
              )
            }
          },
          teardown=() => {
            let valid = driver.scene().is_valid(doomed.id())
            events.push(
              "teardown:doomed=\{valid}:effects=\{effect_runs.length()}",
            )
          },
        ),
      ),
    ),
  )
  root
  .scope()
  .on_cleanup(() => events.push("root_cleanup:effects=\{effect_runs.length()}"))

  focus_first(desktop, win, first) |> ignore
  desktop.step(shaper) |> ignore
  effect_runs.clear()
  events.clear()

  win.answer = Retry
  desktop.handle_events([Signal(1U, 0UL, ViewportChanged(320, 500, 1.0))])
  assert_eq(desktop.step(shaper), 1)
  assert_false(driver.is_in_frame())
  child.dispose()
  sig.set(42)
  assert_false(driver.scene().is_valid(doomed.id()))
  assert_eq(effect_runs, [])
  assert_eq(field.text(), "")

  assert_eq(desktop.shutdown(), 0)
  assert_eq(effect_runs, [])
  assert_eq(field.text(), "")
  assert_false(driver.scene().is_valid(doomed.id()))
  assert_eq(events, [
    "on_submit:Retry:doomed=true:effects=0", "teardown:doomed=false:effects=0", "root_cleanup:effects=0",
  ])
}
