///|
fn first_row_center(g : Grid) -> (Float, Float) {
  let r = g.f.scene().abs_rect(g.grid.body.row_id(0).unwrap()).unwrap()
  (r.x + r.w / 2.0, r.y + r.h / 2.0)
}

///|
test "rev1 D02: click uses the published row key before the sorted frame" {
  let g = make_grid()
  let (x, y) = first_row_center(g)
  g.f.click_key(@widgets.data_grid_header_key(dg_key, 10UL))
  g.f.driver.push_pointer(x, y, Down)
  g.f.driver.push_pointer(x, y, Up)
  assert_eq(g.outcomes.val, ["sort 10 Ascending", "activate 90 4"])
}

///|
test "rev1 D02: AX Press uses the published row key before the sorted frame" {
  let g = make_grid()
  let row = g.f.ax().filter(r => r.role == 39U && r.label == "Record 90")[0]
  g.f.click_key(@widgets.data_grid_header_key(dg_key, 10UL))
  assert_true(g.f.driver.push_ax_action_packed(1, row.packed))
  assert_eq(g.outcomes.val, ["sort 10 Ascending", "activate 90 4"])
}

///|
fn check_return_after_press(cancel~ : Bool) -> Unit raise {
  let g = make_grid()
  let f = g.f
  let (x, y) = first_row_center(g)
  f.driver.push_pointer(x, y, Down)
  if cancel {
    f.driver.push_pointer(x, y, Cancel)
  } else {
    f.driver.push_pointer(x, y + 130, Up)
  }
  g.rows.set([10UL, 30UL, 50UL, 70UL, 90UL])
  f.frame()
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(g.outcomes.val, ["activate 10 0"])
}

///|
test "rev1 D03: Return follows the sorted cursor after Cancel" {
  check_return_after_press(cancel=true)
}

///|
test "rev1 D03: Return follows the sorted cursor after Up outside the row" {
  check_return_after_press(cancel=false)
}

///|
test "rev1 D03: Return preserves the held row key across a sort" {
  let g = make_grid()
  let f = g.f
  let (x, y) = first_row_center(g)
  f.driver.push_pointer(x, y, Down)
  f.press(@engine.vk_down) |> ignore
  f.press(@engine.vk_return) |> ignore
  assert_eq(g.outcomes.val, ["activate 90 0"])
  g.rows.set([10UL, 30UL, 50UL, 70UL, 90UL])
  f.frame()
  f.driver.push_pointer(x, y, Up)
  assert_eq(g.outcomes.val, ["activate 90 0", "activate 90 4"])
}

///|
fn stage_slider_frame(f : Fx) -> Unit raise {
  assert_true(
    f.driver.begin_frame(
      480.0,
      640.0,
      1.0,
      @nb.Color::rgb(0, 0, 0),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_),
  )
}

///|
test "rev1 D05: slider disabled during Retry emits no updates on replay" {
  let f = fx()
  let enabled = f.scope.signal(true)
  let value = f.scope.signal(40.0)
  let updates : Array[Double] = []
  let node = f.ui.slider(
    f.scope,
    f.root,
    20UL,
    "Volume",
    () => value.get(),
    v => {
      updates.push(v)
      value.set(v)
    },
    min=20.0,
    max=100.0,
    step=5.0,
    enabled=() => enabled.get(),
  )
  f.frame()
  let r = f.scene().abs_rect(node.id()).unwrap()
  let d = f.driver
  f.scene().mark_dirty(@engine.dirty_paint)
  stage_slider_frame(f)
  d.on_submit_result(Retry)
  d.invoke_app(() => enabled.set(false))
  d.push_pointer(r.x + 80, r.y + 5, Down)
  d.push_pointer(r.x + 80, r.y + 5, Up)
  d.on_submit_result(Accepted)
  assert_eq(updates, [])
}

///|
test "rev1 D06: slider uses the accepted midpoint after NeedFull" {
  let f = fx()
  let pad = f.scope.signal((0.0 : Float))
  f.root.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(480.0)).with_h(Pt(640.0)),
    pad_l: pad.get(),
    overflow: Clip,
  })
  let value = f.scope.signal(40.0)
  let commits = Ref([])
  let slider = make_slider(f, value, commits)
  f.frame()
  let r = f.scene().abs_rect(slider.id()).unwrap()
  let d = f.driver
  let x = r.x + r.w / 2.0
  let y = r.y + r.h / 2.0
  d.push_pointer(x, y, Down)
  let control = value.get()
  assert_eq(control, 60.0)
  d.push_pointer(x, y, Cancel)
  pad.set(180.0)
  stage_slider_frame(f)
  assert_true(f.scene().abs_rect(slider.id()).unwrap().x > x)
  d.push_pointer(x, y, Down)
  d.push_pointer(x, y, Up)
  d.on_submit_result(NeedFull)
  assert_eq(commits.val, [control])
  assert_eq(value.get(), control)
}

///|
test "rev1 D11: disabled grid blocks row capture and drag Escape" {
  let g = make_grid()
  let f = g.f
  let list = g.grid.body
  assert_true(
    f
    .scene()
    .set_control_flags(
      list.id(),
      @engine.ctrl_virtual_list | @engine.ctrl_disabled,
    ),
  )
  f.frame()
  let (x, y) = first_row_center(g)
  f.driver.push_pointer(x, y, Down)
  let active = f.driver.dragging()
  let tier = f.press(@engine.vk_escape)
  assert_false(active)
  assert_false(tier is L1)
}
