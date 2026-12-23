///|
fn image_window(
  budget_bytes? : Int64,
  caps~ : UInt32 = @engine.host_cap_all,
) -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @engine.MockPixelPort,
  @engine.MockImagePort,
  @signal.ImageCache,
) {
  let (driver, root, pixels) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(pixels, images~, caps~)),
  )
  (driver, root, pixels, images, @signal.ImageCache::new(budget_bytes?))
}

///|
test "a cache made for one page is freed with the page" {
  let (driver, root, pixels, images, _) = image_window()
  for _ in 0..<100 {
    let page = root.scope().child()
    let cache = @signal.ImageCache::new()
    let node = image_box(driver, page, 2UL)
    assert_true(root.append(node))
    let status = driver.bind_image(node, () => Data("a", png(8, 4)), cache~)
    settle_image(driver)
    assert_true(status() is Shown(_))
    page.dispose()
    settle_image(driver)
    assert_eq((pixels.live_count(), images.open_count()), (0, 0))
    // Only the file, for as long as someone holds the cache.
    assert_eq(cache.used_bytes(), 33L)
  }
}

///|
test "a file that replaces a picture gives the old surface back, even a broken one" {
  let (driver, root, pixels, _, cache) = image_window()
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  cache.put("a", png(8, 4))
  let status = driver.bind_image(node, () => Key("a"), cache~)
  settle_image(driver)
  assert_eq(pixels.live_count(), 1)
  cache.put("a", b"junk")
  settle_image(driver)
  assert_eq(status(), Failed(UnknownFormat))
  assert_eq(pixels.live_count(), 0)
  driver.set_surface_host(None)
  assert_eq(pixels.live_count(), 0)
}

///|
test "the last window takes the surface of a picture replaced after its node went" {
  let (driver, root, pixels, _, cache) = image_window()
  let page = root.scope().child()
  let node = image_box(driver, page, 2UL)
  assert_true(root.append(node))
  cache.put("a", png(8, 4))
  driver.bind_image(node, () => Key("a"), cache~) |> ignore
  settle_image(driver)
  page.dispose()
  cache.put("a", png(8, 6))
  driver.set_surface_host(None)
  assert_eq(pixels.live_count(), 0)
  // The next window's port starts its ids over; the cache must not touch them.
  let (driver, root, pixels) = canvas_window()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(pixels, images=@engine.MockImagePort::new())),
  )
  let canvas = driver.canvas(
    root.scope(),
    2UL,
    size => size.buffer(),
    layout=canvas_box(10.0, 10.0),
  )
  assert_true(root.append(canvas))
  canvas_frame(driver) |> ignore
  let node = image_box(driver, root.scope(), 3UL)
  assert_true(root.append(node))
  driver.bind_image(node, () => Key("a"), cache~) |> ignore
  settle_image(driver)
  assert_eq((pixels.live_count(), pixels.create_count()), (2, 2))
}

///|
test "an answer to a request nobody waits for does not reach the next one" {
  let (driver, root, _, _, cache) = image_window(budget_bytes=0L)
  let key = root.scope().signal("a")
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let answers : Array[(Result[Bytes, String]) -> Unit] = []
  let status = driver.bind_image(
    node,
    () => Load(key.get(), done => answers.push(done)),
    cache~,
  )
  settle_image(driver)
  key.set("b")
  settle_image(driver)
  key.set("a")
  settle_image(driver)
  assert_eq(answers.length(), 3)
  answers[0](Err("late"))
  settle_image(driver)
  answers[2](Ok(png(8, 4)))
  settle_image(driver)
  assert_true(status() is Shown(_))
  assert_false(driver.pictures_pending())
}

///|
test "a load nobody waits for is forgotten, and a new node asks again" {
  let (driver, root, _, _, cache) = image_window(budget_bytes=0L)
  let asked = Ref(0)
  for i in 0..<100 {
    let page = root.scope().child()
    let node = image_box(driver, page, 2UL)
    assert_true(root.append(node))
    driver.bind_image(node, () => Load("k", _ => asked.val += 1), cache~)
    |> ignore
    settle_image(driver)
    assert_eq(asked.val, i + 1)
    page.dispose()
    settle_image(driver)
    assert_eq(cache.length(), 0)
  }
}

