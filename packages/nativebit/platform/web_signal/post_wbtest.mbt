///|
test "post requires a live session and hands the callback the current app" {
  let entry = SignalWebEntry::new((host : @runtime_abi.RuntimeHost) => host)
  let calls = []
  assert_eq(entry.post(host => calls.push(host)), 0)
  assert_true(calls.is_empty())
  let live = mounted_entry()
  let app = live.app().unwrap()
  assert_eq(live.post(host => calls.push(host)), 1)
  assert_eq(calls.length(), 1)
  assert_true(physical_equal(calls[0], app))
  assert_eq(app.close(), 0)
}

///|
test "post and pointer actions replay in arrival order after Retry" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let driver = host.driver()
  let root = driver.root().unwrap()
  let layout = @engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(24.0))
  let button = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    41UL,
    layout~,
  )
  assert_true(root.append(button))
  let log = []
  assert_true(driver.on_action(button, () => log.push("click")))
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let posted = []
  let mut inside = false
  assert_true(
    host.flush(shaper, submit=_ => {
      posted.push(entry.post(_ => log.push("before")))
      entry.push_pointer(50.0, 10.0, 0, 0, 8, 17)
      entry.push_pointer(50.0, 10.0, 2, 0, 8, 17)
      posted.push(entry.post(_ => log.push("after")))
      inside = !log.is_empty()
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_eq(posted, [1, 1])
  assert_false(inside)
  assert_eq(log, ["before", "click", "after"])
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  assert_eq(log, ["before", "click", "after"])
  assert_eq(host.close(), 0)
}

///|
test "reinitializing the entry discards posts waiting on the old session" {
  let entry = mounted_entry()
  let old = entry.app().unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let calls = []
  let mut posted = 0
  assert_true(
    old.flush(shaper, submit=_ => {
      posted = entry.post(app => calls.push(app))
      entry.in_init = true
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_eq(posted, 1)
  assert_true(calls.is_empty())
  assert_eq(old.dispose(old.root_scope()), 0)
  assert_eq(old.close(), 0)
  let next = mounted_entry()
  entry.web = next.web
  entry.app = next.app
  entry.in_init = false
  assert_true(old.state() is Closed)
  assert_true(calls.is_empty())
  assert_eq(entry.post(app => calls.push(app)), 1)
  assert_eq(calls.length(), 1)
  assert_true(physical_equal(calls[0], next.app().unwrap()))
  assert_eq(next.app().unwrap().close(), 0)
}

///|
test "disposing without reinitializing drops a post queued during submit" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut calls = 0
  let mut posted = 0
  // Detach without importing host.release_shape into moonrun.
  assert_true(
    host.flush(shaper, submit=_ => {
      posted = entry.post(_ => calls += 1)
      entry.web = None
      entry.app = None
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_eq(posted, 1)
  assert_eq(calls, 0)
  assert_eq(host.dispose(host.root_scope()), 0)
  assert_eq(host.close(), 0)
  assert_eq(entry.post(_ => calls += 1), 0)
  assert_eq(calls, 0)
}

///|
test "browser thumb buttons bubble without primary clicks, middle clicks or late navigation" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let d = host.driver()
  let root = d.root().unwrap()
  let button = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    41UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(100)).with_h(Pt(24)),
  )
  assert_true(root.append(button))
  let log = []
  assert_true(d.on_action(button, () => log.push(0)))
  assert_true(d.on_aux_press(button, () => log.push(1)))
  assert_true(
    d.on_navigation(button, b => {
      log.push(if b is Back { 3 } else { 4 })
      b is Back
    }),
  )
  assert_true(
    d.on_navigation(root, _ => {
      log.push(5)
      false
    }),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  let mut handled = -1
  assert_true(
    host.flush(shaper, submit=_ => {
      handled = entry.try_pointer(50, 10, 0, 3, 0, 1)
      Retry
    })
    is Frame(Staged(Retry)),
  )
  assert_eq(handled, 0)
  assert_true(host.flush(shaper) is Frame(Staged(Accepted)))
  assert_true(log.is_empty())
  for b in [1, 3, 4, 5] {
    assert_eq(entry.try_pointer(50, 10, 0, b, 0, b), if b == 3 { 1 } else { 0 })
    assert_eq(entry.try_pointer(50, 10, 2, b, 0, b), 0)
  }
  assert_eq(log, [1, 3, 4, 5])
  assert_eq(host.close(), 0)
}

///|
test "an active IME bridge still sends printable continuation keys and replays a mismatch once" {
  let entry = mounted_entry()
  let host = entry.app().unwrap()
  let d = host.driver()
  let root = d.root().unwrap()
  let sc = root.scope()
  let buffer = @signal.TextBuffer::new(sc)
  let input = d
    .mount_text_field(
      sc,
      root,
      78UL,
      buffer,
      layout=@engine.LayoutStyle::default().with_h(Pt(24)),
    )
    .unwrap()
  let calls = []
  let r = @widgets.CommandRegistry::new(sc, id => calls.push(id), driver=d)
  assert_true(r.register(sc, [@widgets.Command::new(7U, "Run", 7)]))
  assert_true(
    r.set_sequence(7U, [
      @engine.chord_char(d.primary_mod(), 'k'),
      @engine.chord_char(0U, 'a'),
    ]),
  )
  assert_true(d.on_keys(root, () => r.bindings()))
  assert_true(
    host.flush(@engine.DeterministicMetricsShaper::new())
    is Frame(Staged(Accepted)),
  )
  assert_true(d.focus_id(input.id()))
  assert_true(d.ime_model() is Some({ active: true, .. }))
  let web = entry.web.unwrap()
  for c in ["a", "b"] {
    assert_eq(
      web.push_key(
        40,
        d.primary_mod().reinterpret_as_int(),
        0,
        0,
        "k",
        "",
        0,
        0,
      ),
      5,
    )
    assert_eq(
      web.push_key(if c == "a" { 0 } else { 11 }, 0, 0, 0, c, "", 0, 0),
      5,
    )
  }
  assert_eq(calls, [7])
  assert_eq(buffer.text(), "b")
  assert_eq(host.close(), 0)
}
