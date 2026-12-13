///|
let p60_slider_key : UInt64 = @element.hash_key_str("p60-slider")

///|
fn p60_slider_update(
  model : @base.SliderModel,
  event : @base.SliderEvent,
) -> (@base.SliderModel, @base.SliderOutcome) {
  @base.slider_update(model, event, min=20.0, max=100.0, step=5.0, page_steps=3)
}

///|
test "p60 slider snaps to the grid, steps, pages, and jumps to edges" {
  let mut model = @base.SliderModel::new(33.0)
  let cases : Array[(@base.SliderEvent, Double)] = [
    (Step(1), 40.0),
    (Page(2), 70.0),
    (Step(-2), 60.0),
    (Edge(false), 20.0),
    (Edge(true), 100.0),
  ]
  for (event, expected) in cases {
    let (next, outcome) = p60_slider_update(model, event)
    assert_eq(next, @base.SliderModel::new(expected))
    assert_eq(outcome, Committed(expected))
    model = next
  }
  assert_eq(p60_slider_update(model, Step(1)), (model, Idle))
}

///|
test "p60 slider uses one percent of the range for nonpositive keyboard steps" {
  for step in [0.0, -2.0] {
    let (next, outcome) = @base.slider_update(
      @base.SliderModel::new(52.0),
      Step(-1),
      min=20.0,
      max=220.0,
      step~,
    )
    assert_eq(next, @base.SliderModel::new(50.0))
    assert_true(outcome is Committed(50.0))
    let (next, outcome) = @base.slider_update(
      next,
      Page(1),
      min=20.0,
      max=220.0,
      step~,
      page_steps=4,
    )
    assert_eq(next, @base.SliderModel::new(58.0))
    assert_true(outcome is Committed(58.0))
  }
}

///|
test "p60 slider End and pointer release use the same off-grid upper bound" {
  let initial = @base.SliderModel::new(0.0)
  let (end, outcome) = @base.slider_update(
    initial,
    Edge(true),
    min=0.0,
    max=9.0,
    step=4.0,
  )
  assert_eq(end, @base.SliderModel::new(8.0))
  assert_true(outcome is Committed(8.0))
  assert_eq(
    @base.slider_update(end, Step(1), min=0.0, max=9.0, step=4.0),
    (end, Idle),
  )
  let (started, _) = @base.slider_update(
    initial,
    DragStart(0.0),
    min=0.0,
    max=9.0,
    step=4.0,
  )
  for fraction in [1.0, 2.0] {
    let (settled, outcome) = @base.slider_update(
      started,
      DragEnd(fraction),
      min=0.0,
      max=9.0,
      step=4.0,
    )
    assert_eq(settled, end)
    assert_true(outcome is Committed(8.0))
  }
}

///|
test "p60 slider decimal grid reaches one via End and a step from 0.9" {
  let cases : Array[(@base.SliderModel, @base.SliderEvent)] = [
    (@base.SliderModel::new(0.0), Edge(true)),
    (@base.SliderModel::new(0.9), Step(1)),
  ]
  for (model, event) in cases {
    let (next, outcome) = @base.slider_update(
      model,
      event,
      min=0.0,
      max=1.0,
      step=0.1,
    )
    assert_true((next.value - 1.0).abs() < 1.0e-9)
    guard outcome is Committed(value) else {
      fail("expected a committed value")
    }
    assert_true((value - 1.0).abs() < 1.0e-9)
  }
}

///|
test "p60 slider handles NaN and inverted bounds" {
  let nan = 0.0 / 0.0
  let (started, outcome) = p60_slider_update(
    @base.SliderModel::new(nan),
    DragStart(nan),
  )
  assert_eq(started, { value: 20.0, drag_origin: Some(20.0), })
  assert_true(outcome is Changed(20.0))
  let (settled, outcome) = @base.slider_update(
    @base.SliderModel::new(5.0),
    Edge(true),
    min=20.0,
    max=10.0,
    step=3.0,
  )
  assert_eq(settled, @base.SliderModel::new(20.0))
  assert_true(outcome is Committed(20.0))
}

///|
test "p60 slider press jumps and drag maps fractions to snapped, clamped values" {
  let (started, outcome) = p60_slider_update(
    @base.SliderModel::new(40.0),
    DragStart(0.4),
  )
  assert_eq(started, { value: 50.0, drag_origin: Some(40.0), })
  assert_true(outcome is Changed(50.0))
  assert_eq(p60_slider_update(started, DragMove(0.39)), (started, Idle))
  let (moved, outcome) = p60_slider_update(started, DragMove(-0.5))
  assert_eq(moved.value, 20.0)
  assert_true(outcome is Changed(20.0))
  let (moved, outcome) = p60_slider_update(moved, DragMove(1.5))
  assert_eq(moved.value, 100.0)
  assert_true(outcome is Changed(100.0))
  let (settled, outcome) = p60_slider_update(moved, DragEnd(1.5))
  assert_eq(settled, @base.SliderModel::new(100.0))
  assert_true(outcome is Committed(100.0))
}

