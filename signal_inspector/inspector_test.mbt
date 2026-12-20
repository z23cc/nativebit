///|
fn insp_frame(d : @signal.SceneDriver, res : @engine.SubmitResult) -> Bool {
  let out = d.begin_frame_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    d.on_submit_result_ext(res)
    true
  } else {
    false
  }
}

///|
test "inspector: idle first open needs no submit, capture freezes, edits mark stale" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let color = root.scope().signal(@nb.Color::rgb(10, 20, 30))
  let card = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
  )
  card.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: color.get(), })
  })
  ignore(root.append(card))
  let ext = @signal.WorkbenchExt::new(d)
  let insp = @signal_inspector.SignalInspector::new(ext)
  assert_true(ext.install())
  assert_true(insp.snapshot() is None)
  assert_true(insp_frame(d, Accepted))
  // Closed Inspector, clean idle window: a snapshot without another submit.
  let staged = d.staged_frames()
  let snap = insp.snapshot().unwrap()
  assert_eq(d.staged_frames(), staged)
  assert_false(snap.stale)
  assert_true(snap.node_count >= 2)
  assert_eq(snap.accepted_frame_id, d.scene().accepted_frame_id())
  // A change makes the last frame stale; there is no snapshot of a dirty
  // window that was never captured.
  insp.set_capture(true)
  color.set(@nb.Color::rgb(200, 0, 0))
  assert_true(insp.token().1)
  assert_true(insp_frame(d, Accepted))
  let fresh = insp.snapshot().unwrap()
  assert_false(fresh.stale)
  assert_true(fresh.accepted_frame_id > snap.accepted_frame_id)
  // A refusal keeps the frozen frame and marks it stale.
  color.set(@nb.Color::rgb(0, 200, 0))
  assert_true(insp_frame(d, Retry))
  let after_retry = insp.snapshot().unwrap()
  assert_true(after_retry.stale)
  assert_eq(after_retry.accepted_frame_id, fresh.accepted_frame_id)
  insp.set_capture(false)
  assert_false(insp.is_capturing())
}

///|
test "inspector: a host_caps change since the accepted frame is stale and audits against the accepted caps" {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=200.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let icon_port = @engine.DeterministicIconPort::new()
  let ext = @signal.WorkbenchExt::new(
    d,
    host_caps=@engine.host_cap_all,
    icon_port~,
  )
  let icon_box = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    11UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(16.0)).with_h(Pt(16.0)),
  )
  ext.bind_icon(icon_box, () => {
    Some((SfSymbol("star.fill", 16.0, 1), @nb.Color::rgb(255, 255, 255)))
  })
  ignore(root.append(icon_box))
  let insp = @signal_inspector.SignalInspector::new(ext)
  insp.set_capture(true)
  assert_true(ext.install())
  assert_true(insp_frame(d, Accepted))
  assert_false(insp.token().1)
  ext.set_host_caps(0U)
  assert_true(insp.token().1)
  let snap = insp.snapshot().unwrap()
  assert_true(snap.stale)
  assert_eq(snap.audit_hard_count, 0)
  // Closed and changed: no snapshot of a frame the host would now refuse.
  insp.set_capture(false)
  assert_true(insp.snapshot() is None)
}
