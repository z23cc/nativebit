///|
fn popover_motion_frame(
  f : Fx,
  now : UInt64,
  result~ : @engine.SubmitResult = Accepted,
) -> Unit raise {
  f.driver.set_frame_time_ns(now)
  let out = f.driver.begin_frame_ext(
    480.0,
    640.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    f.driver.on_submit_result_ext(result)
  } else {
    assert_true(out is Unchanged && result is Accepted)
  }
}

///|
test "popover fade restores focus and drops hits immediately, reopening cancels the old completion" {
  let f = layered_fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  let open = f.scope.signal(false)
  let done = Ref(0)
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => {
    open.set(true)
  })
  assert_true(
    f.ui.popover(
      f.scope,
      20UL,
      opener,
      () => open.get(),
      (s, panel) => {
        f.ui.button(s, panel, 21UL, () => "Inside", () => ()) |> ignore
      },
      _ => open.set(false),
      fade_out=ext,
      on_exit_done=() => done.val += 1,
    ),
  )
  assert_true(ext.install())
  let tick = 8_000_000UL
  let settle = 5_000_000_000UL
  let mut t = 1_000_000_000UL
  popover_motion_frame(f, t)
  f.press(@engine.vk_tab) |> ignore
  t += tick
  popover_motion_frame(f, t)
  assert_true(f.on(10UL))
  f.press(@engine.vk_return) |> ignore
  t += tick
  popover_motion_frame(f, t)
  assert_true(f.on(21UL))
  let child = f.scene().find_unique_by_key(21UL)
  let rect = f.key_rect(21UL)
  let hit = () => {
    f
    .scene()
    .hit_test_accepted_ext(
      rect.x + rect.w / 2.0,
      rect.y + rect.h / 2.0,
      require_action=true,
    )
  }
  assert_eq(hit(), child)

  open.set(false)
  t += tick
  popover_motion_frame(f, t)
  assert_true(f.scene().has_active_springs())
  assert_eq(f.scene().find_unique_by_key(21UL), child)
  assert_true(hit() != child)
  assert_true(f.on(10UL))
  assert_eq(done.val, 0)

  open.set(true)
  t += tick
  popover_motion_frame(f, t)
  t += settle
  popover_motion_frame(f, t)
  t += tick
  popover_motion_frame(f, t)
  assert_true(f.on(21UL))
  assert_true(hit().is_present())
  assert_eq(hit(), f.scene().find_unique_by_key(21UL))
  assert_eq(done.val, 0)

  open.set(false)
  t += tick
  popover_motion_frame(f, t)
  assert_true(f.on(10UL))
  assert_true(f.scene().has_active_springs())
  assert_eq(done.val, 0)
  t += settle
  popover_motion_frame(f, t, result=Retry)
  assert_eq(done.val, 0)
  f.driver.on_submit_result_ext(Accepted)
  t += tick
  popover_motion_frame(f, t)
  assert_eq(done.val, 1)
  assert_false(f.scene().has_active_springs())
  assert_false(f.scene().find_unique_by_key(21UL).is_present())
  t += tick
  popover_motion_frame(f, t)
  assert_eq(done.val, 1)
}

///|
test "popover rejects a foreign fade driver without reserving its key" {
  let f = layered_fx()
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => ())
  fn declare_popover(ext : @signal.WorkbenchExt) -> Bool {
    f.ui.popover(
      f.scope,
      20UL,
      opener,
      () => false,
      (_, _) => (),
      _ => (),
      fade_out=ext,
    )
  }
  assert_false(declare_popover(@signal.WorkbenchExt::new(layered_fx().driver)))
  assert_true(declare_popover(@signal.WorkbenchExt::new(f.driver)))
}

