///|
test "p60 decimal step never exceeds max" {
  let (next, _) = @base.slider_update(
    @base.SliderModel::new(0.0),
    Edge(true),
    max=0.3,
    step=0.1,
  )
  assert_true(next.value <= 0.3)
}

///|
test "p60 Esc in the Down batch reverts a slider drag" {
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
  h.frame([
    Pointer(1U, h.time, 1U, Down, Primary, 0U, r.x + 80.0, y),
    p51_key(@engine.vk_escape),
    Pointer(1U, h.time, 1U, Up, Primary, 0U, r.x + 80.0, y),
  ])
  assert_eq(h.rt.state().value, 40.0)
}

///|
test "p60 Esc in the Down batch reverts a split drag" {
  let app : @element.App[@base.SplitPaneModel, @base.SplitPaneEvent] = {
    update: fn(model, event) { p60_split_update(model, event).0 },
    view: fn(model) { p60_split_view(model) },
    on_host: fn(_) { None },
  }
  let h = ControlsHarness::new(app, @base.SplitPaneModel::new(100.0))
  let r = h.rect(p60_split_key)
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  h.frame([
    h.pointer_event(p60_split_key, Down),
    p51_key(@engine.vk_escape),
    Pointer(1U, h.time, 1U, Up, Primary, 0U, x + 40.0, y),
  ])
  assert_eq(h.rt.state().size_pt, 100.0)
}
