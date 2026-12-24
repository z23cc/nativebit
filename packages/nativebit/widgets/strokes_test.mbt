///|
let stroke_ink : @nb.Color = @nb.Color::rgb(0, 0, 0)

///|
fn across(y : Double, color~ : @nb.Color = stroke_ink) -> @engine.Stroke {
  @engine.Stroke::line(0.0, y, 90.0, y, width=2.0, color~)
}

///|
test "a stroke layer says which line is where, on the screen's own scale under a zoom" {
  let (f, _) = picture_fx()
  let layer : Ref[@widgets.StrokeLayer?] = Ref(None)
  let (view, _) = zoom_view(f, 90.0, 90.0, fitted=false, build=(sc, parent) => {
    layer.val = Some(
      f.ui.strokes(
        sc,
        parent,
        () => [across(20.0), across(40.0)],
        layout=@engine.LayoutStyle::default().with_w(Pt(90)).with_h(Pt(90)),
      ),
    )
  })
  let lines = layer.val.unwrap()
  // Before a frame there is nothing to point at.
  assert_eq(lines.hit(10.0, 20.0), None)
  f.picture_frames()
  let at = (x : Double, y : Double) => {
    let (dx, dy) = view.offset()
    lines.hit_window(
      Float::from_double(dx + x * view.scale()),
      Float::from_double(dy + y * view.scale()),
    )
  }
  assert_eq(at(10.0, 24.0), Some(0))
  assert_eq(at(10.0, 36.0), Some(1))
  assert_eq(at(10.0, 30.0), None)
  assert_eq(lines.hit(10.0, 32.0, reach=8.0), Some(1))
  view.zoom_to(4.0)
  view.pan_by(1000.0, 1000.0) |> ignore
  f.picture_frames()
  // 3 of its points are 12 of the screen now, half a width of 1 less.
  assert_eq(at(10.0, 21.5), Some(0))
  assert_eq(at(10.0, 23.0), None)
  // Cut off by the viewport, 100 pt high.
  assert_eq(at(10.0, 40.0), None)
  assert_eq(lines.hit(10.0, 40.0), Some(1))
}

///|
test "a press on a stroke layer goes to what is around it, line or none" {
  let (f, _) = picture_fx()
  let hits : Array[Int32?] = []
  let chart = f.ui.surface(f.scope, f.root, key=2UL)
  let lines = f.ui.strokes(
    f.scope,
    chart,
    () => [across(20.0)],
    alt="Sales",
    key=3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(90)).with_h(Pt(60)),
  )
  f.driver.on_drag(chart, e => {
    if e.phase is Down {
      hits.push(lines.hit_window(e.window_x, e.window_y))
    }
  })
  |> ignore
  f.picture_frames()
  let ax = f.zoom_ax(lines.node())
  assert_eq(ax.label, "Sales")
  let r = f.driver.scene().accepted_node(lines.node().id()).unwrap().window_rect
  f.drag((r.x + 30.0, r.y + 21.0), (r.x + 30.0, r.y + 21.0))
  f.drag((r.x + 30.0, r.y + 50.0), (r.x + 30.0, r.y + 50.0))
  assert_eq(hits, [Some(0), None])
}

///|
test "strokes follow the theme and a window with nothing to draw them" {
  let f = fx()
  let lines = f.ui.strokes(
    f.scope,
    f.root,
    () => [across(20.0, color=f.ui.palette.get().accent)],
    key=2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(90)).with_h(Pt(60)),
  )
  let shaper = @engine.DeterministicMetricsShaper::new()
  assert_true(f.driver.frame(shaper) is Staged(_))
  let shows = () => {
    let color = f.ui.palette.get().accent
    @engine.decode_packet(f.driver.staged_packet().unwrap()).quads
    .iter()
    .any(q => q.w == 90.0 && q.h == 2.0 && q.fill == color)
  }
  assert_true(shows())
  assert_eq(lines.hit(30.0, 20.0), Some(0))
  let before = f.ui.palette.get().accent
  f.ui.palette.set({ ..f.ui.palette.get(), accent: @nb.Color::rgb(1, 2, 3), })
  assert_true(before != f.ui.palette.get().accent)
  assert_true(f.driver.frame(shaper) is Staged(_))
  assert_true(shows())
}

///|
test "the same lines again repaint nothing" {
  let (f, _) = picture_fx()
  let y = f.scope.signal(20)
  let runs = Ref(0)
  f.ui.strokes(
    f.scope,
    f.root,
    () => {
      runs.val += 1
      [across((y.get() / 10 * 10).to_double())]
    },
    layout=@engine.LayoutStyle::default().with_w(Pt(90)).with_h(Pt(60)),
  )
  |> ignore
  f.picture_frames()
  let frame = () => {
    f.driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=480.0,
      viewport_h=640.0,
    )
  }
  y.set(25)
  assert_true(frame() is Unchanged)
  assert_eq(runs.val, 2)
  y.set(30)
  assert_true(frame() is Staged(_))
}
