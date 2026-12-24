///|
fn settle_image(driver : @signal.SceneDriver) -> Unit {
  for _ in 0..<3 {
    canvas_frame(driver) |> ignore
  }
}

///|
test "revisiting an old picture moves it ahead of newer unused entries" {
  let (driver, root, pixels) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
  let file = png(8, 4)
  let cost = 8L * 4L * 12L + file.length().to_int64()
  let cache = @signal.ImageCache::new(budget_bytes=cost * 2L)
  let key = root.scope().signal("a")
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let status = driver.bind_image(node, () => Data(key.get(), file), cache~)
  for
    (name, decodes) in [
      ("a", 1),
      ("b", 2),
      ("a", 2),
      ("c", 3),
      ("a", 3),
      ("b", 4),
    ] {
    key.set(name)
    settle_image(driver)
    assert_true(status() is Shown(_))
    assert_eq(images.decode_count(), decodes)
    assert_true(cache.used_bytes() <= cost * 2L)
  }
  let pinned = driver.scene().node_surface(node.id()).unwrap().surface
  for i in 3UL..<=4UL {
    let extra = image_box(driver, root.scope(), i)
    assert_true(root.append(extra))
    driver.bind_image(extra, () => Data(i.to_string(), file), cache~) |> ignore
  }
  settle_image(driver)
  assert_eq(cache.used_bytes(), cost * 3L)
  assert_eq(pixels.live_count(), 3)
  assert_true(pixels.pixel(pinned, 0, 0) is Some(_))
}

///|
test "only the first loader answer counts and a late result cannot revive an unmounted node" {
  let (driver, root, pixels) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
  let scope = root.scope().child()
  let key = scope.signal("first")
  let node = image_box(driver, scope, 2UL)
  assert_true(root.append(node))
  let answers : Array[(Result[Bytes, String]) -> Unit] = []
  let cache = @signal.ImageCache::new(budget_bytes=0L)
  let status = driver.bind_image(
    node,
    () => Load(key.get(), done => answers.push(done)),
    cache~,
  )
  settle_image(driver)
  answers[0](Ok(png(7, 3)))
  answers[0](Err("too late"))
  settle_image(driver)
  assert_eq(status(), Shown({ width_px: 7, height_px: 3, frames: 1, }))
  key.set("second")
  settle_image(driver)
  assert_eq(status(), Loading(None))
  assert_eq(answers.length(), 2)
  scope.dispose()
  answers[1](Ok(png(2, 2)))
  settle_image(driver)
  assert_eq(images.decode_count(), 1)
  assert_eq((images.open_count(), pixels.live_count()), (0, 0))
  assert_false(driver.pictures_pending())
}

///|
priv struct OpenProbe {
  mut opens : Int32
}

///|
impl @engine.ImagePort for OpenProbe with fn open(self, _, _) {
  self.opens += 1
  0
}

///|
impl @engine.ImagePort for OpenProbe with fn decode(_, _, frame~, max_side~) {
  ignore((frame, max_side))
}

///|
impl @engine.ImagePort for OpenProbe with fn poll(_, _) {
  Pending
}

///|
impl @engine.ImagePort for OpenProbe with fn pixels(_, _) {
  None
}

///|
impl @engine.ImagePort for OpenProbe with fn close(_, _) {
  ()
}

///|
test "a tiny file claiming 65535 by 65535 pixels never reaches ImagePort.open" {
  let (driver, root, pixels) = canvas_window()
  let images = OpenProbe::{ opens: 0, }
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let status = driver.bind_image(node, () => Data("huge", png(65535, 65535)))
  settle_image(driver)
  assert_eq(status(), Failed(TooLarge(65535, 65535)))
  assert_eq((images.opens, pixels.create_count()), (0, 0))
}

///|
test "a finite GIF stops at the last frame of the last repetition" {
  let (driver, root, pixels) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  driver.bind_image(node, () => Data("twice", gif([5, 5, 5], loops=1)))
  |> ignore
  for
    (ms, expected) in [
      (1000UL, 0),
      (1050UL, 1),
      (1100UL, 2),
      (1150UL, 0),
      (1200UL, 1),
      (1250UL, 2),
      (5000UL, 2),
    ] {
    driver.set_frame_time_ns(ms * 1_000_000UL)
    settle_image(driver)
    let surface = driver.scene().node_surface(node.id()).unwrap().surface
    assert_eq(pixels.pixel(surface, 0, 0).unwrap().0.to_int(), expected)
  }
  assert_eq(images.decode_count(), 6)
  assert_eq(images.open_count(), 0)
  assert_eq(driver.picture_wait_ms(-1), -1)
  assert_false(driver.ext_needs_frame())
}

///|
test "a clipped animation has no deadline or uploads until scrolled into view" {
  let (driver, root, pixels) = canvas_window()
  let images = @engine.MockImagePort::new()
  let reduced = Ref(false)
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(pixels, images~, reduced_motion=() => reduced.val),
    ),
  )
  let clip = picture_scroller(driver, root)
  let node = @signal.NodeHandle::box(root.scope(), driver.scene(), 2UL, layout={
    ..canvas_box(40.0, 20.0),
    flex_shrink: 0.0,
  })
  assert_true(clip.append(node))
  driver.bind_image(node, () => Data("gif", gif([5, 5], loops=0))) |> ignore
  let at = fn(ms : UInt64) {
    driver.set_frame_time_ns(ms * 1_000_000UL)
    settle_image(driver)
  }
  at(1000UL)
  assert_eq(driver.picture_wait_ms(-1), -1)
  driver.scene().set_scroll_offset(clip.id(), 0.0, 20.0)
  at(1100UL)
  assert_eq(driver.picture_wait_ms(-1), 50)
  at(1150UL)
  let uploads = pixels.upload_count()
  assert_eq(uploads, 2)
  driver.scene().set_scroll_offset(clip.id(), 0.0, 0.0)
  at(1160UL)
  at(5000UL)
  assert_eq(driver.picture_wait_ms(-1), -1)
  assert_eq(pixels.upload_count(), uploads)
  reduced.val = true
  driver.scene().set_scroll_offset(clip.id(), 0.0, 20.0)
  at(6000UL)
  assert_eq(pixels.upload_count(), uploads)
  assert_eq(driver.picture_wait_ms(-1), -1)
  reduced.val = false
  assert_true(driver.ext_needs_frame())
  at(7000UL)
  assert_eq(pixels.upload_count(), uploads + 1)
}
