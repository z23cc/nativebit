///|
test "inspector history: browse accepted frames, resume live and open Trace without focus" {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d.mount_root(1UL).unwrap()
  let target = @signal.NodeHandle::box(
    root.scope(),
    d.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
  )
  assert_true(root.append(target))
  assert_true(d.on_action(target, () => ()))
  let trace = @signal.InputTrace::new(d)
  assert_true(trace.attach())
  let ext = @signal.WorkbenchExt::new(d)
  let inspector = @signal_inspector.SignalInspector::new(ext)
  inspector.set_capture(true)
  assert_true(ext.install())
  let shaper = @engine.DeterministicMetricsShaper::new()
  let capture = fn(width : Float) -> UInt32 raise {
    assert_true(
      d.frame_ext(shaper, viewport_w=width, viewport_h=200.0)
      is Staged(Accepted),
    )
    d.scene().accepted_frame_id()
  }
  let record_click = (seq : UInt32) => {
    d.push_pointer(10.0, 10.0, Down, seq_id=seq)
    d.push_pointer(10.0, 10.0, Up, seq_id=seq)
  }
  let first = capture(300.0)
  record_click(1U)
  let second = capture(310.0)
  record_click(2U)
  let recent = trace.events().last().unwrap()
  assert_eq(recent.accepted_frame, second)
  assert_true(recent.target == Some(target.id()))
  let panel = InspectorPanel::load(
    platform="headless",
    snapshot=inspector.snapshot(),
    source=inspector,
  )
  assert_true(wb_mount_host(panel.host()) is Ok(_))
  let pd = panel.driver()
  let scene = pd.scene()
  let panel_shaper = @engine.DeterministicMetricsShaper::new()
  let mut now = 0UL
  let flush = () => {
    now += 1_000_000UL
    wb_ext_frame(
      panel.host(),
      panel_shaper,
      now,
      (_, _) => Accepted,
      width_pt=420.0,
      height_pt=620.0,
    )
  }
  let click = fn(r : @nb.Rect) -> Unit raise {
    let (x, y) = (r.x + r.w / 2.0, r.y + r.h / 2.0)
    pd.push_pointer(x, y, Down, now_ns=now + 1UL, seq_id=1U)
    pd.push_pointer(x, y, Up, now_ns=now + 2UL, seq_id=1U)
    assert_true(flush() is Some(Accepted))
    assert_false(scene.focused_id().is_present())
  }
  let button = fn(key : String) -> Unit raise {
    guard scene.abs_rect(scene.find_unique_by_key(wb_key(key))) is Some(rect) else {
      fail("missing inspector button \{key}")
    }
    click(rect)
  }
  let shown = () => panel.shown().unwrap().accepted_frame_id
  let has_text = (text : String) => {
    scene.collect_ax_scene_nodes().iter().any(n => n.text == text)
  }
  let check_page = fn(expected : Int32) -> Unit raise {
    assert_eq(panel.active_tab(), expected)
    // Input-hidden pages still participate in layout and paint.
    let mounted = []
    let pages = [0x54524545UL, 0x50524F50UL, 0x50455246UL, 0x54524143UL]
    for i, salt in pages {
      let key = @widgets.part_key(wb_inspector_panel_key, salt)
      if scene.find_by_key(key).is_present() {
        mounted.push(i)
      }
    }
    assert_eq(mounted, [expected])
  }
  assert_true(flush() is Some(Accepted))
  check_page(0)
  assert_eq(shown(), second)
  button("inspector-previous")
  assert_eq(shown(), first)
  let third = capture(320.0)
  panel.show(inspector.snapshot())
  ignore(flush())
  assert_eq(shown(), first)
  button("inspector-next")
  assert_eq(shown(), second)
  button("inspector-live")
  assert_eq(shown(), third)
  let fourth = capture(330.0)
  panel.show(inspector.snapshot())
  panel.show_trace(trace.events())
  assert_true(flush() is Some(Accepted))
  assert_eq(shown(), fourth)
  click(panel.tab_rect(1).unwrap())
  check_page(1)
  assert_true(has_text("StableId"))
  click(panel.tab_rect(2).unwrap())
  check_page(2)
  assert_true(has_text("Accepted Frame"))
  click(panel.tab_rect(3).unwrap())
  check_page(3)
  assert_eq(d.scene().accepted_frame_id(), fourth)

  let open_recent = fn() -> Unit raise {
    let key = @widgets.part_key(wb_inspector_panel_key, 0x494E5054UL)
    let list = scene.abs_rect(scene.find_unique_by_key(key)).unwrap()
    click({
      ..list,
      h: Float::from_double(@widgets.Metrics::regular().row_h_pt),
    })
  }
  open_recent()
  check_page(1)
  assert_eq(shown(), second)
  let id = target.id()
  assert_true(has_text("idx=\{id.idx} gen=\{id.gen}"))
  assert_eq(d.scene().accepted_frame_id(), fourth)

  // Evict the event's frame while its target still exists in the live scene.
  button("inspector-live")
  for i in 0..<8 {
    ignore(capture(340.0 + Float::from_int(i)))
  }
  let latest = d.scene().accepted_frame_id()
  assert_true(inspector.frame(second) is None)
  panel.show(inspector.snapshot())
  assert_true(flush() is Some(Accepted))
  click(panel.tab_rect(3).unwrap())
  open_recent()
  check_page(3)
  let expired = "Frame #\{second} is no longer available"
  assert_true(has_text(expired))
  assert_eq(shown(), latest)
  click(panel.tab_rect(0).unwrap())
  check_page(0)
  assert_false(has_text("StableId"))
  assert_false(has_text("Accepted Frame"))
  assert_false(has_text(expired))
  assert_eq(shown(), latest)
  assert_eq(d.scene().accepted_frame_id(), latest)
}
