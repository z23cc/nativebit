///|
test "a validation cannot consume an unread goal between request and reply" {
  for response_in_memo in [false, true] {
    for lock_mode in 0..<3 {
      let graph = @signal.Graph::new()
      let scope = @signal.Scope::root(graph)
      let faults = []
      graph.on_fault(Some(f => faults.push(f.code)))
      let input = scope.signal(0)
      let goal = scope.memo(() => input.get() * 2)
      let audit = scope.signal(0)
      scope.effect(() => audit.get() |> ignore)
      let locked = scope.memo(() => {
        let v = input.get()
        if lock_mode == 2 {
          audit.set(v)
        }
        v < 0
      })
      let requested = scope.signal(0)
      let applied = scope.signal(0)
      let request = () => {
        let want = goal.peek()
        if applied.get() != want {
          requested.set_if_changed(want) |> ignore
        }
      }
      let response = scope.memo(() => {
        request()
        0
      })
      scope.effect(() => {
        if lock_mode > 0 && locked.get() {
          return
        }
        if response_in_memo {
          response.get() |> ignore
        } else {
          request()
        }
      })
      scope.effect(() => applied.set_if_changed(requested.get()) |> ignore)
      let steps = Array::makei(399, _ => scope.signal(false))
      for i in 0..<398 {
        scope.effect(() => {
          if steps[i].get() {
            if i % 2 == 0 {
              input.set(i / 2 + 2)
            }
            steps[i + 1].set(true)
          }
        })
      }
      input.set(1)
      applied.set(-1)
      steps[0].set(true)
      graph.flush() |> ignore
      assert_eq(
        (input.peek(), requested.peek(), applied.peek()),
        (200, 400, 400),
      )
      assert_eq(faults, [])
      assert_eq(graph.pending_effects(), 0)
    }
  }
}

///|
test "a body that did not read the target must not discard its change" {
  for pull_first in [false, true] {
    let graph = @signal.Graph::new()
    let scope = @signal.Scope::root(graph)
    let faults = []
    graph.on_fault(Some(f => faults.push(f.code)))
    let input = scope.signal(0)
    let goal = scope.memo(() => input.get() * 2)
    if pull_first {
      scope.effect(() => goal.get() |> ignore)
    }
    let request = scope.signal(0)
    let ack = scope.signal(0)
    let mut seen = 0
    scope.effect(() => {
      let s = ack.get()
      if s % 2 == 1 {
        request.set(s + 1)
      } else {
        let g = goal.peek()
        if g != seen {
          seen = g
          request.set(s + 1)
        }
      }
    })
    scope.effect(() => ack.set_if_changed(request.get()) |> ignore)
    let steps = Array::makei(399, _ => scope.signal(false))
    for i in 0..<398 {
      scope.effect(() => {
        if steps[i].get() {
          if i % 4 == 0 {
            input.set(i / 4 + 2)
          }
          steps[i + 1].set(true)
        }
      })
    }
    input.set(1)
    ack.set(2)
    steps[0].set(true)
    graph.flush() |> ignore
    assert_eq(seen, 202)
    assert_eq(faults, [])
  }
}

///|
test "two writes separated by a pull are distinct changes in the same turn" {
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let faults = []
  graph.on_fault(Some(f => faults.push(f.code)))
  let input = scope.signal(0)
  let goal = scope.memo(() => input.get() * 2)
  let mirror = scope.signal(0)
  scope.effect(() => goal.get() |> ignore)
  scope.effect(() => {
    let want = goal.peek()
    if mirror.get() != want {
      mirror.set(want)
    }
  })
  let steps = Array::makei(201, _ => scope.signal(false))
  for i in 0..<200 {
    scope.effect(() => {
      if steps[i].get() {
        input.set(-1)
        goal.peek() |> ignore
        input.set(i + 1)
        steps[i + 1].set(true)
      }
    })
  }
  mirror.set(-1)
  steps[0].set(true)
  graph.flush() |> ignore
  assert_eq(mirror.peek(), 400)
  assert_eq(faults, [])
}

