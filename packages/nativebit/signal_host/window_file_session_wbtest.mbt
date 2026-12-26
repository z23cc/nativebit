///|
/// Rebinds the same `SceneDriver` to a fresh window and host, the way a
/// second `RuntimeHost` reusing the driver after the first window closed
/// does. The first window is shut down by the caller before this runs.
fn reuse_driver_host(
  d : @signal.SceneDriver,
  id~ : UInt32,
) -> (SignalHost, RecordingWindow, @runtime_abi.RuntimeHost) raise {
  let host = @runtime_abi.RuntimeHost::new(
    d,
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
  (SignalHost::new(host, win, width_pt=300.0, height_pt=500.0), win, host)
}

///|
test "reused driver: the closed window's root drop registration does not leak (ids 7->8 and 7->7)" {
  for (first_id, second_id) in [(7U, 8U), (7U, 7U)] {
    let (a, win, h1) = list_host(id=first_id)
    let d = h1.driver()
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_eq(a.step(shaper), 0)
    // Registered on the driver root scope, which outlives the first window.
    let old_got : Array[Array[String]] = []
    assert_true(
      d.on_files_dropped(d.root_scope(), paths => old_got.push(paths)),
    )
    a.process(ax_batch([])) |> ignore
    assert_eq(win.drop_changes, [true])
    assert_eq(a.shutdown(), 0)
    assert_false(d.accepts_file_drops())

    let (b, win2, h2) = reuse_driver_host(d, id=second_id)
    assert_eq(b.step(shaper), 0)
    assert_true(h2.state() is Mounted)
    assert_eq(d.window_id(), second_id)
    // No registration belongs to the new window yet.
    assert_false(d.accepts_file_drops())
    b.process(
      ax_batch([Command(FilesDropped(second_id, 0.0, 0.0, ["new-window"]))]),
    )
    |> ignore
    assert_eq(old_got, [])
    assert_eq(win2.drop_changes, [])

    // A fresh registration in the new session receives drops alone.
    let new_got : Array[Array[String]] = []
    let owner = d.root().unwrap().scope()
    assert_true(d.on_files_dropped(owner, paths => new_got.push(paths)))
    b.process(ax_batch([])) |> ignore
    assert_eq(win2.drop_changes, [true])
    b.process(ax_batch([Command(FilesDropped(second_id, 0.0, 0.0, ["fresh"]))]))
    |> ignore
    assert_eq(new_got, [["fresh"]])
    assert_eq(old_got, [])
    assert_eq(b.shutdown(), 0)
  }
}

///|
test "reused driver: the closed window's dialog port is released and its late completion is dropped (7->8)" {
  let (a, _, h1) = list_host(id=7U)
  let d = h1.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(a.step(shaper), 0)
  let port1 = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port1))
  let old_results : Array[@host.DialogResult] = []
  let old_id = d
    .begin_file_dialog(
      d.root_scope(),
      7U,
      OpenOne,
      @host.FileDialogSpec::new(),
      r => old_results.push(r),
    )
    .unwrap()
  assert_true(port1.is_pending(old_id))
  assert_eq(a.shutdown(), 0)
  assert_false(port1.is_pending(old_id))

  let (b, _, h2) = reuse_driver_host(d, id=8U)
  assert_eq(b.step(shaper), 0)
  assert_true(h2.state() is Mounted)
  // The old port's cancelled completion arrives late on the new window.
  b.process(ax_batch(port1.drain_commands().map(c => Command(c)))) |> ignore
  b.process(ax_batch([Command(DialogCompleted(old_id, Selected(["late"])))]))
  |> ignore
  assert_eq(old_results, [])

  // The new window binds its own port and can open the picker again; the
  // lock still holds for the rest of this session.
  let port2 = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port2))
  let new_results : Array[@host.DialogResult] = []
  let owner = d.root().unwrap().scope()
  let new_id = d
    .begin_file_dialog(owner, 8U, OpenOne, @host.FileDialogSpec::new(), r => {
      new_results.push(r)
    })
    .unwrap()
  assert_true(port2.is_pending(new_id))
  assert_false(d.set_dialog_port(@host.DeterministicDialogPort::new()))
  assert_true(port2.complete_selected(new_id, ["new"]))
  b.process(ax_batch(port2.drain_commands().map(c => Command(c)))) |> ignore
  assert_eq(new_results, [Selected(["new"])])
  assert_eq(old_results, [])
  assert_eq(b.shutdown(), 0)
}