///|
test "a removed picture goes with its last node" {
  let (driver, root, pixels, _, cache) = image_window()
  let key = root.scope().signal("a")
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  cache.put("a", png(8, 4))
  cache.put("b", png(8, 4))
  let status = driver.bind_image(node, () => Key(key.get()), cache~)
  settle_image(driver)
  cache.remove("a")
  settle_image(driver)
  assert_true(status() is Shown(_))
  key.set("b")
  settle_image(driver)
  assert_eq(pixels.live_count(), 1)
  key.set("a")
  settle_image(driver)
  assert_true(status() is Failed(NotLoaded(_)))
}

///|
test "removing a key while it loads still answers the node that waits for it" {
  let (driver, root, _, _, cache) = image_window()
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let answers : Array[(Result[Bytes, String]) -> Unit] = []
  let status = driver.bind_image(
    node,
    () => Load("a", done => answers.push(done)),
    cache~,
  )
  settle_image(driver)
  cache.remove("a")
  answers[0](Ok(png(8, 4)))
  settle_image(driver)
  assert_true(status() is Shown(_))
}

///|
test "animation frames share the decode lanes with first frames" {
  let (driver, root, _, images, cache) = image_window()
  for i in 0..<8 {
    let node = image_box(driver, root.scope(), (i + 2).to_uint64())
    assert_true(root.append(node))
    driver.bind_image(
      node,
      () => Data(i.to_string(), gif([3, 3, 3], loops=0)),
      cache~,
    )
    |> ignore
  }
  let at = fn(ms : UInt64) {
    driver.set_frame_time_ns(ms * 1_000_000UL)
    for _ in 0..<6 {
      canvas_frame(driver) |> ignore
    }
  }
  at(1000UL)
  images.hold()
  let before = images.decode_count()
  at(1040UL)
  at(1080UL)
  assert_eq(images.decode_count() - before, 4)
  // Those without a lane have nothing to do and nothing to wait for.
  assert_false(driver.ext_needs_frame())
  assert_eq(driver.picture_wait_ms(-1), -1)
  images.finish()
  at(1120UL)
  assert_true(images.decode_count() - before >= 8)
}

///|
test "rows out of sight decode nothing and hold no surface" {
  let (driver, root, pixels, images, cache) = image_window(budget_bytes=1024L)
  let clip = picture_scroller(driver, root)
  for i in 0..<1000 {
    let node = @signal.NodeHandle::box(
      root.scope(),
      driver.scene(),
      (i + 100).to_uint64(),
      layout={ ..canvas_box(40.0, 20.0), flex_shrink: 0.0, },
    )
    assert_true(clip.append(node))
    driver.bind_image(node, () => Data(i.to_string(), png(8, 4)), cache~)
    |> ignore
  }
  settle_image(driver)
  assert_eq((images.decode_count(), pixels.live_count()), (0, 0))
  assert_false(driver.ext_needs_frame())
  assert_false(driver.pictures_pending())
  driver.scene().set_scroll_offset(clip.id(), 0.0, 20.0)
  settle_image(driver)
  assert_eq((images.decode_count(), pixels.live_count()), (1, 1))
}

///|
test "a picture scrolled away gives its surface to the budget and keeps its size" {
  let (driver, root, pixels, images, cache) = image_window(budget_bytes=500L)
  let clip = picture_scroller(driver, root)
  let row = fn(i : Int32) {
    let node = @signal.NodeHandle::box(
      root.scope(),
      driver.scene(),
      (i + 100).to_uint64(),
      layout={ ..canvas_box(40.0, 20.0), flex_shrink: 0.0, },
    )
    clip.append(node) |> ignore
    (node, driver.bind_image(node, () => Data("\{i}", png(8, 4)), cache~))
  }
  let (first, status) = row(0)
  let (second, _) = row(1)
  let to = fn(y : Float) {
    driver.scene().set_scroll_offset(clip.id(), 0.0, y)
    settle_image(driver)
  }
  to(20.0)
  let shown = status()
  assert_true(shown is Shown(_))
  to(40.0)
  assert_eq(pixels.live_count(), 1)
  assert_true(driver.scene().node_surface(first.id()) is None)
  assert_true(driver.scene().node_surface(second.id()) is Some(_))
  assert_eq(status(), shown)
  assert_false(driver.ext_needs_frame())
  let decodes = images.decode_count()
  to(20.0)
  assert_eq(images.decode_count(), decodes + 1)
  assert_eq(pixels.live_count(), 1)
  assert_true(driver.scene().node_surface(first.id()) is Some(_))
  assert_eq(status(), shown)
}

