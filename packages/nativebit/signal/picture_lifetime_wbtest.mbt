///|
test "a thousand canvas and animation mounts release their nodes, tickets and surfaces" {
  let driver = SceneDriver::new(Graph::new(), viewport_w=80.0, viewport_h=40.0)
  let root = driver.mount_root(1UL).unwrap()
  let pixels = @engine.MockPixelPort::new()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(SurfaceHost::new(pixels, images~)))
  // No warm entries: each unmount must return both surfaces immediately.
  let cache = ImageCache::new(budget_bytes=0L)
  let board = driver.picture_board()
  let frame = b"\x2c\x00\x00\x00\x00\x02\x00\x01\x00\x00\x02\x02\x04\x0a\x00"
  let gif = b"GIF89a\x02\x00\x01\x00\x00\x00\x00" + frame + frame + b"\x3b"
  let shaper = @engine.DeterministicMetricsShaper::new()
  let step = fn() {
    ignore(
      driver.frame_ext(
        shaper,
        viewport_w=80,
        viewport_h=40,
        clear_color=@nb.Color::transparent(),
      ),
    )
  }
  let layout = @engine.LayoutStyle::default().with_w(Pt(8.0)).with_h(Pt(4.0))
  let initial = root.scope().child_count()
  for _ in 0..<1000 {
    let scope = root.scope().child()
    let canvas = driver.canvas(scope, 2UL, size => size.buffer(), layout~)
    let image = NodeHandle::box(scope, driver.scene(), 3UL, layout~)
    assert_true(root.append(canvas) && root.append(image))
    let status = driver.bind_image(image, () => Data("gif", gif), cache~)
    step()
    step()
    assert_true(status() is Shown(_))
    assert_eq((pixels.live_count(), images.open_count()), (2, 1))
    scope.dispose()
    step()
    assert_eq((pixels.live_count(), images.open_count()), (0, 0))
    assert_eq(board.pictures.length(), 0)
    assert_eq((board.works.length(), cache.windows.length()), (0, 0))
    assert_eq(cache.length(), 0)
    assert_eq(root.scope().child_count(), initial)
  }
}
