///|
test "Ui fills draw in an app that installs no extension of its own" {
  let stops : Array[@nb.Stop] = [
    { offset: 0.0, color: @nb.Color::rgb(255, 0, 0), },
    { offset: 1.0, color: @nb.Color::rgb(0, 0, 255), },
  ]
  let f = fx()
  let host = @signal.SurfaceHost::new(@engine.MockPixelPort::new())
  let shown = f.scope.signal(false)
  let box = (key : UInt64, fill : () -> @engine.BoxFill) => {
    f.ui.surface(
      f.scope,
      f.root,
      key~,
      layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
      paint=p => {
        ..@engine.PaintStyle::default(),
        bg: p.accent,
        fill: if shown.get() {
          fill()
        } else {
          @engine.BoxFill::none()
        },
      },
    )
    |> ignore
  }
  box(2UL, () => f.ui.gradient(Linear(90, stops)))
  box(3UL, () => f.ui.stripes(2, 4, @nb.Color::rgb(0, 0, 0)))
  f.driver.set_surface_host(Some(host))
  assert_true(skeleton_frame(f).is_empty())
  assert_true(f.driver.frame_ext_hook() is None)
  // The first fill comes in a frame of a window that has drawn without an extension until now.
  shown.set(true)
  assert_true(
    skeleton_frame(f)
    is [FillQuad(_, Linear(_, _, _), _), FillQuad(_, Stripes(_, _, _), _)],
  )
  assert_false(f.driver.needs_frame() || f.driver.ext_needs_frame())
}

///|
test "a Ui fill mounted before the window has a host draws once it has one" {
  let f = fx()
  f.ui.surface(
    f.scope,
    f.root,
    key=2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
    paint=p => {
      ..@engine.PaintStyle::default(),
      fill: f.ui.stripes(2, 4, p.accent),
    },
  )
  |> ignore
  f.driver.set_surface_host(
    Some(@signal.SurfaceHost::new(@engine.MockPixelPort::new())),
  )
  assert_true(skeleton_frame(f) is [FillQuad(_, Stripes(_, _, _), _)])
}