///|
test "reused driver, same id: a dialog completion queued by the closed window does not complete the new request (7->7)" {
  let (a, _, h1) = list_host(id=7U)
  let d = h1.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(a.step(shaper), 0)
  let port1 = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port1))
  let old_results : Array[@host.DialogResult] = []
  let old_id = d
    .begin_file_dialog(
      d.root_scope(),
      7U,
      OpenOne,
      @host.FileDialogSpec::new(),
      r => old_results.push(r),
    )
    .unwrap()
  assert_true(port1.complete_selected(old_id, ["late"]))
  let mut closed = None
  let mut queued = 0
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    d.frame_ext(shaper, submit=_ => {
      d.push_app_input(d.root_scope(), () => closed = Some(a.shutdown()))
      |> ignore
      a.process(ax_batch(port1.drain_commands().map(c => Command(c)))) |> ignore
      queued = d.pending_input()
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(queued, 2)
  assert_eq(closed, Some(0))
  assert_eq(old_results, [])

  // Same window id again. The new port issues its request ids from 1, so
  // the new request carries the old request's numeric id; the queued late
  // completion from the closed window must still not complete it.
  let (b, _, _) = reuse_driver_host(d, id=7U)
  b.step(shaper) |> ignore
  let port2 = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port2))
  let new_results : Array[@host.DialogResult] = []
  let new_id = d
    .begin_file_dialog(
      d.root_scope().child(),
      7U,
      OpenOne,
      @host.FileDialogSpec::new(),
      r => new_results.push(r),
    )
    .unwrap()
  assert_true(port2.is_pending(new_id))
  // Stepping and processing the new window are where queued input from
  // the old session would replay; the new request must survive them all.
  b.step(shaper) |> ignore
  b.process(ax_batch([])) |> ignore
  b.step(shaper) |> ignore
  assert_eq(old_results, [])
  assert_eq(new_results, [])
  assert_true(port2.is_pending(new_id))
  assert_eq(b.shutdown(), 0)
}

///|
test "reused driver, same id: a drop queued by the closed window is not replayed into the new window (7->7)" {
  let (a, win, h1) = list_host(id=7U)
  let d = h1.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(a.step(shaper), 0)
  let old_got : Array[Array[String]] = []
  assert_true(d.on_files_dropped(d.root_scope(), paths => old_got.push(paths)))
  a.process(ax_batch([])) |> ignore
  assert_eq(win.drop_changes, [true])
  let mut closed = None
  let mut queued = 0
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    d.frame_ext(shaper, submit=_ => {
      d.push_app_input(d.root_scope(), () => closed = Some(a.shutdown()))
      |> ignore
      a.process(ax_batch([Command(FilesDropped(7U, 0.0, 0.0, ["queued-old"]))]))
      |> ignore
      queued = d.pending_input()
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(queued, 2)
  assert_eq(closed, Some(0))
  assert_eq(old_got, [])

  let (b, win2, _) = reuse_driver_host(d, id=7U)
  b.step(shaper) |> ignore
  b.process(ax_batch([])) |> ignore
  b.step(shaper) |> ignore
  assert_eq(old_got, [])
  assert_false(d.accepts_file_drops())
  assert_eq(win2.drop_changes, [])
  b.process(ax_batch([Command(FilesDropped(7U, 0.0, 0.0, ["stray"]))]))
  |> ignore
  assert_eq(old_got, [])
  assert_eq(b.shutdown(), 0)
}

///|
test "only the mounted window snapshots pending input and only up to close" {
  let (host, _, runtime) = list_host(id=7U)
  let d = runtime.driver()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(host.step(shaper), 0)
  let old = d.root_scope().child()
  let calls = []
  assert_true(d.on_window_closing(old, () => calls.push("old")))
  assert_true(d.on_files_dropped(d.root_scope(), _ => calls.push("drop")))
  assert_true(
    d.on_window_closing(d.root_scope(), () => {
      calls.push(if d.accepts_file_drops() { "live" } else { "close" })
    }),
  )
  old.dispose()
  let mut closed = None
  let mut queued = 0
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(
    d.frame_ext(shaper, submit=_ => {
      d.push_app_input(d.root_scope(), () => closed = Some(host.shutdown()))
      |> ignore
      host.process(
        ax_batch([
          Command(FilesDropped(7U, 0.0, 0.0, ["old"])),
          Events(7U, [
            Signal(7U, 0UL, CloseRequested),
            Signal(7U, 1UL, AppearanceChanged(true)),
          ]),
          Command(AppQuitRequested(8UL)),
          Command(FilesDropped(7U, 0.0, 0.0, ["late"])),
        ]),
      )
      |> ignore
      queued = d.pending_input()
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(host.quit_token(), 8UL)
  assert_eq(queued, 2)
  assert_eq(closed, Some(0))
  assert_eq(d.pending_input(), 0)
  assert_eq(calls, ["close"])
  let (next, _, _) = reuse_driver_host(d, id=7U)
  let owner = d.root_scope().child()
  assert_true(d.on_window_closing(owner, () => calls.push("disposed")))
  owner.dispose()
  assert_eq(next.shutdown(), 0)
  assert_eq(calls, ["close"])
}