///|
test "a window that shows a picture protects it from another window's budget" {
  let cache = @signal.ImageCache::new(budget_bytes=500L)
  let pixels = @engine.MockPixelPort::new()
  let images = @engine.MockImagePort::new()
  let open = fn(key : String) {
    let (driver, root, _) = canvas_window()
    driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
    let node = image_box(driver, root.scope(), 2UL)
    root.append(node) |> ignore
    driver.bind_image(node, () => Data(key, png(8, 4)), cache~) |> ignore
    settle_image(driver)
    (driver, node)
  }
  let (one, node) = open("a")
  let (two, _) = open("b")
  settle_image(two)
  let surface = one.scene().node_surface(node.id()).unwrap().surface
  assert_true(@engine.SurfacePort::is_alive(pixels, surface))
  assert_eq(pixels.live_count(), 2)
}

///|
test "an unrelated transform does not play an animation nobody sees" {
  let (driver, root, pixels, _, cache) = image_window()
  let clip = picture_scroller(driver, root)
  let node = @signal.NodeHandle::box(root.scope(), driver.scene(), 20UL, layout={
    ..canvas_box(40.0, 20.0),
    flex_shrink: 0.0,
  })
  assert_true(clip.append(node))
  driver.bind_image(node, () => Data("g", gif([3, 3], loops=0)), cache~)
  |> ignore
  let other = image_box(driver, root.scope(), 21UL)
  assert_true(root.append(other))
  driver
  .surface_ext()
  .bind_transform(other, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: 1.0,
  })
  for ms in [1000UL, 1030UL, 1060UL] {
    driver.set_frame_time_ns(ms * 1_000_000UL)
    settle_image(driver)
  }
  assert_eq(driver.picture_wait_ms(-1), -1)
  assert_eq(pixels.upload_count(), 0)
}

///|
test "a window that cannot show surfaces says so and stays idle" {
  // From the start.
  let (driver, root, pixels, images, cache) = image_window(caps=0U)
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let status = driver.bind_image(
    node,
    () => Data("g", gif([3, 3], loops=0)),
    cache~,
  )
  settle_image(driver)
  assert_eq(status(), Failed(Unavailable))
  assert_eq((pixels.create_count(), images.decode_count()), (0, 0))
  assert_eq(driver.picture_wait_ms(-1), -1)
  assert_false(driver.ext_needs_frame() || driver.pictures_pending())
  // After it refused them.
  let (driver, root, pixels, images, cache) = image_window()
  let node = image_box(driver, root.scope(), 2UL)
  let canvas = driver.canvas(
    root.scope(),
    3UL,
    size => size.buffer(),
    layout=canvas_box(10.0, 10.0),
  )
  assert_true(root.append(node) && root.append(canvas))
  let status = driver.bind_image(
    node,
    () => Data("g", gif([3, 3], loops=0)),
    cache~,
  )
  driver.set_frame_time_ns(1_000_000_000UL)
  settle_image(driver)
  assert_true(status() is Shown(_))
  driver.scene().mark_dirty(@engine.dirty_paint)
  assert_true(canvas_frame(driver, answer=UnsupportedFeature) is Staged(_))
  driver.set_frame_time_ns(2_000_000_000UL)
  settle_image(driver)
  assert_eq(status(), Failed(Unavailable))
  assert_eq((pixels.live_count(), images.open_count()), (0, 0))
  assert_eq(driver.picture_wait_ms(-1), -1)
  assert_false(driver.ext_needs_frame() || driver.pictures_pending())
}

