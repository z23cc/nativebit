///|
test "sixty new surface frames only repaint, never rerun app effects or layout" {
  let (d, root, pixels) = canvas_window()
  let sc = root.scope().child()
  let node = image_box(d, sc, 2UL)
  root.append(node) |> ignore
  d.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let ready = Ref(false)
  let closed = Ref(0)
  let writes = Ref(0)
  let src : @signal.FrameSource = {
    width: 8,
    height: 4,
    open: _ => {
      Some({
        ready: () => ready.val,
        place: _ => {
          writes.val += 1
          ready.val = false
          true
        },
        close: () => closed.val += 1,
      })
    },
  }
  let want = sc.signal(src)
  let state = d.bind_frames(node, () => Some(want.get()))
  sc.effect(() => state() |> ignore)
  canvas_frame(d) |> ignore
  assert_true(state() is Empty)
  assert_false(d.needs_frame() || d.ext_needs_frame())
  ready.val = true
  canvas_frame(d) |> ignore
  assert_true(state() is Showing)
  let layouts = d.layout_runs()
  let effects = d.graph().total_effect_runs()
  for i in 1..<=60 {
    ready.val = true
    assert_true(d.needs_frame() || d.ext_needs_frame())
    assert_true(canvas_frame(d) is Staged(_))
    assert_eq(writes.val, i + 1)
  }
  assert_eq(d.layout_runs(), layouts)
  assert_eq(d.graph().total_effect_runs(), effects)
  assert_eq(pixels.create_count(), 1)
  pixels.lose_device()
  canvas_frame(d) |> ignore
  assert_true(state() is DeviceLost)
  assert_eq(closed.val, 1)
  want.set({ ..src, width: 0, })
  canvas_frame(d) |> ignore
  assert_true(state() is InvalidSize)
  want.set(src)
  canvas_frame(d) |> ignore
  sc.dispose()
  assert_eq(closed.val, 2)
}