///|
test "p60 slider ignores keyboard during drag and cancels back to the pre-press value" {
  let initial = @base.SliderModel::new(40.0)
  let (unmoved, outcome) = p60_slider_update(initial, DragStart(0.25))
  assert_true(outcome is Idle)
  assert_eq(p60_slider_update(unmoved, DragCancel), (initial, Idle))
  let (started, _) = p60_slider_update(initial, DragStart(0.5))
  let (moved, _) = p60_slider_update(started, DragMove(0.75))
  let keys : Array[@base.SliderEvent] = [Step(1), Page(-1), Edge(false)]
  for event in keys {
    assert_eq(p60_slider_update(moved, event), (moved, Idle))
  }
  let (reverted, outcome) = p60_slider_update(moved, DragCancel)
  assert_eq(reverted, initial)
  assert_true(outcome is Changed(40.0))
  let stale : Array[@base.SliderEvent] = [
    DragMove(1.0),
    DragEnd(1.0),
    DragCancel,
  ]
  for event in stale {
    assert_eq(p60_slider_update(reverted, event), (initial, Idle))
  }
}

///|
fn p60_slider_view(
  model : @base.SliderModel,
  disabled~ : Bool = false,
) -> @element.Element[@base.SliderEvent] {
  @base.slider_view(
    model,
    event => event,
    "Volume",
    @base.Theme::dark(),
    p60_slider_key,
    min=20.0,
    max=100.0,
    step=5.0,
    disabled~,
    width_pt=160.0,
    format_value=fn(value) { "\{value.to_int()}%" },
  )
}

///|
test "p60 slider exposes a formatted Group label and dispatches keyboard controls" {
  let h = p60_record_control(fn() {
    p60_slider_view(@base.SliderModel::new(40.0))
  })
  let ax = h.ax_node("Volume, 40%")
  assert_true(ax.role is Group)
  assert_true(ax.enabled)
  h.frame([p51_key(@engine.vk_tab)])
  assert_eq(h.rt.scene().focused_id(), h.id(p60_slider_key))
  h.frame([p51_key(@engine.vk_escape)])
  assert_eq(h.rt.state(), [])
  let cases : Array[(UInt32, @base.SliderEvent)] = [
    (@engine.vk_left, Step(-1)),
    (@engine.vk_down, Step(-1)),
    (@engine.vk_right, Step(1)),
    (@engine.vk_up, Step(1)),
    (@engine.vk_page_down, Page(-1)),
    (@engine.vk_page_up, Page(1)),
    (@engine.vk_home, Edge(false)),
    (@engine.vk_end, Edge(true)),
  ]
  for (code, _) in cases {
    h.frame([p51_key(code)])
  }
  assert_eq(h.rt.state(), cases.map(pair => pair.1))
  let active = p60_record_control(fn() {
    p60_slider_view({ value: 60.0, drag_origin: Some(40.0), })
  })
  // Esc is never bound by the control; the runtime owns it only during a live drag.
  active.frame([p51_key(@engine.vk_tab), p51_key(@engine.vk_escape)])
  assert_eq(active.rt.state(), [])
}

///|
test "p60 disabled slider exposes no focus, keymap, or action" {
  let h = p60_record_control(fn() {
    p60_slider_view({ value: 40.0, drag_origin: Some(40.0), }, disabled=true)
  })
  let ax = h.ax_node("Volume, 40%")
  assert_true(ax.role is Group)
  assert_false(ax.enabled)
  let scene = h.rt.scene()
  let slider = h.id(p60_slider_key)
  assert_true(slider.is_present())
  assert_eq(scene.control_flags_of(slider) & @engine.ctrl_focusable, 0U)
  assert_true(scene.action_ref(slider) is None)
  h.frame([
    p51_key(@engine.vk_tab),
    p51_key(@engine.vk_up),
    p51_key(@engine.vk_escape),
  ])
  h.click(p60_slider_key)
  assert_false(scene.focused_id().is_present())
  assert_eq(h.rt.state(), [])
}

///|
test "p60 slider pointer drag maps the thumb's travel and commits an outside release" {
  let app : @element.App[@base.SliderModel, @base.SliderEvent] = {
    update: fn(model, event) { p60_slider_update(model, event).0 },
    view: fn(model) {
      @element.div().padding(12.0).child(p60_slider_view(model))
    },
    on_host: fn(_) { None },
  }
  let h = ControlsHarness::new(app, @base.SliderModel::new(40.0))
  let r = h.rect(p60_slider_key)
  let y = r.y + r.h / 2.0
  h.frame([Pointer(1U, h.time, 1U, Down, Primary, 0U, r.x + 80.0, y)])
  assert_eq(h.rt.state(), { value: 60.0, drag_origin: Some(40.0), })
  h.frame([Pointer(1U, h.time, 1U, Move, Primary, 0U, r.x + 116.0, y + 90.0)])
  assert_eq(h.rt.state(), { value: 80.0, drag_origin: Some(40.0), })
  assert_true(h.ax_node("Volume, 80%").role is Group)
  h.frame([Pointer(1U, h.time, 1U, Up, Primary, 0U, r.x + 180.0, y + 90.0)])
  assert_eq(h.rt.state(), @base.SliderModel::new(100.0))
}
