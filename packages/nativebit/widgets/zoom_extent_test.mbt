///|
/// A 200 x 100 viewport keyed 10 over content laid out at 20 x 20, that shows `extent`.
fn board_view(
  f : Fx,
  extent : () -> @nb.Rect,
  loose~ : Bool = true,
  fitted~ : Bool = true,
  build~ : (@signal.Scope, @signal.NodeHandle) -> Unit = (_, _) => (),
) -> @widgets.ZoomPan {
  let view = @widgets.ZoomPan::new(f.scope, fitted~, loose~)
  f.ui.zoom_pan(
    f.scope,
    f.root,
    10UL,
    () => "Board",
    view,
    build,
    size=() => (20.0, 20.0),
    extent~,
    layout={
      ..@engine.LayoutStyle::default().with_w(Pt(200.0)).with_h(Pt(100.0)),
      flex_shrink: 0.0,
    },
  )
  |> ignore
  view
}

///|
test "an extent fits from below zero, and what is shown stays when it grows on any side" {
  let (f, _) = picture_fx()
  let extent = f.scope.signal(@nb.Rect::zero())
  let view = board_view(f, () => extent.get())
  f.picture_frames()
  // Nodes that come in later are still fitted.
  assert_true(view.is_fitted())
  extent.set(@nb.Rect::new(-300.0, -100.0, 400.0, 200.0))
  f.picture_frames()
  assert_eq(view.scale(), 0.5)
  assert_true(zoom_near(view.offset(), (150.0, 50.0)))
  assert_eq(view.visible_rect(), extent.get())
  let grown = [
    @nb.Rect::new(-500.0, -100.0, 600.0, 200.0),
    @nb.Rect::new(-500.0, -400.0, 600.0, 500.0),
    @nb.Rect::new(-500.0, -400.0, 1000.0, 500.0),
    @nb.Rect::new(-500.0, -400.0, 1000.0, 900.0),
  ]
  for r in grown {
    extent.set(r)
    f.picture_frames()
    assert_eq(view.scale(), 0.5)
    assert_true(zoom_near(view.offset(), (150.0, 50.0)))
    assert_false(view.is_fitted())
  }
  view.fit()
  assert_true(view.is_fitted())
  assert_eq(view.visible_rect(), grown[3])
  // Chosen by hand it holds as well, and a centre the user asked for is one of what was there.
  view.zoom_to(1.0)
  view.center()
  let at = view.offset()
  extent.set(@nb.Rect::new(-900.0, -400.0, 1400.0, 900.0))
  f.picture_frames()
  assert_true(zoom_near(view.offset(), at))
}

///|
test "a loose edge goes to the middle of the viewport and no farther, a firm one to its edge" {
  for loose in [true, false] {
    let (f, _) = picture_fx()
    let view = board_view(
      f,
      () => @nb.Rect::new(-300.0, -200.0, 600.0, 400.0),
      loose~,
      fitted=false,
    )
    f.picture_frames()
    let (x, y) = if loose { (100.0, 50.0) } else { (0.0, 0.0) }
    assert_true(view.pan_by(5000.0, 5000.0))
    assert_true(zoom_near(view.offset(), (300.0 + x, 200.0 + y)))
    assert_false(view.pan_by(1.0, 1.0))
    assert_true(view.pan_by(-5000.0, -5000.0))
    assert_true(
      zoom_near(view.offset(), (200.0 - x - 300.0, 100.0 - y - 200.0)),
    )
    assert_false(view.pan_by(-1.0, 0.0))
    // Content smaller than the viewport.
    view.zoom_to(0.1)
    assert_eq(view.pan_by(20.0, 0.0), loose)
  }
}

///|
test "show moves as little as it can, and zooms out only for what is too large" {
  let (f, _) = picture_fx()
  let view = board_view(
    f,
    () => @nb.Rect::new(-1000.0, -1000.0, 2000.0, 2000.0),
    fitted=false,
  )
  f.picture_frames()
  assert_true(zoom_near(view.offset(), (100.0, 50.0)))
  view.show(@nb.Rect::new(-20.0, -20.0, 40.0, 40.0))
  assert_true(zoom_near(view.offset(), (100.0, 50.0)))
  view.show(@nb.Rect::new(300.0, 0.0, 40.0, 20.0))
  // Its right edge is that of the viewport, and nothing moved up or down.
  assert_true(zoom_near(view.offset(), (200.0 - 340.0, 50.0)))
  // What touches an edge of the viewport is in view.
  view.show(@nb.Rect::new(140.0, -50.0, 40.0, 20.0))
  view.show(@nb.Rect::new(300.0, 30.0, 40.0, 20.0))
  assert_true(zoom_near(view.offset(), (200.0 - 340.0, 50.0)))
  assert_eq(view.scale(), 1.0)
  view.show(@nb.Rect::new(-400.0, -100.0, 800.0, 200.0))
  assert_eq(view.scale(), 0.25)
  assert_true(zoom_near(view.offset(), (100.0, 50.0)))
  let before = view.offset()
  for
    r in [
      @nb.Rect::new(0.0, 0.0, -5.0, 5.0),
      @nb.Rect::new((0.0 : Float) / 0.0, 0.0, 5.0, 5.0),
      @nb.Rect::new((0.0 : Float) / 0.0, 900.0, 5.0, 5.0),
      @nb.Rect::new(900.0, 0.0, (1.0 : Float) / 0.0, 5.0),
    ] {
    view.show(r)
    assert_true(zoom_near(view.offset(), before))
  }
}

