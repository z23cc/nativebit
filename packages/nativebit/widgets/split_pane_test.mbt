///|
fn p60_split_update(
  model : @widgets.SplitPaneModel,
  event : @widgets.SplitPaneEvent,
) -> (@widgets.SplitPaneModel, @widgets.SplitPaneOutcome) {
  @widgets.split_pane_update(
    model,
    event,
    min_pt=40.0,
    max_pt=160.0,
    step_pt=5.0,
    page_pt=30.0,
  )
}

///|
test "split keyboard steps, pages, clamps, and jumps to both edges" {
  let mut model = @widgets.SplitPaneModel::new(100.0)
  let cases : Array[(@widgets.SplitPaneEvent, Float)] = [
    (Step(-2), 90.0),
    (Page(2), 150.0),
    (Page(1), 160.0),
    (Edge(false), 40.0),
    (Edge(true), 160.0),
  ]
  for (event, expected) in cases {
    let (next, outcome) = p60_split_update(model, event)
    assert_eq(next, @widgets.SplitPaneModel::new(expected))
    assert_eq(outcome, Committed(expected))
    model = next
  }
  assert_eq(p60_split_update(model, Step(1)), (model, Idle))
}

///|
test "split sanitizes NaN and treats inverted bounds as a single size" {
  let nan = Float::from_double(0.0 / 0.0)
  let (started, outcome) = p60_split_update(
    @widgets.SplitPaneModel::new(nan),
    DragStart,
  )
  assert_eq(started, { size_pt: 40.0, drag_origin_pt: Some(40.0), })
  assert_true(outcome is Changed(40.0))
  let (model, outcome) = @widgets.split_pane_update(
    @widgets.SplitPaneModel::new(100.0),
    Edge(true),
    min_pt=40.0,
    max_pt=20.0,
  )
  assert_eq(model, @widgets.SplitPaneModel::new(40.0))
  assert_true(outcome is Committed(40.0))
}

///|
test "split drag uses the starting size, reports live changes, and commits on release" {
  let (started, outcome) = p60_split_update(
    @widgets.SplitPaneModel::new(100.0),
    DragStart,
  )
  assert_eq(started.drag_origin_pt, Some(100.0))
  assert_true(outcome is Idle)
  let (moved, outcome) = p60_split_update(started, DragMove(90.0))
  assert_eq(moved.size_pt, 160.0)
  assert_true(outcome is Changed(160.0))
  assert_eq(p60_split_update(moved, DragMove(100.0)), (moved, Idle))
  let (moved, outcome) = p60_split_update(moved, DragMove(-80.0))
  assert_eq(moved.size_pt, 40.0)
  assert_true(outcome is Changed(40.0))
  let (settled, outcome) = p60_split_update(moved, DragEnd(-80.0))
  assert_eq(settled, @widgets.SplitPaneModel::new(40.0))
  assert_true(outcome is Committed(40.0))
}

///|
test "split ignores keyboard during drag and rejects stale events after reverting" {
  let initial = @widgets.SplitPaneModel::new(100.0)
  let (started, _) = p60_split_update(initial, DragStart)
  assert_eq(p60_split_update(started, DragCancel), (initial, Idle))
  let (moved, _) = p60_split_update(started, DragMove(20.0))
  let keys : Array[@widgets.SplitPaneEvent] = [Step(1), Page(-1), Edge(false)]
  for event in keys {
    assert_eq(p60_split_update(moved, event), (moved, Idle))
  }
  let (reverted, outcome) = p60_split_update(moved, DragCancel)
  assert_eq(reverted, initial)
  assert_true(outcome is Changed(100.0))
  let stale : Array[@widgets.SplitPaneEvent] = [
    DragMove(40.0),
    DragEnd(40.0),
    DragCancel,
  ]
  for event in stale {
    assert_eq(p60_split_update(reverted, event), (initial, Idle))
  }
}

///|
fn make_split(
  f : Fx,
  size : @signal.Signal[Float],
  commits : Ref[Array[Float]],
  haptics~ : Bool = false,
  enabled~ : () -> Bool = () => true,
) -> @widgets.SplitPane {
  let pane = f.ui.split_pane(
    f.scope,
    f.root,
    30UL,
    () => size.get(),
    v => size.set(v),
    on_commit=v => commits.val.push(v),
    min_pt=40.0,
    max_pt=160.0,
    step_pt=5.0,
    page_pt=30.0,
    label="Resize sidebar",
    haptics~,
    enabled~,
  )
  pane.start.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(size.get())).with_h(Pt(40.0)),
    flex_shrink: 0.0,
  })
  pane
}

