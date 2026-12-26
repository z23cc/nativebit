///|
fn submit_window(extended~ : Bool) -> @signal.SceneDriver raise {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300,
    viewport_h=200,
  )
  if extended {
    assert_true(@signal.WorkbenchExt::new(driver).install())
  }
  driver
}

///|
fn submit_frame(
  driver : @signal.SceneDriver,
  extended~ : Bool,
  submit~ : (FixedArray[Byte]) -> @engine.SubmitResult = _ => Accepted,
) -> @signal.FrameOutcome {
  if extended {
    show(driver, submit~)
  } else {
    driver.frame(@engine.DeterministicMetricsShaper::new(), submit~)
  }
}

///|
fn check_replaced_root(extended~ : Bool) -> Unit raise {
  let driver = submit_window(extended~)
  let faults = driver.record_faults()
  let owner = driver.root_scope().child()
  let old = driver.mount_layered_root_in(owner, 1UL).unwrap()
  let chord = @engine.chord_char(@engine.mod_ctrl, 'k')
  let key = @signal.KeyInput::chord(@engine.mod_ctrl, 'k')
  assert_true(old.bind_keymap(() => ([chord], [12U]), action=(3, 7)))
  assert_true(submit_frame(driver, extended~) is Staged(Accepted))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = submit_frame(driver, extended~, submit=_ => {
    driver.push_key(key) |> ignore
    owner.dispose()
    let root = driver
      .mount_layered_root_in(driver.root_scope().child(), 2UL)
      .unwrap()
    try! assert_true(root.bind_keymap(() => ([chord], [777U]), action=(3, 7)))
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_eq(driver.accepted_frames(), 2)
  assert_eq(driver.take_actions(), [])
  assert_true(submit_frame(driver, extended~) is Staged(Accepted))
  assert_eq(driver.take_actions(), [])
  driver.push_key(key) |> ignore
  assert_eq(driver.take_actions(), [Command(777U, 3, 7)])
  assert_eq(heard(faults), [])
}

///|
test "a queued chord cannot pass from a disposed layered root to its replacement" {
  check_replaced_root(extended=false)
}

///|
test "an extended frame cannot pass a queued chord to a replacement root" {
  check_replaced_root(extended=true)
}

///|
fn check_unseen_button(extended~ : Bool) -> Unit raise {
  let driver = submit_window(extended~)
  let faults = driver.record_faults()
  let scene = driver.scene()
  let root = driver.mount_root(1UL).unwrap()
  let button = @signal.NodeHandle::box(
    root.scope(),
    scene,
    2UL,
    layout=canvas_box(100, 60),
  )
  let mut hits = 0
  assert_true(driver.on_action(button, () => hits += 1))
  let result = submit_frame(driver, extended~, submit=_ => {
    lclick_at(driver, 5, 5)
    try! assert_true(root.append(button))
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_eq(driver.accepted_frames(), 1)
  assert_eq(hits, 0)
  assert_true(submit_frame(driver, extended~) is Staged(Accepted))
  assert_eq(hits, 0)
  lclick_at(driver, 5, 5)
  assert_eq(hits, 1)
  assert_eq(heard(faults), [])
}

///|
test "a button attached and laid out in submit takes no click until shown" {
  check_unseen_button(extended=false)
}

///|
test "an extended frame excludes a button first attached in submit" {
  check_unseen_button(extended=true)
}

///|
test "a button disposed in submit still shields the button underneath until shown" {
  let driver = submit_window(extended=false)
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  let scene = driver.scene()
  let hits = []
  let add = (key : UInt64, z : Int32) => {
    let button = @signal.NodeHandle::box(
      root.scope().child(),
      scene,
      key,
      layout=canvas_box(100, 60).with_absolute(top=Pt(0), left=Pt(0), z~),
    )
    try! assert_true(root.append(button))
    try! assert_true(driver.on_action(button, () => hits.push(key)))
    button
  }
  add(2UL, 0) |> ignore
  let cover = add(3UL, 1)
  assert_true(show(driver) is Staged(Accepted))
  lclick_at(driver, 5, 5)
  assert_eq(hits, [3UL])
  scene.mark_dirty(@engine.dirty_paint)
  let result = show(driver, submit=_ => {
    lclick_at(driver, 5, 5)
    cover.scope().dispose()
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(hits, [3UL])
  lclick_at(driver, 5, 5)
  assert_eq(hits, [3UL])
  assert_true(show(driver) is Staged(Accepted))
  lclick_at(driver, 5, 5)
  assert_eq(hits, [3UL, 2UL])
}

///|
test "replacing a native shortcut in submit changes its handler only when shown" {
  let driver = submit_window(extended=false)
  let root = driver.mount_root(1UL).unwrap()
  let key = @signal.KeyInput::chord(0U, 'k')
  let hits = []
  assert_true(driver.on_keys(root, () => [(k_chord(), () => hits.push(42))]))
  assert_true(show(driver) is Staged(Accepted))
  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = show(driver, submit=_ => {
    try! assert_true(
      driver.on_keys(root, () => [(k_chord(), () => hits.push(99))]),
    )
    driver.push_key(key) |> ignore
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(hits, [42])
  driver.push_key(key) |> ignore
  assert_eq(hits, [42, 42])
  assert_true(show(driver) is Staged(Accepted))
  driver.push_key(key) |> ignore
  assert_eq(hits, [42, 42, 99])
}

///|
test "a replacement plain root cannot receive a queued native shortcut" {
  let driver = submit_window(extended=false)
  let faults = driver.record_faults()
  let owner = driver.root_scope().child()
  let old = driver.mount_root_in(owner, 1UL).unwrap()
  let key = @signal.KeyInput::chord(0U, 'k')
  let hits = []
  assert_true(driver.on_keys(old, () => [(k_chord(), () => hits.push(1))]))
  assert_true(show(driver) is Staged(Accepted))
  driver.push_key(key) |> ignore
  assert_eq(hits, [1])
  driver.scene().mark_dirty(@engine.dirty_paint)
  let result = show(driver, submit=_ => {
    driver.push_key(key) |> ignore
    owner.dispose()
    let root = driver.mount_root_in(driver.root_scope().child(), 1UL).unwrap()
    try! assert_true(
      driver.on_keys(root, () => [(k_chord(), () => hits.push(2))]),
    )
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_eq(hits, [1])
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(hits, [1])
  driver.push_key(key) |> ignore
  assert_eq(hits, [1, 2])
}

///|
test "a focus target added in submit cannot take a native key before it is shown" {
  let driver = submit_window(extended=false)
  let faults = driver.record_faults()
  let scene = driver.scene()
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  let key = @signal.KeyInput::chord(0U, 'k')
  let mut hits = 0
  let result = show(driver, submit=_ => {
    driver.push_key(key) |> ignore
    let node = @signal.NodeHandle::box(
      root.scope(),
      scene,
      2UL,
      layout=canvas_box(100, 60),
    )
    try! assert_true(root.append(node))
    try! assert_true(scene.set_control_flags(node.id(), @engine.ctrl_focusable))
    try! assert_true(driver.on_keys(node, () => [(k_chord(), () => hits += 1)]))
    scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
    try! assert_true(scene.focus_id(node.id(), 300, 200))
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(heard(faults), [ChangedInSubmit])
  assert_eq(hits, 0)
  assert_true(show(driver) is Staged(Accepted))
  assert_eq(hits, 0)
  driver.push_key(key) |> ignore
  assert_eq(hits, 1)
}

///|
test "a key rebound during submit keeps its old command through Retry" {
  for extended in [false, true] {
    let driver = submit_window(extended~)
    let faults = driver.record_faults()
    let root = driver.mount_root(1UL).unwrap()
    let chord = @engine.chord_char(@engine.mod_ctrl, 'k')
    let key = @signal.KeyInput::chord(@engine.mod_ctrl, 'k')
    assert_true(root.bind_keymap(() => ([chord], [42U]), action=(3, 7)))
    let first = submit_frame(driver, extended~, submit=_ => {
      try! assert_true(root.bind_keymap(() => ([chord], [99U]), action=(3, 7)))
      driver.push_key(key) |> ignore
      Accepted
    })
    assert_true(first is Staged(Accepted))
    assert_eq(heard(faults), [ChangedInSubmit])
    assert_eq(driver.take_actions(), [Command(42U, 3, 7)])
    let retry = submit_frame(driver, extended~, submit=_ => {
      driver.push_key(key) |> ignore
      Retry
    })
    assert_true(retry is Staged(Retry))
    assert_eq(driver.accepted_frames(), 1)
    assert_eq(driver.take_actions(), [Command(42U, 3, 7)])
    assert_true(submit_frame(driver, extended~) is Staged(Accepted))
    assert_eq(driver.accepted_frames(), 2)
    driver.push_key(key) |> ignore
    assert_eq(driver.take_actions(), [Command(99U, 3, 7)])
    assert_eq(heard(faults), [])
  }
}

///|
test "Tab reaches a host view on its first accepted frame but not after Retry" {
  let f = fake_views()
  let view = f.add(f.root.scope(), f.root, 2UL)
  let tab = @signal.KeyInput::key(@engine.vk_tab)
  assert_true(canvas_frame(f.d, answer=Retry) is Staged(Retry))
  assert_eq(
    f.d.scene().control_flags_of(view.id()) & @engine.ctrl_focusable,
    0U,
  )
  f.d.push_key(tab) |> ignore
  assert_false(f.d.scene().focused_id() == view.id())
  assert_true(canvas_frame(f.d) is Staged(Accepted))
  f.d.push_key(tab) |> ignore
  assert_eq(f.d.scene().focused_id(), view.id())
}

///|
test "a host view can decline focus during its first submit" {
  let f = fake_views()
  let view = f.add(f.root.scope(), f.root, 2UL)
  let outcome = show(f.d, submit=_ => {
    try! assert_true(f.views.report(f.made[0], Ready(false)))
    Accepted
  })
  assert_true(outcome is Staged(Accepted))
  assert_eq(
    f.d.scene().control_flags_of(view.id()) & @engine.ctrl_focusable,
    0U,
  )
  f.d.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
  assert_false(f.d.scene().focused_id() == view.id())
}

///|
fn submit_focus_target(
  driver : @signal.SceneDriver,
  parent : @signal.NodeHandle,
  key : UInt64,
  x : Float,
) -> @signal.NodeHandle raise {
  let node = @signal.NodeHandle::box(
    parent.scope().child(),
    driver.scene(),
    key,
    layout=canvas_box(50, 40).with_absolute(top=Pt(0), left=Pt(x)),
  )
  assert_true(parent.append(node))
  assert_true(
    driver.scene().set_control_flags(node.id(), @engine.ctrl_focusable),
  )
  node
}

///|
test "Tab continues past a focused node removed during submit" {
  for extended in [false, true] {
    for another_frame in [false, true] {
      let driver = submit_window(extended~)
      let scene = driver.scene()
      let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
      submit_focus_target(driver, root, 2UL, 0) |> ignore
      let middle = @signal.NodeHandle::box(root.scope(), scene, 3UL)
      assert_true(root.append(middle))
      let last = submit_focus_target(driver, root, 4UL, 100)
      assert_true(submit_frame(driver, extended~) is Staged(Accepted))
      // Only the candidate frame knows where this new tab stop belongs.
      let current = submit_focus_target(driver, middle, 5UL, 50)
      scene.layout(300, 200, @engine.DeterministicMetricsShaper::new())
      assert_true(scene.focus_id(current.id(), 300, 200))
      let result = submit_frame(driver, extended~, submit=_ => {
        current.scope().dispose()
        Accepted
      })
      assert_true(result is Staged(Accepted))
      assert_false(scene.focused_id().is_present())
      if another_frame {
        assert_true(submit_frame(driver, extended~) is Staged(Accepted))
      }
      driver.push_key(@signal.KeyInput::key(@engine.vk_tab)) |> ignore
      assert_eq(scene.focused_id(), last.id())
    }
  }
}

///|
test "Retry preserves the accepted transform and a late write waits one more frame" {
  let driver = submit_window(extended=true)
  let ext = driver.surface_ext()
  let root = driver.mount_root(1UL, layout=canvas_box(300, 200)).unwrap()
  let button = submit_focus_target(driver, root, 2UL, 0)
  let mut hits = 0
  assert_true(driver.on_action(button, () => hits += 1))
  let x = root.scope().signal(0.0F)
  ext.bind_transform(button, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: x.get(),
  })
  let shown_x = () => driver.scene().presented_rect(button.id()).unwrap().x
  assert_true(submit_frame(driver, extended=true) is Staged(Accepted))
  assert_eq(ext.accepted_frames(), 1)
  x.set(100)
  assert_true(
    submit_frame(driver, extended=true, submit=_ => Retry) is Staged(Retry),
  )
  assert_eq(ext.accepted_frames(), 1)
  assert_eq(shown_x(), 0)
  lclick_at(driver, 5, 5)
  assert_eq(hits, 1)
  lclick_at(driver, 105, 5)
  assert_eq(hits, 1)
  let result = submit_frame(driver, extended=true, submit=_ => {
    x.set(200)
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(shown_x(), 100)
  lclick_at(driver, 105, 5)
  assert_eq(hits, 2)
  assert_true(submit_frame(driver, extended=true) is Staged(Accepted))
  assert_eq(shown_x(), 200)
  assert_eq(ext.accepted_frames(), 3)
}