///|
test "a surface bound before the host attaches is in the first packet" {
  let (driver, root, pixels) = canvas_window()
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let surface = @engine.PixelPort::create(pixels, 4, 4).unwrap()
  driver
  .surface_ext()
  .bind_surface(node, () => {
    Some({ surface, fit: Stretch, straight_alpha: true, })
  })
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  assert_true(canvas_frame(driver) is Staged(_))
  assert_true(driver.staged_ext_packet() is Some({ sidecar: Some(_), .. }))
}

///|
test "a canvas too large for a surface sleeps until what it reads changes" {
  let (driver, root, pixels) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let wide = root.scope().signal(20000)
  let draws = Ref(0)
  let node = driver.canvas(
    root.scope(),
    2UL,
    _ => {
      draws.val += 1
      @engine.PixelBuffer::new(wide.get(), 1).unwrap()
    },
    layout=canvas_box(10.0, 10.0),
  )
  assert_true(root.append(node))
  settle_image(driver)
  assert_eq((draws.val, pixels.live_count()), (1, 0))
  assert_false(driver.ext_needs_frame())
  wide.set(20)
  settle_image(driver)
  assert_eq((draws.val, pixels.live_count()), (2, 1))
  assert_false(driver.ext_needs_frame())
}

///|
test "a node too large for a surface gives its own back and sleeps until it fits" {
  let (driver, root, _) = canvas_window()
  let pixels = @engine.MockPixelPort::new(max_size=64)
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let side = root.scope().signal(10.0F)
  let draws = Ref(0)
  let node = driver.canvas(root.scope(), 2UL, size => {
    draws.val += 1
    size.buffer()
  })
  node.bind_layout(() => canvas_box(side.get(), 10.0))
  assert_true(root.append(node))
  for (w, drawn, live) in [(10.0F, 1, 1), (65.0F, 1, 0), (64.0F, 2, 1)] {
    side.set(w)
    settle_image(driver)
    assert_eq((draws.val, pixels.live_count()), (drawn, live))
    assert_false(driver.ext_needs_frame())
  }
}

///|
/// A PNG with EXIF data, which only the decoder reads.
fn exif_png(w : Int32, h : Int32) -> Bytes {
  png(w, h) + b"\x00\x00\x00\x01eXIfxabcd"
}

///|
test "out of sight, only a size the header cannot tell is decoded" {
  let (driver, root, pixels, images, cache) = image_window(budget_bytes=100L)
  let clip = picture_scroller(driver, root)
  let bind = fn(key : UInt64, file : Bytes, auto_size : Bool) {
    let node = @signal.NodeHandle::box(root.scope(), driver.scene(), key, layout={
      ..canvas_box(40.0, 20.0),
      flex_shrink: 0.0,
    })
    clip.append(node) |> ignore
    driver.bind_image(
      node,
      () => Data(key.to_string(), file),
      cache~,
      auto_size~,
    )
  }
  let info : @signal.ImageInfo = { width_px: 8, height_px: 4, frames: 1, }
  let plain = bind(20UL, png(8, 4), true)
  let fixed = bind(21UL, exif_png(8, 4), false)
  settle_image(driver)
  assert_eq(images.decode_count(), 0)
  assert_eq(plain(), Loading(Some(info)))
  assert_eq(fixed(), Loading(None))
  let follows = bind(22UL, exif_png(8, 4), true)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_true(driver.pictures_pending())
  settle_image(driver)
  assert_eq(images.decode_count(), 1)
  assert_eq(follows(), Loading(Some(info)))
  // No room for it, and nobody sees it: the size was all it was decoded for.
  assert_eq((pixels.live_count(), images.open_count()), (0, 0))
  assert_false(driver.ext_needs_frame() || driver.pictures_pending())
}

