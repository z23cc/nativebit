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
/// One extended frame answered `res`; a held resend is answered too.
fn ext_step_frame(
  d : @signal.SceneDriver,
  t : UInt64,
  res : @engine.SubmitResult,
) -> @signal.FrameOutcome {
  d.set_frame_time_ns(t)
  let out = d.begin_frame_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is (Staged(_) | HeldForRetry) {
    d.on_submit_result_ext(res)
  }
  out
}

///|
test "an extended step reports an aborted render, errors, owed frames and a settled surface" {
  let (d, _, ext) = ext_session(0U)
  assert_true(ext_step_frame(d, 1_000UL, Accepted) is Staged(_))
  assert_false(ext.render_aborted())
  assert_eq(ext_step_code(0, ext, d, false), 0)
  assert_eq(ext_step_code(1, ext, d, false), 1)
  assert_eq(ext_step_code(0, ext, d, true), 1)
  assert_eq(ext_step_code(-2, ext, d, false), -2)
  // A base packet refused with no capability left to drop ends rendering.
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(ext_step_frame(d, 2_000UL, UnsupportedFeature) is Staged(_))
  assert_true(ext.render_aborted())
  assert_eq(ext_step_code(0, ext, d, false), EXT_STEP_RENDER_ABORTED)
  assert_eq(ext_step_code(1, ext, d, true), EXT_STEP_RENDER_ABORTED)
  // An error of the plain step still wins.
  assert_eq(ext_step_code(-3, ext, d, false), -3)
}

///|
test "a surface that moved while a frame was in flight is polled once it settles" {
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
  assert_true(ext_step_frame(d, 3_000UL, Retry) is Staged(_))
  // In flight: the poll before the step and a settled poll both wait.
  assert_true(port.publish(sref))
  assert_false(ext.poll_surfaces(port))
  assert_false(ext_settled_poll(ext, d, port))
  assert_true(ext_step_frame(d, 4_000UL, Accepted) is HeldForRetry)
  // Settled: the step owes the page one more frame for the moved surface.
  let repoll = ext_settled_poll(ext, d, port)
  assert_true(repoll)
  assert_eq(ext_step_code(0, ext, d, repoll), 1)
  assert_true(d.needs_frame())
}

///|
test "disposing an extended session retires its frame, drops its input and tears the extension down" {
  let (d, _, ext) = ext_session(@engine.host_cap_all)
  assert_true(ext_step_frame(d, 1_000UL, Accepted) is Staged(_))
  assert_true(ext.last_accepted() is Some(_))
  d.scene().mark_dirty(@engine.dirty_paint)
  assert_true(ext_step_frame(d, 2_000UL, Retry) is Staged(_))
  assert_true(d.phase() is InFlight)
  d.push_pointer(10.0, 10.0, Down, now_ns=3_000UL, seq_id=1U)
  ext_session_teardown(d)
  assert_false(d.phase() is InFlight)
  assert_true(d.frame_ext_hook() is None)
  assert_true(ext.last_accepted() is None)
  assert_eq(d.discard_pending_input(), 0)
  assert_false(d.needs_frame() && d.ext_needs_frame())
}
