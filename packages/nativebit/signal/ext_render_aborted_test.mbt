///|
/// Regression tests for `RenderAborted` and mid-render frame refusals in `WorkbenchExt`:
/// an aborted or retried frame must leave zero half-committed state and the next frame must
/// recover cleanly.

///|
fn abort_test_fixture(
  rounded~ : Bool,
) -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @signal.NodeHandle,
  @signal.Signal[@nb.Color],
  @signal.Signal[Float],
) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let sc = root.scope()
  let bg = sc.signal(@nb.Color::rgb(10, 20, 30))
  let tx = sc.signal((0.0 : Float))
  let layout = if rounded {
    {
      ..@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
      overflow: Clip,
    }
  } else {
    @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0))
  }
  let card = @signal.NodeHandle::box(sc, driver.scene(), 2UL, layout~)
  card.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: bg.get(),
      radius: if rounded {
        @nb.Corners::all(10.0)
      } else {
        @nb.Corners::zero()
      },
    })
  })
  if rounded {
    ignore(
      driver.scene().set_control_flags(card.id(), @engine.ctrl_clip_rounded),
    )
  }
  ignore(root.append(card))
  (driver, root, card, bg, tx)
}

///|
test "render_aborted: mid-render UnsupportedFeature after Accepted leaves no half-committed state and recovers" {
  let (driver, _root, card, bg, tx) = abort_test_fixture(rounded=false)
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  let submits : Array[@engine.SubmitResult] = []
  ext.attach(@signal.ExtPart::new(on_submit=res => submits.push(res)))
  assert_true(ext.install())

  // Frame 1: Accepted baseline.
  assert_true(ext_frame(driver, 1_000_000UL, Accepted) is Staged(_))
  assert_false(ext.render_aborted())
  assert_eq(driver.scene().accepted_frame_id(), 1U)
  assert_eq(ext.accepted_frames(), 1)
  let (base1, sc1, caps1) = ext.last_accepted().unwrap()
  assert_true(sc1 is None)
  assert_eq(caps1, 0U)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Frame 2: Mutate paint + transform, then abort mid-render with base-packet UnsupportedFeature.
  bg.set(@nb.Color::rgb(200, 40, 40))
  tx.set(50.0)
  assert_true(ext_frame(driver, 2_000_000UL, UnsupportedFeature) is Staged(_))
  assert_true(ext.render_aborted())
  assert_true(driver.phase() is Idle)
  assert_false(driver.needs_frame())
  assert_false(driver.ext_needs_frame())
  // Zero half-committed state: Frame 1 remains authoritative in every observable field.
  assert_eq(driver.scene().accepted_frame_id(), 1U)
  assert_eq(ext.accepted_frames(), 1)
  let (base_after_abort, sc_after_abort, caps_after_abort) = ext
    .last_accepted()
    .unwrap()
  assert_true(physical_equal(base_after_abort, base1))
  assert_true(sc_after_abort is None)
  assert_eq(caps_after_abort, caps1)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Recovery: updating host_caps clears render_aborted and marks dirty so the next frame commits cleanly.
  ext.set_host_caps(@engine.host_cap_all)
  assert_false(ext.render_aborted())
  assert_true(driver.needs_frame())
  assert_true(ext_frame(driver, 3_000_000UL, Accepted) is Staged(_))
  assert_false(ext.render_aborted())
  assert_eq(driver.scene().accepted_frame_id(), 3U)
  assert_eq(ext.accepted_frames(), 2)
  assert_eq(ext.presented_rect(card).unwrap().x, (50.0 : Float))
  let (base2, _, _) = ext.last_accepted().unwrap()
  assert_false(physical_equal(base2, base1))
  assert_eq(submits, [Accepted, UnsupportedFeature, Accepted])
}

