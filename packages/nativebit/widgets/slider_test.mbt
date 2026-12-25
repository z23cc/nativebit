///|
fn p60_slider_update(
  model : @widgets.SliderModel,
  event : @widgets.SliderEvent,
) -> (@widgets.SliderModel, @widgets.SliderOutcome) {
  @widgets.slider_update(
    model,
    event,
    min=20.0,
    max=100.0,
    step=5.0,
    page_steps=3,
  )
}

///|
test "slider snaps to the grid, steps, pages, and jumps to edges" {
  let mut model = @widgets.SliderModel::new(33.0)
  let cases : Array[(@widgets.SliderEvent, Double)] = [
    (Step(1), 40.0),
    (Page(2), 70.0),
    (Step(-2), 60.0),
    (Edge(false), 20.0),
    (Edge(true), 100.0),
  ]
  for (event, expected) in cases {
    let (next, outcome) = p60_slider_update(model, event)
    assert_eq(next, @widgets.SliderModel::new(expected))
    assert_eq(outcome, Committed(expected))
    model = next
  }
  assert_eq(p60_slider_update(model, Step(1)), (model, Idle))
}

///|
test "slider uses one percent of the range for nonpositive keyboard steps" {
  for step in [0.0, -2.0] {
    let (next, outcome) = @widgets.slider_update(
      @widgets.SliderModel::new(52.0),
      Step(-1),
      min=20.0,
      max=220.0,
      step~,
    )
    assert_eq(next, @widgets.SliderModel::new(50.0))
    assert_true(outcome is Committed(50.0))
    let (next, outcome) = @widgets.slider_update(
      next,
      Page(1),
      min=20.0,
      max=220.0,
      step~,
      page_steps=4,
    )
    assert_eq(next, @widgets.SliderModel::new(58.0))
    assert_true(outcome is Committed(58.0))
  }
}

