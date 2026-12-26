///|
test "a reduced drawing keeps its pixels out of sight only when asked to" {
  for keep in [false, true] {
    let (ui, root, _) = drawing_window()
    let port = @engine.MockPixelPort::new(max_size=20000)
    ui.driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
    let sc = root.scope()
    let shown = sc.signal(true)
    let paint = sc.signal(0)
    let seen = []
    let node = @graphics.drawing(
      ui,
      sc,
      root,
      (canvas, _, _) => {
        paint.get() |> ignore
        seen.push(canvas.bitmap.bytes)
      },
      alt="",
      keep~,
      layout={
        ..@engine.LayoutStyle::default().with_w(Pt(16385)).with_h(Pt(2)),
        flex_shrink: 0,
      },
    )
    node.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        opacity: if shown.get() {
          1
        } else {
          0
        },
      })
    })
    draw_frame(ui)
    shown.set(false)
    draw_frame(ui)
    assert_eq(port.live_count(), if keep { 1 } else { 0 })
    shown.set(true)
    paint.set(1)
    draw_frame(ui)
    assert_eq(seen.length(), 2)
    assert_eq(physical_equal(seen[0], seen[1]), keep)
  }
}

///|
test "drawing renders a 3008 by 1692 point window at 2x without aborting" {
  let (ui, root, port) = drawing_window()
  let logical = []
  let node = @graphics.drawing(
    ui,
    root.scope(),
    root,
    (canvas, w, h) => {
      logical.push((w, h))
      let path = @vector.Path::new()
      path.rect({ x: 0, y: 0, w, h, })
      canvas.fill(path, Solid(@nb.Color::rgb(1, 2, 3)))
    },
    alt="",
    layout=@engine.LayoutStyle::default().with_w(Pt(3008)).with_h(Pt(1692)),
  )
  let out = ui.driver.frame_ext(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=3008,
    viewport_h=1692,
    scale=2,
  )
  assert_true(out is Staged(Accepted))
  assert_eq(port.upload_count(), 1)
  let surface = ui.driver.scene().node_surface(node.id()).unwrap().surface
  assert_eq(logical, [(3008.0, 1692.0)])
  let (w, h) = @engine.SurfacePort::size_px(port, surface).unwrap()
  assert_eq((w, h), @vector.Bitmap::fit_size(6016, 3384))
  assert_true(w < 6016 && h < 3384 && w * h <= 16_777_216)
  assert_eq(
    port.pixel(surface, w - 1, h - 1),
    Some((b'\x03', b'\x02', b'\x01', b'\xff')),
  )
}
