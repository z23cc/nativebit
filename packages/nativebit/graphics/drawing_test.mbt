///|
fn drawing_window() -> (@widgets.Ui, @signal.NodeHandle, @engine.MockPixelPort) {
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let root = driver.mount_root(1UL).unwrap()
  let port = @engine.MockPixelPort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  (
    @widgets.Ui::new(driver, root.scope(), palette=@widgets.Palette::light()),
    root,
    port,
  )
}

///|
fn draw_frame(
  ui : @widgets.Ui,
  scale~ : Float = 1,
  shaper~ : @engine.DeterministicMetricsShaper = @engine.DeterministicMetricsShaper::new(),
) -> Unit raise {
  let result = ui.driver.frame_ext(
    shaper,
    viewport_w=160,
    viewport_h=100,
    scale~,
  )
  assert_true(result is (Staged(Accepted) | Unchanged))
}

///|
test "drawing writes the node surface in points and coalesces changes while hidden" {
  let (ui, root, port) = drawing_window()
  let sc = root.scope()
  let level = sc.signal(17)
  let hidden = sc.signal(false)
  let seen = []
  let node = @graphics.drawing(
    ui,
    sc,
    root,
    (c, w, h) => {
      seen.push((w, h, c.bitmap.width_px, c.bitmap.height_px))
      let path = @vector.Path::new()
      path.rect({ x: 0, y: 0, w: w / 2, h, })
      c.fill(path, Solid(@nb.Color::rgb(level.get(), 0, 0)))
    },
    alt="level",
    layout=@engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(20)),
  )
  node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if hidden.get() {
        0
      } else {
        1
      },
    })
  })
  let surface = () => ui.driver.scene().node_surface(node.id()).unwrap().surface
  draw_frame(ui)
  draw_frame(ui)
  assert_eq(seen, [(40.0, 20.0, 40, 20)])
  assert_eq(port.upload_count(), 1)
  assert_eq(
    port.pixel(surface(), 19, 19),
    Some((b'\x00', b'\x00', b'\x11', b'\xff')),
  )
  level.set(34)
  draw_frame(ui)
  assert_eq(port.pixel(surface(), 19, 19).unwrap().2, b'\x22')
  draw_frame(ui, scale=2)
  assert_eq(seen, [
    (40.0, 20.0, 40, 20),
    (40.0, 20.0, 40, 20),
    (40.0, 20.0, 80, 40),
  ])
  assert_eq(port.pixel(surface(), 39, 39).unwrap().2, b'\x22')
  assert_eq(port.pixel(surface(), 40, 39).unwrap().3, b'\x00')
  hidden.set(true)
  draw_frame(ui, scale=2)
  level.set(42)
  draw_frame(ui, scale=2)
  level.set(51)
  draw_frame(ui, scale=2)
  assert_eq(seen.length(), 3)
  hidden.set(false)
  draw_frame(ui, scale=2)
  assert_eq(seen.length(), 4)
  assert_eq(port.pixel(surface(), 39, 39).unwrap().2, b'\x33')
}

///|
test "SVG currentColor follows the palette without changing the source" {
  let (ui, root, port) = drawing_window()
  let icon = @vector.parse_svg(
    (
      #|<svg viewBox="0 0 8 8"><rect width="8" height="8" fill="currentColor"/></svg>
    ),
  )
  let node = @graphics.svg(
    ui,
    root.scope(),
    root,
    () => icon,
    alt="sample",
    layout=@engine.LayoutStyle::default().with_w(Pt(24)).with_h(Pt(24)),
  )
  for palette in [@widgets.Palette::light(), @widgets.Palette::dark()] {
    ui.palette.set(palette)
    draw_frame(ui)
    let surface = ui.driver.scene().node_surface(node.id()).unwrap().surface
    let (b, g, r, a) = port.pixel(surface, 12, 12).unwrap()
    let ink = palette.text_primary
    assert_eq(
      (r.to_int(), g.to_int(), b.to_int(), a.to_int()),
      (ink.r(), ink.g(), ink.b(), ink.a()),
    )
  }
}

///|
test "a drawing finds late host outlines and reuses the label at another position" {
  let (ui, root, port) = drawing_window()
  let labels = @graphics.text_cache(ui.driver)
  assert_true(
    (Ok(labels.measure("a", size=10)) catch { e => Err(e) })
    is Err(@vector.NoOutlines),
  )
  let mut calls = 0
  ui.driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(port, outlines=(_, _, _, _) => {
        calls += 1
        [
          10, 8, 2, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 5, 0, 0, 0, 1, 5, 0, 1, 5, -5,
          1, 0, -5, 4, 0, 0,
        ]
      }),
    ),
  )
  let x = root.scope().signal(1.0)
  let node = @graphics.drawing(
    ui,
    root.scope(),
    root,
    (c, _, _) => {
      let label = labels.measure("a", size=10) catch { _ => return }
      c.text(label, x.get(), 10, Solid(@nb.Color::rgb(0, 0, 0)))
    },
    alt="a",
    layout=@engine.LayoutStyle::default().with_w(Pt(40)).with_h(Pt(20)),
  )
  let surface = () => ui.driver.scene().node_surface(node.id()).unwrap().surface
  draw_frame(ui)
  assert_eq(port.pixel(surface(), 2, 8).unwrap().3, b'\xff')
  x.set(20)
  draw_frame(ui)
  assert_eq(port.pixel(surface(), 21, 8).unwrap().3, b'\xff')
  assert_eq(calls, 1)
}
