///|
#cfg(platform="windows")
test "a mounted card exports transparent margins and ink under a floating toolbar" {
  let app = AppContext::new_warp()
  defer app.destroy()
  let driver = @signal.SceneDriver::new(@signal.Graph::new())
  let sc = driver.root_scope()
  let scene = driver.scene()
  let layout = @engine.LayoutStyle::default().with_w(Pt(32)).with_h(Pt(24))
  let root = driver.mount_root(1UL, layout~).unwrap()
  root.bind_paint(() => {
    Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 255, 0), })
  })
  let card = @signal.NodeHandle::box(
    sc,
    scene,
    2UL,
    layout=layout
      .with_absolute(left=Pt(4), top=Pt(3))
      .with_w(Pt(16))
      .with_h(Pt(12)),
  )
  let red = @signal.NodeHandle::box(
    sc,
    scene,
    3UL,
    layout=layout
      .with_absolute(left=Pt(2), top=Pt(2))
      .with_w(Pt(6))
      .with_h(Pt(4)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(255, 0, 0), },
  )
  let bar = @signal.NodeHandle::box(
    sc,
    scene,
    4UL,
    layout=layout.with_absolute(left=Pt(0), top=Pt(0), z=1),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 0, 255), },
  )
  assert_true(root.append(card) && card.append(red) && root.append(bar))
  driver.frame(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=32,
    viewport_h=24,
  )
  |> ignore
  let target = OffscreenTarget::new(app, 32, 24)
  defer target.destroy()
  let (base, side, _) = scene.encode_ext(
    32,
    24,
    1,
    @nb.Color::transparent(),
    app.caps(),
  )
  assert_true(target.submit_packet_ext(base, side) is Accepted)
  assert_eq(target.read_pixel(4, 3), @nb.Color::rgb(0, 0, 255))
  let before = scene.frame_id()
  let reader = app.node_reader()
  guard card.capture(reader~, scale=2) is Ok(result) else { fail("capture") }
  assert_eq((result.width_px, result.height_px), (32, 24))
  assert_eq(result.pixels[3], b'\x00')
  let at = result.stride * 5 + 5 * 4
  assert_eq(result.pixels[at + 2], b'\xff')
  assert_eq(result.pixels[at + 3], b'\xff')
  assert_eq(result.pixels[20 * result.stride + 5 * 4 + 3], b'\x00')
  assert_eq(scene.frame_id(), before)
}