///|
test "pictures in sight are decoded before sizes and unseen ones" {
  let (driver, root, _, images, cache) = image_window()
  images.hold()
  let clip = picture_scroller(driver, root)
  let bind = fn(
    parent : @signal.NodeHandle,
    key : UInt64,
    file : Bytes,
    auto_size : Bool,
  ) {
    let node = @signal.NodeHandle::box(root.scope(), driver.scene(), key, layout={
      ..canvas_box(40.0, 20.0),
      flex_shrink: 0.0,
    })
    parent.append(node) |> ignore
    driver.bind_image(
      node,
      () => Data(key.to_string(), file),
      cache~,
      auto_size~,
    )
  }
  let sizes = []
  for i in 20UL..<24UL {
    sizes.push(bind(clip, i, exif_png(8, 4), true))
  }
  let shown = []
  for i in 30UL..<34UL {
    shown.push(bind(root, i, png(8, 4), false))
  }
  canvas_frame(driver) |> ignore
  assert_eq(images.decode_count(), 4)
  images.finish()
  images.hold()
  settle_image(driver)
  for status in shown {
    assert_true(status() is Shown(_))
  }
  for status in sizes {
    assert_eq(status(), Loading(None))
  }
}

///|
test "the size is the decoder's, not guessed from the thumbnail's shape" {
  let (driver, root, _, _, cache) = image_window()
  // 300 by 299 turned a quarter: at one pixel the thumbnail has no shape.
  let turned = b"\xff\xd8\xff\xe1\x00\x22Exif\x00\x00II\x2a\x00\x08\x00\x00\x00\x01\x00\x12\x01\x03\x00\x01\x00\x00\x00\x06\x00\x00\x00\x00\x00\x00\x00" +
    b"\xff\xc0\x00\x0b\x08\x01\x2b\x01\x2c\x01\x01\x11\x00"
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  let status = driver.bind_image(
    node,
    () => Data("t", turned),
    cache~,
    max_side=1,
  )
  let info : @signal.ImageInfo = { width_px: 299, height_px: 300, frames: 1, }
  assert_eq(status(), Loading(Some(info)))
  settle_image(driver)
  assert_eq(status(), Shown(info))
}

///|
test "a file is counted once, given with put or shown at two sizes" {
  let (driver, root, _, _, cache) = image_window(budget_bytes=1000L)
  let file = png(8, 4)
  let size = file.length().to_int64()
  cache.put("a", file)
  assert_eq(cache.used_bytes(), size)
  let page = root.scope().child()
  for i in 1..<=2 {
    let node = image_box(driver, page, (i + 1).to_uint64())
    assert_true(root.append(node))
    driver.bind_image(node, () => Key("a"), cache~, max_side=i * 4) |> ignore
  }
  settle_image(driver)
  assert_eq(cache.used_bytes(), size + (8L * 4L + 4L * 2L) * 12L)
  page.dispose()
  settle_image(driver)
  // The page was the cache's last user; what was given stays.
  assert_eq(cache.used_bytes(), size)
  cache.remove("a")
  assert_eq((cache.used_bytes(), cache.length()), (0L, 0))
}

///|
test "a window without its host protects nothing in a shared cache" {
  let cache = @signal.ImageCache::new(budget_bytes=500L)
  let pixels = @engine.MockPixelPort::new()
  let images = @engine.MockImagePort::new()
  let open = fn(key : String) {
    let (driver, root, _) = canvas_window()
    driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels, images~)))
    let node = image_box(driver, root.scope(), 2UL)
    root.append(node) |> ignore
    driver.bind_image(node, () => Data(key, png(8, 4)), cache~) |> ignore
    settle_image(driver)
    driver
  }
  let one = open("a")
  let two = open("b")
  assert_eq(pixels.live_count(), 2)
  // Its nodes are still mounted.
  one.set_surface_host(None)
  settle_image(two)
  assert_eq(pixels.live_count(), 1)
}

///|
test "a picture that does not decode holds nothing and asks for no frame" {
  let (driver, root, pixels, images, cache) = image_window()
  let node = image_box(driver, root.scope(), 2UL)
  assert_true(root.append(node))
  images.fail_with(Some(Corrupt))
  let status = driver.bind_image(node, () => Data("a", png(8, 4)), cache~)
  settle_image(driver)
  assert_eq(status(), Failed(Corrupt))
  assert_eq((pixels.live_count(), images.open_count()), (0, 0))
  assert_false(driver.ext_needs_frame() || driver.pictures_pending())
  assert_eq(driver.picture_wait_ms(-1), -1)
}