///|
test "split divider is a focusable slider and resizes from the keyboard" {
  let f = fx()
  let size = f.scope.signal((100.0 : Float))
  let commits = Ref([])
  let pane = make_split(f, size, commits)
  f.frame()
  let rec = f.ax_of(pane.divider)
  assert_eq(rec.role, 28U)
  assert_eq(
    (rec.label, rec.value, rec.row_index),
    ("Resize sidebar", "100 pt", 5000),
  )
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(pane.divider))
  let cases : Array[(UInt32, Float)] = [
    (@engine.vk_left, 95.0),
    (@engine.vk_right, 100.0),
    (@engine.vk_page_up, 130.0),
    (@engine.vk_page_up, 160.0),
    (@engine.vk_page_down, 130.0),
    (@engine.vk_home, 40.0),
    (@engine.vk_end, 160.0),
  ]
  for c in cases {
    assert_eq(f.press(c.0), L3)
    assert_eq(size.get(), c.1)
  }
  assert_eq(f.ax_of(pane.divider).value, "160 pt")
  assert_eq(commits.val.length(), 7)
}

///|
test "split divider drag resizes by the pointer delta, lays the panes out and commits an outside release" {
  let f = fx()
  let size = f.scope.signal((100.0 : Float))
  let commits = Ref([])
  let pulses = []
  f.driver.set_haptic_output(p => {
    pulses.push(p)
    true
  })
  let pane = make_split(f, size, commits, haptics=true)
  f.frame()
  let r = f.scene().abs_rect(pane.divider.id()).unwrap()
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  f.driver.push_pointer(x, y, Down)
  assert_true(f.is_focused(pane.divider))
  assert_eq(size.get(), 100.0)
  f.driver.push_pointer(x + 30.0, y + 80.0, Move)
  assert_eq(size.get(), 130.0)
  f.frame()
  let start_w = f.scene().abs_rect(pane.start.id()).unwrap().w
  assert_eq(start_w, 130.0)
  let end_x = f.scene().abs_rect(pane.end.id()).unwrap().x
  assert_eq(end_x, r.x + 30.0 + r.w)
  assert_eq(commits.val.length(), 0)
  f.driver.push_pointer(x + 500.0, y, Up)
  assert_true(pulses == [Alignment])
  assert_eq(size.get(), 160.0)
  assert_true(commits.val == [160.0])
}

///|
test "split Escape reverts a drag, also when Down, Escape and Up share a batch" {
  let f = fx()
  let size = f.scope.signal((100.0 : Float))
  let commits = Ref([])
  let pane = make_split(f, size, commits)
  f.frame()
  let r = f.scene().abs_rect(pane.divider.id()).unwrap()
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  f.driver.push_pointer(x, y, Down)
  f.driver.push_pointer(x + 20.0, y, Move)
  assert_eq(size.get(), 120.0)
  assert_eq(f.press(@engine.vk_escape), L1)
  assert_eq(size.get(), 100.0)
  f.driver.push_pointer(x + 40.0, y, Up)
  assert_eq(size.get(), 100.0)
  f.driver.push_pointer(x, y, Down)
  f.press(@engine.vk_escape) |> ignore
  f.driver.push_pointer(x + 40.0, y, Up)
  assert_eq(size.get(), 100.0)
  assert_eq(commits.val.length(), 0)
}

///|
test "a disabled split divider has no focus, keys or drag" {
  let f = fx()
  let size = f.scope.signal((100.0 : Float))
  let commits = Ref([])
  let pane = make_split(f, size, commits, enabled=() => false)
  f.frame()
  let rec = f.ax_of(pane.divider)
  assert_eq(rec.role, 28U)
  assert_eq(rec.flags & ax_enabled, 0U)
  assert_false(f.driver.push_ax_action_packed(6, rec.packed))
  assert_false(f.driver.push_ax_action_packed(8, rec.packed, position=0.75))
  let r = f.scene().abs_rect(pane.divider.id()).unwrap()
  f.driver.push_pointer(r.x + 2.0, r.y + 2.0, Down)
  f.driver.push_pointer(r.x + 30.0, r.y + 2.0, Move)
  f.driver.push_pointer(r.x + 30.0, r.y + 2.0, Up)
  f.press(@engine.vk_right) |> ignore
  assert_eq(size.get(), 100.0)
  assert_eq(commits.val.length(), 0)
}

///|
test "split_pane AX steps and sets commit controlled values" {
  let f = fx()
  let value = f.scope.signal((100.0 : Float))
  let commits = Ref([])
  let node = make_split(f, value, commits).divider
  let id = f.ax_of(node).packed
  assert_true(f.driver.push_ax_action_packed(6, id))
  f.frame()
  assert_true(f.driver.push_ax_action_packed(8, id, position=0.75))
  let next = f.ax_of(node)
  assert_eq((next.value, next.row_index), ("130 pt", 7500))
  assert_eq(commits.val, [105.0, 130.0])
  assert_eq(value.get(), commits.val[1])
}