///|
test "slider End and pointer release use the same off-grid upper bound" {
  let initial = @widgets.SliderModel::new(0.0)
  let (end, outcome) = @widgets.slider_update(
    initial,
    Edge(true),
    min=0.0,
    max=9.0,
    step=4.0,
  )
  assert_eq(end, @widgets.SliderModel::new(8.0))
  assert_true(outcome is Committed(8.0))
  assert_eq(
    @widgets.slider_update(end, Step(1), min=0.0, max=9.0, step=4.0),
    (end, Idle),
  )
  let (started, _) = @widgets.slider_update(
    initial,
    DragStart(0.0),
    min=0.0,
    max=9.0,
    step=4.0,
  )
  for fraction in [1.0, 2.0] {
    let (settled, outcome) = @widgets.slider_update(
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
test "slider decimal grid reaches one via End and a step from 0.9" {
  let cases : Array[(@widgets.SliderModel, @widgets.SliderEvent)] = [
    (@widgets.SliderModel::new(0.0), Edge(true)),
    (@widgets.SliderModel::new(0.9), Step(1)),
  ]
  for (model, event) in cases {
    let (next, outcome) = @widgets.slider_update(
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
test "slider handles NaN and inverted bounds" {
  let nan = 0.0 / 0.0
  let (started, outcome) = p60_slider_update(
    @widgets.SliderModel::new(nan),
    DragStart(nan),
  )
  assert_eq(started, { value: 20.0, drag_origin: Some(20.0), })
  assert_true(outcome is Changed(20.0))
  let (settled, outcome) = @widgets.slider_update(
    @widgets.SliderModel::new(5.0),
    Edge(true),
    min=20.0,
    max=10.0,
    step=3.0,
  )
  assert_eq(settled, @widgets.SliderModel::new(20.0))
  assert_true(outcome is Committed(20.0))
}

///|
test "slider press jumps and drag maps fractions to snapped, clamped values" {
  let (started, outcome) = p60_slider_update(
    @widgets.SliderModel::new(40.0),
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
  assert_eq(settled, @widgets.SliderModel::new(100.0))
  assert_true(outcome is Committed(100.0))
}

///|
test "slider ignores keyboard during drag and cancels back to the pre-press value" {
  let initial = @widgets.SliderModel::new(40.0)
  let (unmoved, outcome) = p60_slider_update(initial, DragStart(0.25))
  assert_true(outcome is Idle)
  assert_eq(p60_slider_update(unmoved, DragCancel), (initial, Idle))
  let (started, _) = p60_slider_update(initial, DragStart(0.5))
  let (moved, _) = p60_slider_update(started, DragMove(0.75))
  let keys : Array[@widgets.SliderEvent] = [Step(1), Page(-1), Edge(false)]
  for event in keys {
    assert_eq(p60_slider_update(moved, event), (moved, Idle))
  }
  let (reverted, outcome) = p60_slider_update(moved, DragCancel)
  assert_eq(reverted, initial)
  assert_true(outcome is Changed(40.0))
  let stale : Array[@widgets.SliderEvent] = [
    DragMove(1.0),
    DragEnd(1.0),
    DragCancel,
  ]
  for event in stale {
    assert_eq(p60_slider_update(reverted, event), (initial, Idle))
  }
}

///|
test "slider decimal step never exceeds max" {
  let (next, _) = @widgets.slider_update(
    @widgets.SliderModel::new(0.0),
    Edge(true),
    max=0.3,
    step=0.1,
  )
  assert_true(next.value <= 0.3)
}

///|
fn make_slider(
  f : Fx,
  value : @signal.Signal[Double],
  commits : Ref[Array[Double]],
  enabled~ : () -> Bool = () => true,
) -> @signal.NodeHandle {
  f.ui.slider(
    f.scope,
    f.root,
    20UL,
    "Volume",
    () => value.get(),
    v => value.set(v),
    on_commit=v => commits.val.push(v),
    min=20.0,
    max=100.0,
    step=5.0,
    page_steps=3,
    enabled~,
    format_value=v => "\{v.to_int()}%",
  )
}

///|
test "slider is a focusable slider and steps from the keyboard" {
  let f = fx()
  let value = f.scope.signal(40.0)
  let commits = Ref([])
  let node = make_slider(f, value, commits)
  f.frame()
  let rec = f.ax_of(node)
  assert_eq(rec.role, 28U)
  assert_eq((rec.label, rec.value, rec.row_index), ("Volume", "40%", 2500))
  assert_true((rec.flags & ax_enabled) != 0U)
  assert_eq(f.press(@engine.vk_tab), L4)
  assert_true(f.is_focused(node))
  let cases : Array[(UInt32, Double)] = [
    (@engine.vk_right, 45.0),
    (@engine.vk_up, 50.0),
    (@engine.vk_left, 45.0),
    (@engine.vk_down, 40.0),
    (@engine.vk_page_up, 55.0),
    (@engine.vk_page_down, 40.0),
    (@engine.vk_home, 20.0),
    (@engine.vk_end, 100.0),
  ]
  for c in cases {
    assert_eq(f.press(c.0), L3)
    assert_eq(value.get(), c.1)
  }
  assert_eq(commits.val.length(), 8)
  assert_eq(f.ax_of(node).value, "100%")
  // Already at the top: a step changes nothing and commits nothing.
  f.press(@engine.vk_right) |> ignore
  assert_eq(commits.val.length(), 8)
}

///|
test "slider drag maps the thumb's travel, reports live values and commits an outside release" {
  let f = fx()
  let value = f.scope.signal(40.0)
  let commits = Ref([])
  let node = make_slider(f, value, commits)
  f.frame()
  let r = f.scene().abs_rect(node.id()).unwrap()
  let y = r.y + r.h / 2.0
  f.driver.push_pointer(r.x + 80.0, y, Down)
  assert_eq(value.get(), 60.0)
  assert_true(f.is_focused(node))
  f.driver.push_pointer(r.x + 116.0, y + 90.0, Move)
  assert_eq(value.get(), 80.0)
  assert_eq(commits.val.length(), 0)
  f.frame()
  assert_eq(f.ax_of(node).value, "80%")
  f.driver.push_pointer(r.x + 400.0, y + 90.0, Up)
  assert_eq(value.get(), 100.0)
  assert_true(commits.val == [100.0])
  assert_false(f.driver.dragging())
  // Keys work again once the drag is over.
  f.press(@engine.vk_left) |> ignore
  assert_eq(value.get(), 95.0)
}

///|
test "slider Escape during a drag reverts to the value before the press, in the same batch too" {
  let f = fx()
  let value = f.scope.signal(40.0)
  let commits = Ref([])
  let node = make_slider(f, value, commits)
  f.frame()
  let r = f.scene().abs_rect(node.id()).unwrap()
  let y = r.y + r.h / 2.0
  f.driver.push_pointer(r.x + 80.0, y, Down)
  f.driver.push_pointer(r.x + 120.0, y, Move)
  assert_true(value.get() != 40.0)
  // Keyboard is ignored mid-drag; Escape cancels and is consumed.
  f.press(@engine.vk_right) |> ignore
  assert_eq(f.press(@engine.vk_escape), L1)
  assert_eq(value.get(), 40.0)
  f.driver.push_pointer(r.x + 120.0, y, Up)
  assert_eq(value.get(), 40.0)
  assert_eq(commits.val.length(), 0)
  // Down, Escape, Up queued before a frame ends where it started.
  f.driver.push_pointer(r.x + 80.0, y, Down)
  f.press(@engine.vk_escape) |> ignore
  f.driver.push_pointer(r.x + 80.0, y, Up)
  assert_eq(value.get(), 40.0)
  assert_false(f.driver.dragging())
  // Outside a drag Escape is not the slider's.
  assert_true(f.press(@engine.vk_escape) != L1)
}

///|
test "a disabled slider has no focus, keys, drag or settable state, and a drag in flight is reverted" {
  let f = fx()
  let value = f.scope.signal(40.0)
  let commits = Ref([])
  let on = f.scope.signal(true)
  let node = make_slider(f, value, commits, enabled=() => on.get())
  f.frame()
  let r = f.scene().abs_rect(node.id()).unwrap()
  let y = r.y + r.h / 2.0
  f.driver.push_pointer(r.x + 80.0, y, Down)
  assert_eq(value.get(), 60.0)
  on.set(false)
  f.driver.graph().flush() |> ignore
  f.driver.push_pointer(r.x + 120.0, y, Move)
  assert_eq(value.get(), 40.0)
  assert_false(f.driver.dragging())
  f.frame()
  let rec = f.ax_of(node)
  assert_eq(rec.role, 28U)
  assert_eq(rec.flags & ax_enabled, 0U)
  assert_false(f.driver.push_ax_action_packed(6, rec.packed))
  assert_false(f.driver.push_ax_action_packed(8, rec.packed, position=0.75))
  f.press(@engine.vk_tab) |> ignore
  assert_false(f.focused().is_present())
  f.driver.push_pointer(r.x + 80.0, y, Down)
  f.driver.push_pointer(r.x + 80.0, y, Up)
  f.press(@engine.vk_right) |> ignore
  assert_eq(value.get(), 40.0)
  assert_eq(commits.val.length(), 0)
}

///|
test "slider AX steps and sets commit controlled values" {
  let f = fx()
  let value = f.scope.signal(40.0)
  let commits = Ref([])
  let node = make_slider(f, value, commits)
  let id = f.ax_of(node).packed
  assert_true(f.driver.push_ax_action_packed(6, id))
  f.frame()
  assert_true(f.driver.push_ax_action_packed(8, id, position=0.75))
  let next = f.ax_of(node)
  assert_eq((next.value, next.row_index), ("80%", 7500))
  assert_eq(commits.val, [45.0, 80.0])
  assert_eq(value.get(), commits.val[1])
}

///|
test "log slider maps pointer and keyboard to real values and clamps hostile input" {
  let f = fx()
  let v = f.scope.signal(0.0 / 0.0)
  let node = f.ui.slider(
    f.scope,
    f.root,
    21UL,
    "Gain",
    () => v.get(),
    x => v.set(x),
    min=1,
    max=100,
    step=0.5,
    vertical=true,
    logarithmic=true,
  )
  assert_eq(f.ax_of(node).value, "1")
  v.set(1.0 / 0.0)
  assert_eq(f.ax_of(node).value, "100")
  let r = f.scene().abs_rect(node.id()).unwrap()
  for phase in [@engine.PointerPhase::Down, Up] {
    f.driver.push_pointer(r.x + r.w / 2, r.y + r.h / 2, phase)
  }
  f.frame()
  assert_eq(f.ax_of(node).value, "10")
  assert_eq(f.ax_of(node).row_index, 5000)
  f.step_key(@engine.vk_up)
  assert_eq(v.get(), 100.0)
}

///|
test "nonpositive log bound disables the slider" {
  let f = fx()
  let node = f.ui.slider(
    f.scope,
    f.root,
    21UL,
    "Gain",
    () => 1.0,
    _ => (),
    min=0,
    max=100,
    logarithmic=true,
  )
  assert_false(has(f.ax_of(node).flags, ax_enabled))
}

///|
test "log grid returns clean decades and exact bounds" {
  for start in [1.0, 20.0] {
    let f = fx()
    let v = f.scope.signal(start)
    let node = f.ui.slider(
      f.scope,
      f.root,
      21UL,
      "Gain",
      () => v.get(),
      x => v.set(x),
      min=start,
      max=start * 1000,
      step=1.0 / 3.0,
      logarithmic=true,
    )
    f.frame()
    assert_true(f.driver.focus_id(node.id()))
    for n in [10.0, 100.0, 1000.0] {
      f.step_key(@engine.vk_up)
      assert_eq(v.get(), start * n)
    }
    f.step_key(@engine.vk_home)
    assert_eq(v.get(), start)
  }
}

///|
test "haptics are opt in and only fire at new drag stops" {
  let f = fx()
  assert_false(f.driver.haptic(Generic))
  let pulses = []
  f.driver.set_haptic_output(p => {
    pulses.push(p)
    true
  })
  let v = f.scope.signal(0.0)
  let node = f.ui.slider(
    f.scope,
    f.root,
    31UL,
    "Volume",
    () => v.get(),
    x => v.set(x),
    step=0.25,
    haptics=true,
  )
  f.frame()
  let r = f.scene().abs_rect(node.id()).unwrap()
  let y = r.y + r.h / 2
  f.driver.push_pointer(r.x + 80, y, Down)
  f.driver.push_pointer(r.x + 81, y, Move)
  f.driver.push_pointer(r.x + 120, y, Move)
  f.driver.push_pointer(r.x + 120, y, Up)
  assert_true(pulses == [LevelChange, LevelChange])
}

///|
test "slider thumb content moves with the thumb and stays hidden from AX" {
  let f = fx()
  let v = f.scope.signal(0.25)
  let indices = []
  let bubble = Ref(None)
  let node = f.ui.slider(
    f.scope,
    f.root,
    35UL,
    "Level",
    () => v.get(),
    x => v.set(x),
    thumb=(s, parent, idx) => {
      indices.push(idx)
      let tag = f.ui.row(s, parent, key=351UL)
      tag.bind_layout(() => {
        @engine.LayoutStyle::default()
        .with_w(Pt(24.0))
        .with_h(Pt(16.0))
        .with_absolute(top=Pt(-20.0))
      })
      f.ui.text(s, tag, () => "\{v.get()}", size=10.0, color=p => p.text_primary)
      |> ignore
      bubble.val = Some(tag)
    },
  )
  f.frame()
  assert_eq(indices, [0])
  let x1 = f.key_rect(351UL).x
  v.set(0.75)
  f.frame()
  let x2 = f.key_rect(351UL).x
  assert_true(x2 > x1 + 40.0)
  // Decorative thumb content does not add extra AX nodes.
  assert_eq(f.ax().filter(a => a.role == 28U).length(), 1)
  assert_eq(f.ax_of(node).value, "0.75")
}