///|
test "cached mutual dependency with stable outer memo" {
  // A broken cycle detector must still leave this test bounded.
  let cap = 1800
  let graph = @signal.Graph::new()
  let scope = @signal.Scope::root(graph)
  let faults = []
  graph.on_fault(Some(f => faults.push(f.code)))
  let enabled = scope.signal(false)
  let mut other : @signal.Memo[Int32]? = None
  let mut n = 0
  let a = scope.memo(() => {
    n += 1
    if enabled.get() && n < cap {
      1 - other.unwrap().get()
    } else {
      0
    }
  })
  let b = scope.memo(() => a.get())
  other = Some(b)
  let tip = scope.memo(() => {
    b.get() |> ignore
    0
  })
  let mut bodies = 0
  scope.effect(() => {
    tip.get() |> ignore
    bodies += 1
  })
  enabled.set(true)
  graph.flush() |> ignore
  assert_true(n < cap)
  assert_eq(faults, [EffectNeverEnds])
  assert_eq(graph.pending_effects(), 0)
  assert_eq(bodies, 1)
  let stopped = n
  enabled.set(false)
  graph.flush() |> ignore
  assert_true(n > stopped)
  assert_eq(bodies, 2)
  assert_eq(faults, [EffectNeverEnds])
  assert_eq(graph.pending_effects(), 0)
}

///|
test "shared feedback stops without starving independent validation" {
  for readers in [0, 1, 2, 3] {
    let graph = @signal.Graph::new()
    let scope = @signal.Scope::root(graph)
    let faults = []
    graph.on_fault(Some(f => faults.push(f.code)))
    let enabled = scope.signal(false)
    let mut other : @signal.Memo[Int32]? = None
    let mut n = 0
    let a = scope.memo(() => {
      n += 1
      if enabled.get() && n < 5000 {
        1 - other.unwrap().get()
      } else {
        0
      }
    })
    let b = scope.memo(() => a.get())
    other = Some(b)
    // The single reader sees flips directly. The others see a constant.
    for i in 0..<readers {
      let source = if i == 1 { a } else { b }
      let tip = scope.memo(() => {
        source.get() |> ignore
        0
      })
      scope.effect(() => {
        if readers == 1 {
          source.get() |> ignore
        } else {
          tip.get() |> ignore
        }
      })
    }
    let steps = Array::makei(201, _ => scope.signal(false))
    let step = scope.signal(0)
    let done = scope.memo(() => step.get() == 200)
    scope.effect(() => done.get() |> ignore)
    let seen = []
    scope.effect(() => seen.push(done.get()))
    for i in 0..<200 {
      scope.effect(() => {
        if steps[i].get() {
          step.set(i + 1)
          steps[i + 1].set(true)
        }
      })
    }
    steps[0].set(true)
    enabled.set(true)
    graph.flush() |> ignore
    assert_eq(seen, [false, true])
    assert_true(n < 5000)
    assert_eq(graph.pending_effects(), 0)
    assert_eq(faults.is_empty(), readers == 0)
    assert_true(faults.length() <= readers)
    for fault in faults {
      assert_eq(fault, EffectNeverEnds)
    }
  }
}

///|
test "retired Glide action cannot dispatch" {
  let driver = submit_window(extended=true)
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  let scene = driver.scene()
  let b = lbtn(driver, root.scope().child(), root, 99UL, 42)
  let g = @engine.Glides::new(scene)
  assert_true(g.on_exit(b.id(), Timed(200, Linear)))
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(scene.hit_test_accepted_ext(5, 5, require_action=true), b.id())
  g.leave(b.id())
  assert_false(scene.is_valid(b.id()))
  assert_true(show(driver, submit=_ => Retry) is Staged(Retry))
  assert_false(
    scene.hit_test_accepted_ext(5, 5, require_action=true).is_present(),
  )
  lclick_at(driver, 5, 5)
  assert_eq(driver.take_actions(), [])
  let down = scene.apply_pointer_ext(1U, Down, 5, 5)
  let up = scene.apply_pointer_ext(1U, Up, 5, 5)
  assert_eq((down, up), (NoOp, NoOp))
  assert_eq(scene.apply_pointer(2U, Down, 5, 5), NoOp)
  assert_eq(scene.apply_pointer(2U, Up, 5, 5), NoOp)
  assert_false(scene.hit_test_accepted(5, 5, require_action=true).is_present())
  assert_eq(scene.hit_test_context_menu_candidates_ext(5, 5), [])
}

