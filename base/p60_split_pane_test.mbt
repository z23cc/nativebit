///|
let p60_split_key : UInt64 = @element.hash_key_str("p60-split-divider")

///|
fn p60_split_update(
  model : @base.SplitPaneModel,
  event : @base.SplitPaneEvent,
) -> (@base.SplitPaneModel, @base.SplitPaneOutcome) {
  @base.split_pane_update(
    model,
    event,
    min_pt=40.0,
    max_pt=160.0,
    step_pt=5.0,
    page_pt=30.0,
  )
}

///|
test "p60 split keyboard steps, pages, clamps, and jumps to both edges" {
  let mut model = @base.SplitPaneModel::new(100.0)
  let cases : Array[(@base.SplitPaneEvent, Float)] = [
    (Step(-2), 90.0),
    (Page(2), 150.0),
    (Page(1), 160.0),
    (Edge(false), 40.0),
    (Edge(true), 160.0),
  ]
  for (event, expected) in cases {
    let (next, outcome) = p60_split_update(model, event)
    assert_eq(next, @base.SplitPaneModel::new(expected))
    assert_eq(outcome, Committed(expected))
    model = next
  }
  assert_eq(p60_split_update(model, Step(1)), (model, Idle))
}

///|
test "p60 split sanitizes NaN and treats inverted bounds as a single size" {
  let nan = Float::from_double(0.0 / 0.0)
  let (started, outcome) = p60_split_update(
    @base.SplitPaneModel::new(nan),
    DragStart,
  )
  assert_eq(started, { size_pt: 40.0, drag_origin_pt: Some(40.0), })
  assert_true(outcome is Changed(40.0))
  let (model, outcome) = @base.split_pane_update(
    @base.SplitPaneModel::new(100.0),
    Edge(true),
    min_pt=40.0,
    max_pt=20.0,
  )
  assert_eq(model, @base.SplitPaneModel::new(40.0))
  assert_true(outcome is Committed(40.0))
}

///|
test "p60 split drag uses the starting size, reports live changes, and commits on release" {
  let (started, outcome) = p60_split_update(
    @base.SplitPaneModel::new(100.0),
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
  assert_eq(settled, @base.SplitPaneModel::new(40.0))
  assert_true(outcome is Committed(40.0))
}

///|
test "p60 split ignores keyboard during drag and rejects stale events after reverting" {
  let initial = @base.SplitPaneModel::new(100.0)
  let (started, _) = p60_split_update(initial, DragStart)
  assert_eq(p60_split_update(started, DragCancel), (initial, Idle))
  let (moved, _) = p60_split_update(started, DragMove(20.0))
  let keys : Array[@base.SplitPaneEvent] = [Step(1), Page(-1), Edge(false)]
  for event in keys {
    assert_eq(p60_split_update(moved, event), (moved, Idle))
  }
  let (reverted, outcome) = p60_split_update(moved, DragCancel)
  assert_eq(reverted, initial)
  assert_true(outcome is Changed(100.0))
  let stale : Array[@base.SplitPaneEvent] = [
    DragMove(40.0),
    DragEnd(40.0),
    DragCancel,
  ]
  for event in stale {
    assert_eq(p60_split_update(reverted, event), (initial, Idle))
  }
}

///|
fn p60_split_view(
  model : @base.SplitPaneModel,
  disabled~ : Bool = false,
) -> @element.Element[@base.SplitPaneEvent] {
  @base.split_pane_view(
    model,
    event => event,
    @element.div().h_pt(40.0),
    @element.div().h_pt(40.0),
    @base.Theme::dark(),
    p60_split_key,
    min_pt=40.0,
    max_pt=160.0,
    label="Resize sidebar",
    disabled~,
  )
}

///|
fn[Msg] p60_record_control(
  view : () -> @element.Element[Msg],
) -> ControlsHarness[Array[Msg], Msg] raise {
  ControlsHarness::new(
    {
      update: fn(events, event) { events + [event] },
      view: fn(_) { view() },
      on_host: fn(_) { None },
    },
    [],
  )
}

///|
test "p60 split divider has a keyed Group label and dispatches resize keys" {
  let h = p60_record_control(fn() {
    p60_split_view(@base.SplitPaneModel::new(100.0))
  })
  let ax = h.ax_node("Resize sidebar, 100 pt")
  assert_true(ax.role is Group)
  assert_true(ax.enabled)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_split_key))
  let cases : Array[(UInt32, @base.SplitPaneEvent)] = [
    (@engine.vk_left, Step(-1)),
    (@engine.vk_right, Step(1)),
    (@engine.vk_page_down, Page(-1)),
    (@engine.vk_page_up, Page(1)),
    (@engine.vk_home, Edge(false)),
    (@engine.vk_end, Edge(true)),
  ]
  h.frame([p51_key(@engine.vk_escape)])
  assert_eq(h.rt.state(), [])
  for (code, _) in cases {
    h.frame([p51_key(code)])
  }
  assert_eq(h.rt.state(), cases.map(pair => pair.1))
  let active = p60_record_control(fn() {
    p60_split_view({ size_pt: 120.0, drag_origin_pt: Some(100.0), })
  })
  // Esc is never bound by the control; the runtime owns it only during a live drag.
  active.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_escape)])
  assert_eq(active.rt.state(), [])
}

///|
test "p60 disabled split divider exposes no focus, keymap, or action" {
  let h = p60_record_control(fn() {
    p60_split_view(
      { size_pt: 100.0, drag_origin_pt: Some(100.0), },
      disabled=true,
    )
  })
  let ax = h.ax_node("Resize sidebar, 100 pt")
  assert_true(ax.role is Group)
  assert_false(ax.enabled)
  let scene = h.rt.scene()
  let divider = h.id(p60_split_key)
  assert_true(divider.is_present())
  assert_eq(scene.control_flags_of(divider) & @engine.ctrl_focusable, 0U)
  assert_true(scene.action_ref(divider) is None)
  h.frame([
    p51_key(@engine.vk_tab),
    p51_key(@engine.vk_right),
    p51_key(@engine.vk_escape),
  ])
  h.click(p60_split_key)
  assert_false(scene.focused_id().is_present())
  assert_eq(h.rt.state(), [])
}

///|
test "p60 split divider pointer drag updates layout and commits on outside release" {
  let app : @element.App[@base.SplitPaneModel, @base.SplitPaneEvent] = {
    update: fn(model, event) { p60_split_update(model, event).0 },
    view: fn(model) { p60_split_view(model) },
    on_host: fn(_) { None },
  }
  let h = ControlsHarness::new(app, @base.SplitPaneModel::new(100.0))
  let r = h.rect(p60_split_key)
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  h.frame([h.pointer_event(p60_split_key, Down)])
  assert_eq(h.rt.state().drag_origin_pt, Some(100.0))
  h.frame([Pointer(1U, h.time, 1U, Move, Primary, 0U, x + 25.0, y + 90.0)])
  assert_eq(h.rt.state().size_pt, 125.0)
  assert_eq(h.rect(p60_split_key).x, r.x + 25.0)
  assert_true(h.ax_node("Resize sidebar, 125 pt").role is Group)
  h.frame([Pointer(1U, h.time, 1U, Up, Primary, 0U, x + 40.0, y + 90.0)])
  assert_eq(h.rt.state(), @base.SplitPaneModel::new(140.0))
}
