///|
test "text visits survive retry and never appear as paths" {
  let (host, win, runtime) = ext_list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(host.step(shaper), 0)
  let d = runtime.driver()
  let log = []
  let paths = []
  assert_true(d.on_files_dropped(d.root_scope(), p => paths.push(p)))
  assert_false(d.can_drop_files(10, 10, "text/plain"))
  assert_true(d.on_text_drag(d.root().unwrap(), e => log.push(e)))
  host.process(ax_batch([])) |> ignore
  let hover = win.hover.unwrap()
  win.base.answer = Retry
  d.scene().mark_dirty(@engine.dirty_paint)
  retry_with_input(host, win.base.during, shaper, () => {
    assert_true(hover(10, 10, "text/plain"))
    assert_false(hover(0, 0, ""))
    assert_true(hover(10, 10, "text/plain"))
    host.process(
      ax_batch([
        Command(TextDropped(2U, 10, 10, "other")),
        Command(TextDropped(1U, 10, 10, "你好")),
      ]),
    )
    |> ignore
    assert_true(log.is_empty())
  })
  assert_eq(log.length(), 6)
  win.base.answer = Accepted
  assert_eq(host.step(shaper), 0)
  assert_true(
    log
    is [Enter, Over(10, 10), Leave, Enter, Over(10, 10), Drop(10, 10, "你好")],
  )
  assert_true(paths.is_empty())
  assert_eq(host.shutdown(), 0)
}

///|
test "host decides the cursor during submit and preserves MIME for the queued drop" {
  let (host, win, runtime) = ext_list_host()
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_eq(host.step(shaper), 0)
  let d = runtime.driver()
  let log = []
  assert_true(
    d.on_file_drag(d.root().unwrap(), accept=["text/plain"], e => log.push(e)),
  )
  host.process(ax_batch([])) |> ignore
  let hover = win.hover.unwrap()
  win.base.answer = Retry
  d.scene().mark_dirty(@engine.dirty_paint)
  retry_with_input(host, win.base.during, shaper, () => {
    assert_false(hover(10, 10, "p.png\u{0}image/png"))
    assert_true(hover(10, 10, "a.txt\u{0}text/plain"))
    assert_true(log.is_empty())
    host.process(ax_batch([Command(FilesDropped(1U, 10, 10, ["/a.txt"]))]))
    |> ignore
    assert_true(log.is_empty())
  })
  assert_eq(log, [Enter, Over(10, 10), Drop(10, 10, ["/a.txt"])])
  win.base.answer = Accepted
  assert_eq(host.step(shaper), 0)
  assert_eq(log, [Enter, Over(10, 10), Drop(10, 10, ["/a.txt"])])
  assert_eq(host.shutdown(), 0)
  assert_true(win.hover is None)
}

///|
test "only drops stamped with this window's nonzero id reach the app" {
  for id in [7U, 0U] {
    let (desktop, win, host) = list_host(id~)
    let d = host.driver()
    assert_eq(d.window_id(), id)
    let got = []
    let owner = d.root_scope().child()
    assert_true(d.on_files_dropped(owner, paths => got.push(paths)))
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_eq(desktop.step(shaper), 0)
    assert_eq(win.drop_changes, [true])
    desktop.process(
      ax_batch([
        Command(FilesDropped(8U, 0.0, 0.0, ["other"])),
        Command(FilesDropped(0U, 0.0, 0.0, ["zero"])),
        Command(FilesDropped(7U, 0.0, 0.0, ["one", "two"])),
      ]),
    )
    |> ignore
    assert_eq(got, if id == 7U { [["one", "two"]] } else { [] })
    desktop.step(shaper) |> ignore
    assert_eq(win.drop_changes, [true])
    owner.dispose()
    desktop.step(shaper) |> ignore
    desktop.process(ax_batch([])) |> ignore
    assert_eq(win.drop_changes, [true, false])
    assert_eq(desktop.shutdown(), 0)
  }
}

