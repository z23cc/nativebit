///|
/// B01: a list row unmounted while the input before it settles pushes `c` from its cleanup; `c`
/// queues behind `a` on the direct path exactly as it does on a Retry replay.
test "rev-rebase B01: input pushed during the pre-input settle queues behind it" {
  for replay in [false, true] {
    let (_, d) = sig_driver()
    let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
    let s = d.root_scope()
    let (buf, field) = field_in(d, root, 51UL)
    let raw = s.signal(0)
    let mut queued = false
    let mut inside = "?"
    let list = @signal.mount_virtual_list(
      s,
      root,
      50UL,
      row_h=20.0,
      viewport_h=100.0,
      () => 1000,
      (row, _, i) => {
        if i == 0 {
          row.on_cleanup(() => {
            queued = d.push_key(@signal.KeyInput::text("c")) is Queued
            inside = buf.text()
          })
        }
      },
    )
    d.track_virtual_list(list, cursor=raw)
    lframe(d) |> ignore
    lclick(d, field)
    if replay {
      d.scene().mark_dirty(@engine.dirty_paint)
      let result = lframe(d, submit=_ => {
        raw.set(500)
        try! assert_eq(d.push_key(@signal.KeyInput::text("a")), Queued)
        try! assert_eq(buf.text(), "")
        Retry
      })
      assert_true(result is Staged(Retry))
    } else {
      raw.set(500)
      d.push_key(@signal.KeyInput::text("a")) |> ignore
    }
    assert_true(queued)
    assert_eq(inside, "")
    assert_eq(buf.text(), "ac")
    assert_eq(d.pending_input(), 0)
  }
}

///|
/// B02: a click inside a modal does not run the outside-press handler of a node in main.
test "rev-rebase B02: outside press skips a watch whose layer is not eligible" {
  let f = modal_fixture()
  let d = f.d
  let mut fired = 0
  assert_true(
    d.on_press_outside(f.main_btn, () => {
      fired += 1
      true
    }),
  )
  lframe(d) |> ignore
  f.open.set(true)
  lframe(d) |> ignore
  lclick(d, f.inner.val.unwrap())
  assert_eq(fired, 0)
  assert_eq(invoked(d).length(), 1)
}

///|
/// B03: a modal closed by Esc leaves main ineligible until the next Accepted, so `k` on main
/// waits for that frame.
test "rev-rebase B03: main shortcut waits for Accepted after a modal closes" {
  let f = modal_fixture()
  let d = f.d
  let main = d.root().unwrap()
  let mut hits = 0
  assert_true(
    d.on_keys(main, () => [(@engine.chord_char(0U, 'k'), () => hits += 1)]),
  )
  lframe(d) |> ignore
  f.open.set(true)
  lframe(d) |> ignore
  d.push_key(esc()) |> ignore
  d.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(hits, 0)
  lframe(d) |> ignore
  d.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(hits, 1)
}

///|
/// B03: a trap opened in the same batch is not shown yet, so its shortcut waits for Accepted.
test "rev-rebase B03: an unpublished trap does not take a shortcut" {
  let (d, main) = layered()
  let open = d.root_scope().signal(false)
  let k = @engine.chord_char(0U, 'k')
  let mut hits = 0
  let first = lbtn(d, d.root_scope(), main, 11UL, 11)
  popover(d, 20UL, open, [], (sc, m) => {
    m.bind_focus_scope(() => @engine.scope_trap)
    d.on_keys(m, () => [(k, () => hits += 1)]) |> ignore
    lbtn(d, sc, m, 21UL, 21) |> ignore
  })
  lframe(d) |> ignore
  lclick(d, first)
  d.invoke_app(() => open.set(true))
  assert_true(d.scene().active_focus_trap().is_present())
  d.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(hits, 0)
  lframe(d) |> ignore
  d.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
  assert_eq(hits, 1)
}

///|
/// B04: focus in a non-modal popover without a binding for `k` falls back to main's native keys.
test "rev-rebase B04: unmatched key in a non-modal layer falls back to main" {
  for native in [true, false] {
    let (d, main) = layered()
    let open = d.root_scope().signal(true)
    let k = @engine.chord_char(0U, 'k')
    let mut hits = 0
    if native {
      assert_true(d.on_keys(main, () => [(k, () => hits += 1)]))
    } else {
      assert_true(main.bind_keymap(() => ([k], [7U]), action=(3, 41)))
    }
    popover(d, 20UL, open, [], autofocus=true, (sc, m) => {
      lbtn(d, sc, m, 21UL, 21) |> ignore
    })
    lframe(d) |> ignore
    lframe(d) |> ignore
    assert_eq(d.scene().focused_id(), d.scene().find_by_key(21UL))
    assert_false(d.scene().active_focus_trap().is_present())
    d.push_key(@signal.KeyInput::chord(0U, 'k')) |> ignore
    let cmds = d.take_actions().length()
    if native {
      assert_eq(hits, 1)
      assert_eq(cmds, 0)
    } else {
      assert_eq(cmds, 1)
    }
  }
}

