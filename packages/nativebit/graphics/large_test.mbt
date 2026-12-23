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
  assert_true(out is Staged(_))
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