///|
test "callbacks update the window drop target after dispatch or Retry replay" {
  for retry in [false, true] {
    let (desktop, win, host) = list_host()
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_eq(desktop.step(shaper), 0)
    let d = host.driver()
    let owner = d.root_scope().child()
    let port = @host.DeterministicDialogPort::new()
    assert_true(d.set_dialog_port(port))
    let id = d
      .begin_file_dialog(
        owner,
        d.window_id(),
        OpenOne,
        @host.FileDialogSpec::new(),
        _ => d.on_files_dropped(owner, _ => owner.dispose()) |> ignore,
      )
      .unwrap()
    assert_eq(win.drop_changes, [])
    let complete = fn() raise {
      assert_true(port.complete_cancelled(id))
      desktop.process(ax_batch(port.drain_commands().map(c => Command(c))))
      |> ignore
    }
    if retry {
      win.answer = Retry
      d.scene().mark_dirty(@engine.dirty_paint)
      retry_with_input(desktop, win.during, shaper, () => {
        complete()
        assert_eq(win.drop_changes, [])
      })
      assert_eq(win.drop_changes, [true])
      win.answer = Accepted
      assert_eq(desktop.step(shaper), 0)
    } else {
      complete()
    }
    assert_eq(win.drop_changes, [true])
    desktop.process(ax_batch([Command(FilesDropped(win.id, 0.0, 0.0, ["a"]))]))
    |> ignore
    assert_eq(win.drop_changes, [true, false])
    assert_eq(desktop.shutdown(), 0)
    assert_eq(win.drop_changes, [true, false])
  }
}

///|
test "a file callback that changes the view wakes a host after a refused flush" {
  for dialog in [true, false] {
    let (desktop, win, bundle, _, host) = ax_form_host()
    win.ax_on = false
    let shaper = @engine.DeterministicMetricsShaper::new()
    assert_eq(desktop.step(shaper), 0)
    let d = host.driver()
    let owner = d.root_scope()
    let mut updated = false
    let update = fn() {
      updated = host.nb_rt_set_text(bundle.save, "Picked") == 0
    }
    let items : Array[@host.DispatchItem] = if dialog {
      let port = @host.DeterministicDialogPort::new()
      assert_true(d.set_dialog_port(port))
      let id = d
        .begin_file_dialog(
          owner,
          win.id,
          OpenOne,
          @host.FileDialogSpec::new(),
          _ => update(),
        )
        .unwrap()
      assert_true(port.complete_selected(id, ["picked"]))
      port.drain_commands().map(c => Command(c))
    } else {
      assert_true(d.on_files_dropped(owner, _ => update()))
      [Command(FilesDropped(win.id, 0.0, 0.0, ["picked"]))]
    }
    bundle.flush_rc = -3
    assert_eq(host.nb_rt_set_text(bundle.save, "Pending"), 0)
    assert_true(desktop.step(shaper) < 0)
    assert_true(host.needs_frame())
    assert_false(desktop.needs_frame())
    bundle.flush_rc = 0
    desktop.process(ax_batch(items)) |> ignore
    assert_true(updated)
    assert_true(desktop.needs_frame())
    assert_eq(desktop.step(shaper), 0)
    assert_eq(desktop.shutdown(), 0)
  }
}

///|
test "shutdown cancels pending dialogs and disables drops before the host closes" {
  let (desktop, win, host) = list_host()
  assert_eq(desktop.step(@engine.DeterministicMetricsShaper::new()), 0)
  let d = host.driver()
  let owner = d.root().unwrap().scope()
  let port = @host.DeterministicDialogPort::new()
  assert_true(d.set_dialog_port(port))
  // This request outlives the mounted subtree unless shutdown cancels it.
  let id = d
    .begin_file_dialog(
      d.root_scope(),
      win.id,
      OpenOne,
      @host.FileDialogSpec::new(),
      _ => (),
    )
    .unwrap()
  assert_true(d.on_files_dropped(owner, _ => ()))
  desktop.process(ax_batch([])) |> ignore
  assert_true(port.is_pending(id))
  assert_eq(win.drop_changes, [true])
  let mut disabled_at_close = false
  owner.on_cleanup(() => {
    disabled_at_close = !port.is_pending(id) &&
      win.drop_changes == [true, false]
  })
  assert_eq(desktop.shutdown(), 0)
  assert_true(disabled_at_close)
  assert_false(port.is_pending(id))
  assert_eq(win.drop_changes, [true, false])
  assert_true(desktop.exit_requested())
  assert_true(host.state() is Closed)
}
