///|
/// A driver with a card and a `WorkbenchExt` installed at `caps`.
fn ext_session(
  caps : UInt32,
) -> (@signal.SceneDriver, @signal.NodeHandle, @signal.WorkbenchExt) {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let card = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
  )
  ignore(root.append(card))
  let ext = @signal.WorkbenchExt::new(d, host_caps=caps)
  assert_true(ext.install()) catch {
    _ => abort("ext install")
  }
  (d, card, ext)
}

///|
/// Drive one extended frame with the given window answer.
fn ext_step_frame(
  d : @signal.SceneDriver,
  t : UInt64,
  res : @engine.SubmitResult,
) -> @signal.FrameOutcome {
  d.set_frame_time_ns(t)
  d.frame_ext(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=300.0,
    viewport_h=200.0,
    submit=_ => res,
  )
}

///|
test "an extended step reports an aborted render, errors, owed frames and a settled surface" {
  let (d, _, ext) = ext_session(0U)
  assert_true(ext_step_frame(d, 1_000UL, Accepted) is Staged(_))
  assert_false(ext.render_aborted())
  assert_eq(ext_step_code(0, ext, d), 0)
  assert_eq(ext_step_code(1, ext, d), 1)
  assert_eq(ext_step_code(-2, ext, d), -2)
  // A base packet refused with no capability left to drop ends rendering.
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(ext_step_frame(d, 2_000UL, UnsupportedFeature) is Staged(_))
  assert_true(ext.render_aborted())
  assert_eq(ext_step_code(0, ext, d), EXT_STEP_RENDER_ABORTED)
  assert_eq(ext_step_code(1, ext, d), EXT_STEP_RENDER_ABORTED)
  // An error of the plain step still wins.
  assert_eq(ext_step_code(-3, ext, d), -3)
}

///|
test "a surface published during submit is polled before staging the next frame" {
  let port = @engine.MockSurfacePort::new()
  let sref = port.create(100, 60)
  let (d, card, ext) = ext_session(@engine.host_cap_all)
  ext.bind_surface(card, () => {
    Some({ surface: sref, fit: TopLeft1to1, straight_alpha: false, })
  })
  assert_true(ext_step_frame(d, 1_000UL, Accepted) is Staged(_))
  assert_true(ext.poll_surfaces(port))
  assert_true(ext_step_frame(d, 2_000UL, Accepted) is Staged(_))
  d.scene().mark_dirty(@engine.dirty_paint)
  let mut published = false
  d.set_frame_time_ns(3_000UL)
  assert_true(
    d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
      published = port.publish(sref)
      Retry
    })
    is Staged(Retry),
  )
  assert_true(published)
  assert_true(ext.poll_surfaces(port))
  assert_true(d.needs_frame())
  assert_true(ext_step_frame(d, 4_000UL, Accepted) is Staged(Accepted))
  assert_false(ext.poll_surfaces(port))
  assert_eq(ext_step_code(0, ext, d), 0)
}

///|
test "disposing an extended session after Retry drops input and tears the extension down" {
  let (d, _, ext) = ext_session(@engine.host_cap_all)
  assert_true(ext_step_frame(d, 1_000UL, Accepted) is Staged(_))
  assert_true(ext.last_accepted() is Some(_))
  d.scene().mark_dirty(@engine.dirty_paint)
  let mut queued = 0
  let mut late = 0
  d.set_frame_time_ns(2_000UL)
  assert_true(
    d.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
      d.push_app_input(d.root_scope(), () => ext_session_teardown(d)) |> ignore
      d.push_pointer(10.0, 10.0, Down, now_ns=3_000UL, seq_id=1U)
      d.push_app_input(d.root_scope(), () => late += 1) |> ignore
      queued = d.pending_input()
      Retry
    })
    is Staged(Retry),
  )
  assert_eq(queued, 3)
  assert_false(d.is_in_frame())
  assert_true(d.frame_ext_hook() is None)
  assert_true(ext.last_accepted() is None)
  assert_eq(late, 0)
  assert_false(d.needs_frame() && d.ext_needs_frame())
}