///|
test "space cannot activate a detached button first mounted during submit" {
  for extended in [false, true] {
    for native in [false, true] {
      check_first_space(extended~, native~)
    }
  }
}

///|
fn check_first_space(extended~ : Bool, native~ : Bool) -> Unit raise {
  let driver = submit_window(extended~)
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  let scene = driver.scene()
  let button = @signal.NodeHandle::box(
    root.scope(),
    scene,
    2UL,
    layout=canvas_box(100, 60),
  )
  let mut hits = 0
  if native {
    assert_true(driver.on_action(button, () => hits += 1))
  } else {
    assert_true(driver.register_action(button, 42))
  }
  assert_true(scene.set_control_flags(button.id(), @engine.ctrl_focusable))
  let faults = driver.record_faults()
  let result = submit_frame(driver, extended~, submit=_ => {
    driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
    try! assert_true(root.append(button))
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    try! assert_true(scene.focus_id(button.id(), 300, 200))
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_false(scene.in_accepted_keymap(button.id()))
  assert_eq(hits, 0)
  assert_eq(driver.take_actions(), [])
  assert_true(
    submit_frame(driver, extended~, submit=_ => Retry) is Staged(Retry),
  )
  driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  assert_eq(hits, 0)
  assert_eq(driver.take_actions(), [])
  assert_true(submit_frame(driver, extended~) is Staged(Accepted))
  assert_true(scene.in_accepted_keymap(button.id()))
  driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
  if native {
    assert_eq(hits, 1)
  } else {
    assert_eq(driver.take_actions(), [Invoke(42, "", button.key())])
  }
}

///|
test "an arrow replayed after submit cannot select a newly added choice" {
  let driver = submit_window(extended=false)
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  assert_true(scene.set_focus_group(root.id(), @engine.focus_group_roving_h))
  let flags = @engine.ctrl_focusable | @engine.ctrl_roving_choice
  let first = lbtn(driver, root.scope(), root, 2UL, 10)
  assert_true(scene.set_control_flags(first.id(), flags))
  let next = @signal.NodeHandle::box(
    root.scope(),
    scene,
    3UL,
    layout=canvas_box(80, 24),
  )
  let mut hits = 0
  assert_true(driver.on_action(next, () => hits += 1))
  assert_true(scene.set_control_flags(next.id(), flags))
  assert_true(show(driver) is Staged(Accepted))
  assert_true(scene.focus_id(first.id(), 300, 200))
  scene.mark_dirty(@engine.dirty_paint)
  let faults = driver.record_faults()
  let outcome = show(driver, submit=_ => {
    try! assert_true(root.append(next))
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    driver.push_key(@signal.KeyInput::key(@engine.vk_right)) |> ignore
    Accepted
  })
  assert_true(outcome is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_eq(scene.focused_id(), next.id())
  assert_false(scene.in_accepted_keymap(next.id()))
  assert_eq(hits, 0)
}

///|
test "a registered list row waits for its first accepted frame" {
  let driver = submit_window(extended=false)
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  let panel = @signal.NodeHandle::box(
    root.scope(),
    scene,
    2UL,
    layout=canvas_box(300, 100),
  )
  let list = @signal.mount_virtual_list(
    root.scope(),
    panel,
    3UL,
    row_h=20,
    viewport_h=100,
    () => 1,
    (_, row, _) => try! assert_true(driver.register_action(row, 42)),
  )
  driver.set_list_cursor(list, 0)
  let faults = driver.record_faults()
  let press = () => {
    driver.push_key(@signal.KeyInput::key(@engine.vk_space)) |> ignore
    driver.push_key(@signal.KeyInput::key(@engine.vk_return)) |> ignore
  }
  let outcome = show(driver, submit=_ => {
    try! assert_true(root.append(panel))
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    try! assert_true(scene.focus_id(list.id(), 300, 200))
    press()
    Accepted
  })
  assert_true(outcome is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_false(scene.in_accepted_keymap(list.row_id(0).unwrap()))
  assert_eq(driver.take_actions(), [])
  assert_true(show(driver) is Staged(Accepted))
  press()
  assert_eq(driver.take_actions().length(), 2)
}
