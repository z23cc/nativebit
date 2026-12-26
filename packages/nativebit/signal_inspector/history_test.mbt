///|
fn history_fixture(
  count~ : Int32 = 1,
) -> (
  @signal.SceneDriver,
  @signal_inspector.SignalInspector,
  @signal.Signal[Float],
) raise {
  let d = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = d.mount_root(1UL).unwrap()
  let height = root.scope().signal((0.0 : Float))
  // Each focusable box contributes one geometry warning at zero height.
  for i in 0..<count {
    let box = @signal.NodeHandle::box(
      root.scope(),
      d.scene(),
      i.to_uint64() + 2UL,
    )
    box.bind_layout(() => {
      @engine.LayoutStyle::default().with_w(Pt(2.0)).with_h(Pt(height.get()))
    })
    box.bind_control_flags(() => @engine.ctrl_focusable)
    assert_true(root.append(box))
  }
  let ext = @signal.WorkbenchExt::new(d)
  let insp = @signal_inspector.SignalInspector::new(ext)
  assert_true(ext.install())
  (d, insp, height)
}

///|
fn history_box(
  snapshot : @engine.InspectorSnapshot,
) -> @engine.InspectorNode raise {
  guard snapshot.nodes.filter(node => node.key == 2UL) is [box] else {
    fail("expected one focusable box with key 2")
  }
  box
}

///|
test "history: clean on-demand capture records once, disable and teardown release it" {
  let (d, insp, _) = history_fixture()
  assert_false(insp.is_capturing())
  assert_true(insp_frame(d, Accepted))
  let id = d.scene().accepted_frame_id()
  assert_eq(insp.snapshot().unwrap().accepted_frame_id, id)
  assert_true(insp.frames().is_empty())
  assert_true(insp.frame(id) is None)
  assert_true(insp.issues(id).is_empty())
  let staged = d.staged_frames()
  insp.set_capture(true)
  assert_eq(insp.snapshot().unwrap().accepted_frame_id, id)
  insp.set_capture(true)
  ignore(insp.snapshot())
  assert_eq(d.staged_frames(), staged)
  assert_eq(insp.frames(), [id])
  assert_eq(insp.issues(id).length(), 1)
  insp.set_capture(false)
  assert_true(insp.frames().is_empty())
  assert_true(insp.frame(id) is None)
  assert_true(insp.issues(id).is_empty())
  insp.set_capture(true)
  ignore(insp.snapshot())
  assert_eq(insp.frames(), [id])
  assert_true(d.set_frame_ext(None))
  assert_false(insp.is_capturing())
  assert_true(insp.frames().is_empty())
  assert_true(insp.frame(id) is None)
  assert_true(insp.issues(id).is_empty())
}

///|
test "history: Retry and NeedFull preserve the original accepted snapshot and issues" {
  let (d, insp, height) = history_fixture()
  insp.set_capture(true)
  assert_true(insp_frame(d, Accepted))
  let first = d.scene().accepted_frame_id()
  height.set(10.0)
  assert_true(insp_frame(d, Retry))
  assert_eq(insp.frames(), [first])
  assert_true(insp.snapshot().unwrap().stale)
  assert_false(insp.frame(first).unwrap().stale)
  assert_true(insp_frame(d, NeedFull))
  assert_eq(insp.frames(), [first])
  assert_true(insp_frame(d, Accepted))
  let second = d.scene().accepted_frame_id()
  assert_true(second > first)
  assert_eq(insp.frames(), [first, second])
  let old = insp.frame(first).unwrap()
  assert_eq(old.accepted_frame_id, first)
  let before = history_box(old)
  let after = history_box(insp.frame(second).unwrap())
  assert_eq(before.id, after.id)
  assert_eq(before.layout_rect.h, 0.0)
  assert_eq(after.layout_rect.h, 10.0)
  let issues = insp.issues(first)
  assert_eq(issues.length(), 1)
  assert_true(issues[0].check is InteractiveGeometry)
  assert_eq(issues[0].node, Some(before.id))
  assert_true(insp.issues(second).is_empty())
  insp.frames().clear()
  old.nodes.clear()
  old.rclip_floats.push(1.0)
  issues.clear()
  assert_eq(insp.frames(), [first, second])
  let again = insp.frame(first).unwrap()
  assert_eq(again.nodes.length(), again.node_count)
  assert_true(again.rclip_floats.is_empty())
  assert_eq(insp.issues(first).length(), 1)
}

///|
test "history: only the latest eight accepted frames remain in capture order" {
  let (d, insp, height) = history_fixture()
  insp.set_capture(true)
  let ids = []
  for i in 0..<10 {
    height.set(Float::from_int(i))
    assert_true(insp_frame(d, Accepted))
    ids.push(d.scene().accepted_frame_id())
  }
  assert_eq(insp.frames(), [ for i in 2..<10 => ids[i] ])
  assert_true(insp.frame(ids[0]) is None)
  assert_true(insp.issues(ids[0]).is_empty())
  assert_true(insp.frame(ids[1]) is None)
  for i in 2..<10 {
    let snap = insp.frame(ids[i]).unwrap()
    assert_eq(snap.accepted_frame_id, ids[i])
    assert_eq(history_box(snap).layout_rect.h, Float::from_int(i))
  }
}

///|
test "history: issue details stop at 64 without truncating snapshot counts" {
  let (d, insp, _) = history_fixture(count=65)
  insp.set_capture(true)
  assert_true(insp_frame(d, Accepted))
  let id = d.scene().accepted_frame_id()
  assert_eq(insp.frame(id).unwrap().audit_warn_count, 65)
  assert_eq(insp.issues(id).length(), 64)
}