///|
test "closing a fading parent immediately disables its nested popover and keeps it closed" {
  let f = layered_fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  let open = f.scope.signal(true)
  let child_open = f.scope.signal(true)
  let builds = Ref(0)
  let actions = Ref(0)
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => ())
  assert_true(
    f.ui.popover(
      f.scope,
      20UL,
      opener,
      () => open.get(),
      (s, panel) => {
        let anchor = f.ui.button(s, panel, 21UL, () => "Submenu", () => ())
        f.ui.popover(
          s,
          30UL,
          anchor,
          () => child_open.get(),
          (sc, submenu) => {
            builds.val += 1
            f.ui.button(sc, submenu, 31UL, () => "Apply", () => actions.val += 1)
            |> ignore
          },
          _ => child_open.set(false),
        )
        |> ignore
      },
      _ => open.set(false),
      fade_out=ext,
    ),
  )
  assert_true(ext.install())
  let tick = 16_000_000UL
  let mut t = 1_000_000_000UL
  popover_motion_frame(f, t)
  t += tick
  popover_motion_frame(f, t)
  let child = f.scene().find_unique_by_key(31UL)
  let r = f.key_rect(31UL)
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  let hit = () => f.scene().hit_test_accepted_ext(x, y, require_action=true)
  assert_eq(hit(), child)
  assert_eq(f.focused(), child)

  open.set(false)
  for i in 0..<10 {
    // A fresh request to show the submenu must not revive it under a closing parent.
    if i == 2 {
      child_open.set(false)
    } else if i == 3 {
      child_open.set(true)
    }
    t += tick
    popover_motion_frame(f, t)
    assert_true(hit() != child, msg="submenu hit on closing frame \{i + 1}")
    assert_true(
      f.focused() != child,
      msg="submenu focused on closing frame \{i + 1}",
    )
    assert_eq(builds.val, 1)
    if i == 0 {
      assert_true(f.scene().has_active_springs())
      f.press(@engine.vk_return) |> ignore
      f.driver.push_pointer(x, y, Down, now_ns=t)
      f.driver.push_pointer(x, y, Up, now_ns=t)
    }
    assert_eq(actions.val, 0)
  }
  t += 5_000_000_000UL
  popover_motion_frame(f, t)
  popover_motion_frame(f, t + tick)
  assert_false(f.scene().find_unique_by_key(31UL).is_present())
  assert_eq(builds.val, 1)
  assert_eq(actions.val, 0)
}

///|
fn check_popover_retargets(fade : Bool) -> Unit raise {
  let f = layered_fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  let fade_out = if fade { Some(ext) } else { None }
  let open = f.scope.signal(true)
  let target = f.scope.signal((0.0 : Float))
  let done = Ref(0)
  let opener = f.ui.button(f.scope, f.root, 10UL, () => "Open", () => ())
  assert_true(
    f.ui.popover(
      f.scope,
      20UL,
      opener,
      () => open.get(),
      (s, panel) => {
        let node = f.ui.button(s, panel, 21UL, () => "Working", () => ())
        ext.bind_transform(node, () => {
          ..@engine.TransformStyle::default(),
          translate_x_pt: target.get(),
        })
        f.ui.transition(node, ext, [motion_x()]) |> ignore
      },
      _ => open.set(false),
      fade_out?,
      on_exit_done=() => done.val += 1,
    ),
  )
  assert_true(ext.install())
  let tick = 16_000_000UL
  let mut t = 1_000_000_000UL
  popover_motion_frame(f, t)
  target.set(50.0)
  t += tick
  popover_motion_frame(f, t)
  assert_true(f.scene().has_active_springs())

  open.set(false)
  // Keep changing the child target every 160 ms, even past the parent's settling time.
  for i in 0..<60 {
    if i % 10 == 0 {
      target.set(if i % 20 == 0 { 100.0 } else { 0.0 })
    }
    t += tick
    popover_motion_frame(f, t)
  }
  assert_eq(done.val, 1)
  assert_false(f.scene().find_unique_by_key(21UL).is_present())
  assert_false(f.scene().has_active_springs())
  popover_motion_frame(f, t + tick)
  assert_eq(done.val, 1)
}

///|
test "a retargeting child cannot delay a fading popover's exit completion" {
  check_popover_retargets(true)
}

///|
test "a retargeting child cannot delay popover exit completion without a fade" {
  check_popover_retargets(false)
}
