///|
fn insp_parity_frame(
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
  if out is Staged(_) {
    d.on_submit_result_ext(res)
  }
  out
}

///|
test "inspector_parity: close clears cache so reopen after new Accepted returns latest frame fresh with zero submit" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let tx = root.scope().signal((0.0 : Float))
  let card = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(40.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(59, 130, 246), },
  )
  ignore(root.append(card))
  let ext = @signal.WorkbenchExt::new(d, host_caps=@engine.host_cap_all)
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  let insp = @signal_inspector.SignalInspector::new(ext)
  assert_true(ext.install())

  // Before first accepted frame: waiting state (None), mutated/pending so stale=true.
  assert_true(insp.snapshot() is None)
  assert_eq(insp.token(), (0U, true))

  // Accept frame 1 while capture is OFF.
  assert_true(insp_parity_frame(d, 1_000_000UL, Accepted) is Staged(_))
  let f1 = d.scene().accepted_frame_id()
  assert_eq(f1, 1U)

  // First open on idle clean window: fresh snapshot with zero extra submit.
  let staged_before = d.staged_frames()
  insp.set_capture(true)
  let s1 = insp.snapshot().unwrap()
  assert_eq(d.staged_frames(), staged_before)
  assert_eq(s1.accepted_frame_id, f1)
  assert_false(s1.stale)

  // Close (clears frozen snapshot), advance to frame 2 while closed (zero capture),
  // then reopen idle -> must return frame 2 fresh, never cached frame 1!
  insp.set_capture(false)
  tx.set(40.0)
  assert_true(insp_parity_frame(d, 10_000_000UL, Accepted) is Staged(_))
  let f2 = d.scene().accepted_frame_id()
  assert_true(f2 > f1)
  let staged_f2 = d.staged_frames()
  insp.set_capture(true)
  let s2 = insp.snapshot().unwrap()
  assert_eq(d.staged_frames(), staged_f2)
  assert_eq(s2.accepted_frame_id, f2)
  assert_false(s2.stale)

  // With capture OFF and scene mutated (not yet accepted), snapshot() returns None.
  insp.set_capture(false)
  tx.set(80.0)
  assert_true(insp.token().1)
  assert_true(insp.snapshot() is None)
}

///|
test "inspector_parity: pending effect & spring-only Retry mark stale with unchanged frame id, next Accepted clears stale" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let tx = root.scope().signal((0.0 : Float))
  let card = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(40.0)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(59, 130, 246), },
  )
  ignore(root.append(card))
  let ext = @signal.WorkbenchExt::new(d, host_caps=@engine.host_cap_all)
  ext.bind_transform(card, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: tx.get(),
  })
  ignore(
    ext.set_springs(card, [
      @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy()),
    ]),
  )
  let insp = @signal_inspector.SignalInspector::new(ext)
  assert_true(ext.install())
  insp.set_capture(true)

  assert_true(insp_parity_frame(d, 1_000_000UL, Accepted) is Staged(_))
  let f1 = d.scene().accepted_frame_id()
  assert_eq(insp.token(), (f1, false))

  // Unflushed signal write (pending_effects > 0) marks token & snapshot stale immediately.
  tx.set(50.0)
  assert_true(d.graph().pending_effects() > 0)
  assert_eq(insp.token(), (f1, true))
  let s_pending = insp.snapshot().unwrap()
  assert_eq(s_pending.accepted_frame_id, f1)
  assert_true(s_pending.stale)

  // Accept frame 2 (spring now active).
  assert_true(insp_parity_frame(d, 9_000_000UL, Accepted) is Staged(_))
  let f2 = d.scene().accepted_frame_id()
  assert_true(f2 > f1)
  assert_eq(insp.token(), (f2, false))
  assert_true(d.scene().has_active_springs())

  // Pure spring-only Retry (no signal/layout change) marks frozen snapshot stale with same frame id.
  assert_true(insp_parity_frame(d, 25_000_000UL, Retry) is Staged(_))
  assert_eq(insp.token(), (f2, true))
  let s_retry = insp.snapshot().unwrap()
  assert_eq(s_retry.accepted_frame_id, f2)
  assert_true(s_retry.stale)

  // Resolving held packet as Accepted freezes new frame and clears stale.
  d.on_submit_result_ext(Accepted)
  let f3 = d.scene().accepted_frame_id()
  assert_true(f3 > f2)
  assert_eq(insp.token(), (f3, false))
  let s_fresh = insp.snapshot().unwrap()
  assert_eq(s_fresh.accepted_frame_id, f3)
  assert_false(s_fresh.stale)
}

///|
test "inspector_parity: defensive copy isolates cache, sidecar flags captured, and teardown clears state" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let icon_port = @engine.DeterministicIconPort::new()
  let surf_port = @engine.MockSurfacePort::new()
  let sref = surf_port.create(60, 40)
  let ext = @signal.WorkbenchExt::new(
    d,
    host_caps=@engine.host_cap_all,
    icon_port~,
  )
  let rbox = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    10UL,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(60.0)),
      overflow: Clip,
    },
    paint={
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 41, 59),
      radius: @nb.Corners::all(12.0),
    },
  )
  ignore(d.scene().set_control_flags(rbox.id(), @engine.ctrl_clip_rounded))
  let icon_box = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    11UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
  )
  ext.bind_icon(icon_box, () => {
    Some((SfSymbol("sparkles", 16.0, 1), @nb.Color::rgb(250, 204, 21)))
  })
  let surf_box = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    12UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60.0)).with_h(Pt(40.0)),
  )
  ext.bind_surface(surf_box, () => {
    Some({ surface: sref, fit: TopLeft1to1, straight_alpha: false, })
  })
  ignore(rbox.append(icon_box))
  ignore(rbox.append(surf_box))
  ignore(root.append(rbox))

  let insp = @signal_inspector.SignalInspector::new(ext)
  assert_true(ext.install())
  insp.set_capture(true)
  assert_true(insp_parity_frame(d, 1_000_000UL, Accepted) is Staged(_))

  let snap = insp.snapshot().unwrap()
  assert_eq(snap.negotiated_caps, @engine.host_cap_all)
  assert_eq(snap.audit_hard_count, 0)
  assert_true(snap.rclip_floats.length() > 0)
  assert_true(snap.nodes.iter().any(n => n.rounded_clip))
  assert_true(snap.nodes.iter().any(n => n.has_icon))
  assert_true(snap.nodes.iter().any(n => n.has_surface))

  // Defensive copy: mutating caller's arrays must NOT corrupt the frozen cache.
  let orig_nodes = snap.nodes.length()
  let orig_rclips = snap.rclip_floats.length()
  snap.nodes.clear()
  snap.rclip_floats.clear()
  let snap_again = insp.snapshot().unwrap()
  assert_eq(snap_again.nodes.length(), orig_nodes)
  assert_eq(snap_again.rclip_floats.length(), orig_rclips)

  // Hook teardown turns capture off and clears frozen state.
  assert_true(d.set_frame_ext(None))
  assert_false(insp.is_capturing())
}