///|
test "what lies outside the laid out content is drawn and pressed" {
  let (f, _) = picture_fx()
  let presses = Ref(0)
  let layer : Ref[@widgets.StrokeLayer?] = Ref(None)
  let view = board_view(
    f,
    () => @nb.Rect::new(-600.0, -600.0, 1200.0, 1200.0),
    fitted=false,
    build=(sc, page) => {
      layer.val = Some(
        f.ui.strokes(
          sc,
          page,
          () => {
            [
              @engine.Stroke::line(
                -500.0,
                -480.0,
                -400.0,
                -480.0,
                width=2.0,
                color=stroke_ink,
              ),
            ]
          },
          layout=@engine.LayoutStyle::default(),
        ),
      )
      let node = f.ui.button(sc, page, 11UL, () => "Go", () => presses.val += 1)
      f.driver
      .surface_ext()
      .bind_transform(node, () => {
        ..@engine.TransformStyle::default(),
        translate_x_pt: -450.0,
        translate_y_pt: -450.0,
      })
    },
  )
  f.picture_frames()
  // The 20 pt of content are far out of view then.
  view.show(@nb.Rect::new(-510.0, -500.0, 120.0, 90.0))
  f.picture_frames()
  let (x, y) = view.offset()
  assert_eq(
    layer.val
    .unwrap()
    .hit_window(Float::from_double(x - 450.0), Float::from_double(y - 480.0)),
    Some(0),
  )
  let quads = @engine.decode_packet(f.driver.staged_packet().unwrap()).quads
  // The box the strokes are drawn in, with half a width and 2 px on each side.
  assert_true(quads.iter().any(q => q.w == 106.0 && q.h == 6.0))
  let at = f.scene().accepted_node(f.scene().find_unique_by_key(11UL)).unwrap()
  let r = at.window_rect()
  assert_true(r.x > 0.0 && r.y > 0.0 && r.x + r.w < 200.0)
  f.drag((r.x + 5.0, r.y + 5.0), (r.x + 5.0, r.y + 5.0))
  assert_eq(presses.val, 1)
}

///|
test "what an extent moved by shrinking stays there when it grows back" {
  let (f, _) = picture_fx()
  let wide = @nb.Rect::new(-1000.0, -1000.0, 2000.0, 2000.0)
  let extent = f.scope.signal(wide)
  let view = board_view(f, () => extent.get(), fitted=false)
  f.picture_frames()
  // The loose right edge in the middle of the viewport, then half of the board goes.
  view.pan_by(-5000.0, 0.0) |> ignore
  extent.set(@nb.Rect::new(-1000.0, -1000.0, 1000.0, 2000.0))
  f.picture_frames()
  let moved = view.offset()
  assert_true(zoom_near(moved, (100.0, 50.0)))
  extent.set(wide)
  f.picture_frames()
  assert_true(zoom_near(view.offset(), moved))
  // At the smallest scale of a large board, which a smaller one does not go down to.
  view.zoom_to(0.05)
  assert_eq(view.scale(), 0.05)
  extent.set(@nb.Rect::new(-500.0, -500.0, 1000.0, 1000.0))
  f.picture_frames()
  assert_eq(view.scale(), 0.1)
  let moved = view.offset()
  extent.set(wide)
  f.picture_frames()
  assert_eq((view.scale(), view.offset()), (0.1, moved))
}

///|
test "a handler can grow the extent and fit or show what is new at once" {
  let (f, _) = picture_fx()
  let extent = f.scope.signal(@nb.Rect::new(0.0, 0.0, 200.0, 100.0))
  let view = board_view(f, () => extent.get())
  f.picture_frames()
  let graph = f.scope.graph()
  let far = @nb.Rect::new(700.0, 300.0, 100.0, 50.0)
  graph.batch(() => {
    extent.set(@nb.Rect::new(0.0, 0.0, 800.0, 400.0))
    view.show(far)
  })
  f.picture_frames()
  let r = view.visible_rect()
  assert_true(r.x <= far.x && r.x + r.w >= far.x + far.w)
  assert_true(r.y <= far.y && r.y + r.h >= far.y + far.h)
  graph.batch(() => {
    extent.set(@nb.Rect::new(-800.0, 0.0, 1600.0, 400.0))
    view.fit()
  })
  f.picture_frames()
  assert_true(view.is_fitted())
  assert_eq(view.visible_rect(), extent.get())
}