///|
test "render_aborted: Retry and retire_in_flight leave no half-committed state and next Accepted recovers" {
  let (driver, _root, card, bg, tx) = abort_test_fixture(rounded=true)
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  assert_true(ext.install())

  // Frame 1: Accepted with rounded-clip sidecar.
  assert_true(ext_frame(driver, 1_000_000UL, Accepted) is Staged(_))
  let (base1, sc1, caps1) = ext.last_accepted().unwrap()
  let sc1_bytes = sc1.unwrap()
  assert_eq(caps1, @engine.host_cap_rounded_clip)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Frame 2: Mutate and answer Retry -> frame held in flight with zero leaked state.
  bg.set(@nb.Color::rgb(40, 200, 80))
  tx.set(60.0)
  assert_true(ext_frame(driver, 2_000_000UL, Retry) is Staged(_))
  assert_true(driver.phase() is InFlight)
  assert_false(ext.render_aborted())
  assert_eq(driver.scene().accepted_frame_id(), 1U)
  assert_eq(ext.accepted_frames(), 1)
  let (base_retry, sc_retry, caps_retry) = ext.last_accepted().unwrap()
  assert_true(physical_equal(base_retry, base1))
  assert_true(physical_equal(sc_retry.unwrap(), sc1_bytes))
  assert_eq(caps_retry, caps1)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Attempting another begin_frame_ext while held returns HeldForRetry without overwriting state.
  let held = driver.begin_frame_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  assert_true(held is HeldForRetry)
  assert_eq(driver.scene().accepted_frame_id(), 1U)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Resolving the held frame as Accepted commits Frame 2 cleanly.
  driver.on_submit_result_ext(Accepted)
  assert_true(driver.phase() is Idle)
  assert_eq(driver.scene().accepted_frame_id(), 2U)
  assert_eq(ext.accepted_frames(), 2)
  assert_eq(ext.presented_rect(card).unwrap().x, (60.0 : Float))

  // Frame 3: Retry then retire_in_flight aborts the in-flight frame without committing Frame 3,
  // and the subsequent frame recovers cleanly.
  tx.set(90.0)
  assert_true(ext_frame(driver, 3_000_000UL, Retry) is Staged(_))
  assert_true(driver.phase() is InFlight)
  assert_true(driver.retire_in_flight())
  assert_true(driver.phase() is Idle)
  assert_eq(driver.scene().accepted_frame_id(), 2U)
  assert_eq(ext.accepted_frames(), 2)
  assert_eq(ext.presented_rect(card).unwrap().x, (60.0 : Float))

  assert_true(ext_frame(driver, 4_000_000UL, Accepted) is Staged(_))
  assert_eq(driver.scene().accepted_frame_id(), 4U)
  assert_eq(ext.accepted_frames(), 3)
  assert_eq(ext.presented_rect(card).unwrap().x, (90.0 : Float))
}

///|
test "render_aborted: sidecar UnsupportedFeature degrades once then base refusal aborts without half-commit" {
  let (driver, _root, card, _bg, tx) = abort_test_fixture(rounded=true)
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all)
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  assert_true(ext.install())

  // Frame 1: Accepted with rounded-clip sidecar.
  assert_true(ext_frame(driver, 1_000_000UL, Accepted) is Staged(_))
  let (base1, sc1, caps1) = ext.last_accepted().unwrap()
  let sc1_bytes = sc1.unwrap()

  // Mutate and refuse sidecar once -> strips rounded-clip cap, no abort yet, Frame 1 intact.
  tx.set(30.0)
  assert_true(ext_frame(driver, 2_000_000UL, UnsupportedFeature) is Staged(_))
  assert_false(ext.render_aborted())
  assert_eq(ext.effective_caps() & @engine.host_cap_rounded_clip, 0U)
  assert_true(driver.needs_frame())
  assert_eq(driver.scene().accepted_frame_id(), 1U)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Refuse the narrowed base-only packet -> nothing left to drop, triggers RenderAborted,
  // Frame 1 (including its sidecar) still intact.
  assert_true(ext_frame(driver, 3_000_000UL, UnsupportedFeature) is Staged(_))
  assert_true(ext.render_aborted())
  assert_false(driver.needs_frame())
  assert_eq(driver.scene().accepted_frame_id(), 1U)
  assert_eq(ext.accepted_frames(), 1)
  let (b_hold, sc_hold, caps_hold) = ext.last_accepted().unwrap()
  assert_true(physical_equal(b_hold, base1))
  assert_true(physical_equal(sc_hold.unwrap(), sc1_bytes))
  assert_eq(caps_hold, caps1)
  assert_eq(ext.presented_rect(card).unwrap().x, (0.0 : Float))

  // Recover with base-only caps -> next Accepted frame commits transform x=30 without sidecar.
  ext.set_host_caps(0U)
  assert_false(ext.render_aborted())
  assert_true(ext_frame(driver, 4_000_000UL, Accepted) is Staged(_))
  assert_false(ext.render_aborted())
  assert_eq(driver.scene().accepted_frame_id(), 4U)
  assert_eq(ext.accepted_frames(), 2)
  assert_eq(ext.presented_rect(card).unwrap().x, (30.0 : Float))
  assert_true(ext.last_accepted() is Some((_, None, 0U)))
}
