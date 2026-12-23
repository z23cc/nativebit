///|
fn watch_fx() -> (@signal.SceneDriver, @signal.NodeHandle) {
  let d = @signal.SceneDriver::new(@signal.Graph::new())
  let root = d
    .mount_layered_root(
      1UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(200.0)),
    )
    .unwrap()
  (d, root)
}

///|
fn watch_frame(d : @signal.SceneDriver, now_ms : UInt64) -> Unit {
  d.set_frame_time(now_ms)
  d.frame(@engine.DeterministicMetricsShaper::new()) |> ignore
}

///|
test "a timer counts from its first frame, bounds the wait and runs once" {
  let (d, root) = watch_fx()
  let runs = Ref(0)
  let t = d.timer(root.scope(), () => runs.val += 1)
  watch_frame(d, 100UL)
  assert_false(d.needs_frame())
  // Started long after the last frame, as an input handler would.
  t.start(300)
  assert_true(d.needs_frame())
  watch_frame(d, 1000UL)
  assert_false(d.needs_frame())
  assert_eq(d.work_wait_ms(1100UL, 250), 200)
  assert_eq(d.work_wait_ms(1100UL, -1), 200)
  watch_frame(d, 1299UL)
  assert_eq(runs.val, 0)
  d.set_frame_time(1300UL)
  assert_true(d.needs_frame())
  watch_frame(d, 1300UL)
  assert_eq(runs.val, 1)
  assert_false(t.is_pending())
  assert_eq(d.work_wait_ms(1300UL, -1), -1)
}

///|
test "a paused timer and a hidden window keep the rest of the delay" {
  let (d, root) = watch_fx()
  let runs = Ref(0)
  let t = d.timer(root.scope(), () => runs.val += 1)
  t.start(300)
  watch_frame(d, 1000UL)
  watch_frame(d, 1100UL)
  t.set_paused(true)
  watch_frame(d, 9000UL)
  assert_eq(d.work_wait_ms(9000UL, -1), -1)
  t.set_paused(false)
  watch_frame(d, 9000UL)
  assert_eq(d.work_wait_ms(9000UL, -1), 200)
  watch_frame(d, 9100UL)
  d.set_occluded(true)
  assert_eq(d.work_wait_ms(9100UL, -1), -1)
  watch_frame(d, 20000UL)
  assert_false(d.needs_frame())
  assert_eq(runs.val, 0)
  d.set_occluded(false)
  watch_frame(d, 30000UL)
  assert_eq(d.work_wait_ms(30000UL, -1), 100)
  watch_frame(d, 30100UL)
  assert_eq(runs.val, 1)
}

///|
test "a timer goes with its scope" {
  let (d, root) = watch_fx()
  let runs = Ref(0)
  let sc = root.scope().child()
  let t = d.timer(sc, () => runs.val += 1)
  t.start(10)
  watch_frame(d, 100UL)
  sc.dispose()
  t.start(10)
  watch_frame(d, 500UL)
  watch_frame(d, 900UL)
  assert_eq(runs.val, 0)
  assert_false(d.needs_frame())
}

///|
test "hover and focus readers cover the whole region" {
  let (d, root) = watch_fx()
  let sc = root.scope()
  let sized = @engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0))
  let outer = @signal.NodeHandle::box(sc, d.scene(), 2UL, layout=sized)
  let inner = @signal.NodeHandle::box(
    sc,
    d.scene(),
    3UL,
    layout=sized.with_w(Pt(20.0)).with_h(Pt(20.0)),
  )
  outer.append(inner) |> ignore
  root.append(outer) |> ignore
  inner.bind_control_flags(() => @engine.ctrl_focusable)
  let hover = d.watch_hover(outer)
  let focus = d.watch_focus(outer)
  watch_frame(d, 1UL)
  assert_false(hover())
  d.push_pointer(5.0, 5.0, Move)
  assert_true(hover())
  d.push_pointer(70.0, 30.0, Move)
  assert_true(hover())
  d.push_pointer(150.0, 150.0, Move)
  assert_false(hover())
  assert_false(focus())
  d.focus_id(inner.id()) |> ignore
  watch_frame(d, 2UL)
  assert_true(focus())
  d.push_pointer(5.0, 5.0, Move)
  d.push_pointer(5.0, 5.0, Cancel)
  assert_false(hover())
}

///|
test "a layout reader reruns its binding in the same frame" {
  let (d, root) = watch_fx()
  let sc = root.scope()
  let w = sc.signal((80.0 : Float))
  let a = @signal.NodeHandle::box(sc, d.scene(), 2UL)
  a.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(w.get())).with_h(Pt(10.0))
  })
  let b = @signal.NodeHandle::box(sc, d.scene(), 3UL)
  let size = d.watch_layout(a)
  b.bind_layout(() => {
    @engine.LayoutStyle::default().with_w(Pt(size().w * 0.5)).with_h(Pt(10.0))
  })
  root.append(a) |> ignore
  root.append(b) |> ignore
  watch_frame(d, 1UL)
  assert_eq(d.scene().layout_rect(b.id()).unwrap().w, 40.0)
  w.set(120.0)
  watch_frame(d, 2UL)
  assert_eq(d.scene().layout_rect(b.id()).unwrap().w, 60.0)
  assert_false(d.needs_frame())
}

///|
test "window_active follows window focus" {
  let (d, _) = watch_fx()
  assert_true(d.window_active())
  d.push_window_focus(false)
  assert_false(d.window_active())
  d.push_window_focus(true)
  assert_true(d.window_active())
}
