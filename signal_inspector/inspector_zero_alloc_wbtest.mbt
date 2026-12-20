///|
/// Regression tests for Inspector zero-allocation / zero-copy when capture is off
/// ("关闭 Inspector 时零分配零复制"), plus clean idle snapshot without extra submit.

///|
fn zero_alloc_fixture() -> (
  @signal.SceneDriver,
  @signal.WorkbenchExt,
  SignalInspector,
  @signal.Signal[@nb.Color],
) {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let sc = root.scope()
  let bg = sc.signal(@nb.Color::rgb(10, 20, 30))
  let card = @signal.NodeHandle::box(sc, d.scene(), 2UL, layout={
    ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(60.0)),
    overflow: Clip,
  })
  card.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: bg.get(),
      radius: @nb.Corners::all(10.0),
    })
  })
  ignore(d.scene().set_control_flags(card.id(), @engine.ctrl_clip_rounded))
  ignore(root.append(card))
  let ext = @signal.WorkbenchExt::new(d, host_caps=@engine.host_cap_all)
  let insp = SignalInspector::new(ext)
  (d, ext, insp, bg)
}

///|
fn zero_alloc_stage(
  d : @signal.SceneDriver,
  t : UInt64,
) -> (FixedArray[Byte], FixedArray[Byte]) raise {
  d.set_frame_time_ns(t)
  let out = d.begin_frame_ext(
    300.0,
    200.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  assert_true(out is Staged(_))
  let staged = d.staged_ext_packet().unwrap()
  (staged.base, staged.sidecar.unwrap())
}

///|
test "inspector_zero_alloc: capture off never freezes snapshots and shares staged base+sidecar by reference" {
  let (d, ext, insp, bg) = zero_alloc_fixture()
  assert_true(ext.install())
  assert_false(insp.is_capturing())
  assert_true(insp.frozen is None)
  assert_true(ext.last_accepted() is None)

  // Accept 3 frames with capture off: never freezes an InspectorSnapshot, and WorkbenchExt
  // retains the exact staged `(base, sidecar)` byte arrays by reference (zero copy).
  let colors = [
    @nb.Color::rgb(10, 20, 30),
    @nb.Color::rgb(40, 80, 120),
    @nb.Color::rgb(200, 60, 40),
  ]
  for i = 0; i < colors.length(); i = i + 1 {
    if i > 0 {
      bg.set(colors[i])
    }
    let (staged_base, staged_sc) = zero_alloc_stage(
      d,
      (i + 1).to_uint64() * 1_000_000UL,
    )
    d.on_submit_result_ext(Accepted)
    assert_true(insp.frozen is None)
    let (acc_base, acc_sc, acc_caps) = ext.last_accepted().unwrap()
    assert_true(physical_equal(acc_base, staged_base))
    assert_true(physical_equal(acc_sc.unwrap(), staged_sc))
    assert_eq(acc_caps, @engine.host_cap_rounded_clip)
  }

  // Blackbox proof that nothing was frozen during those Accepted frames: mutating the scene
  // makes the window dirty, so `snapshot()` returns None (unlike a captured frozen snapshot).
  bg.set(@nb.Color::rgb(255, 255, 255))
  assert_true(insp.snapshot() is None)
  assert_true(insp.frozen is None)
}

///|
test "inspector_zero_alloc: turning capture on from clean idle gives snapshot with zero extra submit and off clears cache" {
  let (d, ext, insp, bg) = zero_alloc_fixture()
  assert_true(ext.install())

  // Accept Frame 1 while capture is off.
  let (staged_b1, staged_sc1) = zero_alloc_stage(d, 1_000_000UL)
  d.on_submit_result_ext(Accepted)
  let f1 = d.scene().accepted_frame_id()
  assert_true(insp.frozen is None)
  let (acc_b1, acc_sc1, _) = ext.last_accepted().unwrap()
  assert_true(physical_equal(acc_b1, staged_b1))
  assert_true(physical_equal(acc_sc1.unwrap(), staged_sc1))

  // On-demand read while capture is off does not retain a frozen cache and submits no frame.
  let staged_before_peek = d.staged_frames()
  let peek = insp.snapshot().unwrap()
  assert_eq(d.staged_frames(), staged_before_peek)
  assert_eq(peek.accepted_frame_id, f1)
  assert_false(peek.stale)
  assert_true(insp.frozen is None)

  // Turning capture on from a clean idle state yields a fresh snapshot with zero extra submit.
  let staged_before_open = d.staged_frames()
  insp.set_capture(true)
  assert_true(insp.is_capturing())
  assert_true(insp.frozen is None)
  let snap1 = insp.snapshot().unwrap()
  assert_eq(d.staged_frames(), staged_before_open)
  assert_eq(snap1.accepted_frame_id, f1)
  assert_false(snap1.stale)
  assert_true(snap1.node_count >= 2)
  assert_true(insp.frozen is Some(_))

  // Turning capture back off immediately drops the frozen snapshot; subsequent Accepted frames
  // return to zero-freeze, zero-copy behavior.
  insp.set_capture(false)
  assert_false(insp.is_capturing())
  assert_true(insp.frozen is None)

  bg.set(@nb.Color::rgb(12, 180, 90))
  let (staged_b2, staged_sc2) = zero_alloc_stage(d, 2_000_000UL)
  d.on_submit_result_ext(Accepted)
  let f2 = d.scene().accepted_frame_id()
  assert_true(f2 > f1)
  assert_true(insp.frozen is None)
  let (acc_b2, acc_sc2, _) = ext.last_accepted().unwrap()
  assert_true(physical_equal(acc_b2, staged_b2))
  assert_true(physical_equal(acc_sc2.unwrap(), staged_sc2))

  // Re-enabling capture on clean idle Frame 2 materializes Frame 2 with zero extra submit.
  let staged_before_reopen = d.staged_frames()
  insp.set_capture(true)
  let snap2 = insp.snapshot().unwrap()
  assert_eq(d.staged_frames(), staged_before_reopen)
  assert_eq(snap2.accepted_frame_id, f2)
  assert_false(snap2.stale)
  assert_true(insp.frozen is Some(_))
}