///|
/// B04 with Cancel: the main fallback does not take Esc from a focused non-modal layer that
/// has no Esc of its own; the layer is dismissed and main's Esc does not run.
test "rev-rebase B04: Esc in a non-modal layer dismisses it, not main's Esc" {
  let (d, main) = layered()
  let open = d.root_scope().signal(true)
  let dismissed : Array[UInt64] = []
  let mut main_esc = 0
  let key = @engine.chord_key(0U, @engine.vk_escape)
  assert_true(d.on_keys(main, () => [(key, () => main_esc += 1)]))
  popover(d, 20UL, open, dismissed, autofocus=true, (sc, m) => {
    lbtn(d, sc, m, 21UL, 21) |> ignore
  })
  lframe(d) |> ignore
  lframe(d) |> ignore
  assert_eq(d.scene().focused_id(), d.scene().find_by_key(21UL))
  d.push_key(esc()) |> ignore
  assert_eq(dismissed, [20UL])
  assert_eq(main_esc, 0)
}

///|
/// B05: a host-only app keeps entry timing: an ordinary write that disables a button after the
/// frame does not land before the click on the direct, Accepted and NeedFull paths.
test "rev-rebase B05: host-only ordinary write keeps entry timing" {
  for mode in [0, 1, 2] {
    let (_, d) = sig_driver()
    let root = d.mount_root(1UL, layout=sig_root_layout()).unwrap()
    let s = d.root_scope()
    let b = lbtn(d, s, root, 2UL, 33)
    let off = s.signal(false)
    b.bind_control_flags(() => {
      if off.get() {
        @engine.ctrl_disabled
      } else {
        @engine.ctrl_focusable
      }
    })
    lframe(d) |> ignore
    if mode > 0 {
      d.scene().mark_dirty(@engine.dirty_paint)
      let answer : @engine.SubmitResult = if mode == 1 {
        Accepted
      } else {
        NeedFull
      }
      let result = lframe(d, submit=_ => {
        off.set(true)
        lclick(d, b)
        answer
      })
      assert_eq(result, Staged(answer))
    } else {
      off.set(true)
      lclick(d, b)
    }
    assert_eq(invoked(d).length(), 1)
  }
}

///|
/// B06: a cursor set while the driver is idle asks for a frame, and that frame reveals the row.
test "rev-rebase B06: idle set_list_cursor wakes the driver" {
  let (d, l, _) = virtual_list_fixture()
  let sh = @engine.DeterministicMetricsShaper::new()
  for _ in 0..<4 {
    d.frame(sh) |> ignore
  }
  assert_false(d.needs_frame())
  d.set_list_cursor(l, 500)
  assert_true(d.needs_frame())
  d.frame(sh) |> ignore
  assert_true(l.row_id(500) is Some(_))
}

///|
/// B07: once a list takes a new cursor signal the old one no longer moves it, and repeated
/// replacement does not add subscriptions.
test "rev-rebase B07: a replaced cursor signal stops steering the list" {
  let (d, l, _) = virtual_list_fixture()
  let s = d.root_scope()
  let sh = @engine.DeterministicMetricsShaper::new()
  let old = s.signal(1)
  let fresh = s.signal(1)
  d.track_virtual_list(l, cursor=old)
  d.frame(sh) |> ignore
  d.track_virtual_list(l, cursor=fresh)
  d.frame(sh) |> ignore
  let before = d.graph().live_subscriptions()
  old.set(-1)
  fresh.set(500)
  d.frame(sh) |> ignore
  assert_true(l.row_id(500) is Some(_))
  d.scene().apply_scroll_request(l.id(), 0.0, 0.0) |> ignore
  d.frame(sh) |> ignore
  assert_true(l.row_id(500) is None)
  old.set(4)
  d.frame(sh) |> ignore
  assert_true(l.row_id(500) is None)
  for i in 0..<30 {
    d.track_virtual_list(l, cursor=s.signal(i))
  }
  assert_eq(d.graph().live_subscriptions(), before)
}

///|
/// B07: writing the replaced signal does not cancel a reveal the current cursor asked for.
test "rev-rebase B07: the old signal cannot cancel a pending reveal" {
  let (d, l, _) = virtual_list_fixture()
  let s = d.root_scope()
  let sh = @engine.DeterministicMetricsShaper::new()
  let old = s.signal(1)
  let fresh = s.signal(1)
  d.track_virtual_list(l, cursor=old)
  d.frame(sh) |> ignore
  d.track_virtual_list(l, cursor=fresh)
  d.frame(sh) |> ignore
  d.set_list_cursor(l, 500)
  d.frame(sh) |> ignore
  d.scene().apply_scroll_request(l.id(), 0.0, 0.0) |> ignore
  d.frame(sh) |> ignore
  assert_true(l.row_id(500) is None)
  old.set(-1)
  d.set_list_cursor(l, 500)
  d.frame(sh) |> ignore
  assert_eq(d.list_cursor(l), 500)
  assert_true(l.row_id(500) is Some(_))
}
