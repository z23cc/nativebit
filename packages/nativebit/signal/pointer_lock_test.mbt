///|
test "the grant separates queued buttons and wheels, all relative motion survives a late frame" {
  let f = zoom_fx(() => (1.0, 0.0, 0.0))
  let d = f.driver
  let token = Ref(0U)
  let results = []
  let motion = Ref((0.0 : Float))
  let buttons = []
  let wheels = []
  d.on_wheel(f.page, e => {
    wheels.push(e.dy)
    true
  })
  |> ignore
  f.frame()
  d.set_pointer_lock_port((g, on) => {
    if on {
      token.val = g
    }
    true
  })
  assert_true(
    d.lock_pointer(
      f.page,
      (dx, _) => motion.val += dx,
      r => results.push(r),
      on_button=(phase, _) => buttons.push(phase),
      on_wheel=(_, dy) => wheels.push(-dy),
    ),
  )
  d.scene().mark_dirty(@engine.dirty_paint)
  let result = d.frame_ext(f.shaper, viewport_w=480, viewport_h=320, submit=_ => {
    d.push_pointer(50, 40, Down)
    d.push_scroll(50, 40, 0, 4) |> ignore
    d.push_pointer(0, 0, Down, mods=0x8000U, seq_id=token.val)
    d.push_pointer(500, 400, Down)
    d.push_scroll(500, 400, 0, 7) |> ignore
    for _ in 0..<100 {
      d.push_pointer(3, 1, Move, mods=0x8000U, seq_id=token.val)
    }
    d.push_pointer(111, 222, Move)
    try! assert_eq(motion.val, 0)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(motion.val, 300)
  assert_true(buttons == [Down])
  assert_true(d.try_navigation(1, 1, Back, 99U, 0U))
  assert_true(buttons == [Down, Down])
  assert_eq(wheels, [4, -7])
  assert_true(results == [Acquired])
  d.unlock_pointer()
  assert_true(results == [Acquired, Released])
}

///|
test "escape, focus loss, cancellation, unmount and shutdown release exactly once" {
  for reason in [@signal.LockResult::Escape, Focus, System, Unmounted, Released] {
    let (d, node, scope) = native_fixture()
    assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
    let events = []
    let ops = []
    let token = Ref(0U)
    d.set_pointer_lock_port((g, on) => {
      token.val = g
      ops.push(on)
      true
    })
    let retry = Ref(false)
    assert_true(
      d.lock_pointer(node, (_, _) => (), r => {
        events.push(r)
        if r is Escape {
          retry.val = d.lock_pointer(node, (_, _) => (), _ => ())
        }
      }),
    )
    d.push_pointer(0, 0, Down, mods=0x8000U, seq_id=token.val)
    match reason {
      Escape =>
        assert_eq(d.push_key(@signal.KeyInput::key(@engine.vk_escape)), L3)
      Focus => d.push_window_focus(false)
      System => d.push_pointer(0, 0, Cancel, mods=0x8000U, seq_id=token.val)
      Unmounted => scope.dispose()
      _ => d.unlock_pointer()
    }
    d.unlock_pointer()
    assert_false(retry.val)
    assert_true(events == [Acquired, reason])
    assert_eq(ops, [true, false])
  }
}

///|
test "a refused request, a delayed grant after release and a system dialog cannot keep a lock" {
  let (d, node, scope) = native_fixture()
  assert_true(d.bind_window(1U, dialogs=@host.DeterministicDialogPort::new()))
  assert_true(d.frame(@engine.DeterministicMetricsShaper::new()) is Staged(_))
  let count = scope.child_count()
  let events = []
  let ask = () => d.lock_pointer(node, (_, _) => (), r => events.push(r))
  assert_false(ask())
  let token = Ref(0U)
  d.set_pointer_lock_port((g, _) => {
    token.val = g
    true
  })
  assert_true(ask())
  let old = token.val
  d.unlock_pointer()
  assert_true(ask())
  d.push_pointer(0, 0, Down, mods=0x8000U, seq_id=old)
  assert_true(events == [Refused, Released])
  d.push_pointer(0, 0, Down, mods=0x8000U, seq_id=token.val)
  assert_eq(scope.child_count(), count + 1)
  d.begin_file_dialog(scope, 1U, OpenOne, @host.FileDialogSpec::new(), _ => ())
  |> ignore
  assert_true(events == [Refused, Released, Acquired, System])
}
