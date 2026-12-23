///|
/// The header of a PNG of this size: all the mock decoder reads.
fn png(w : Int32, h : Int32) -> Bytes {
  let head = b"\x89PNG\x0d\x0a\x1a\x0a\x00\x00\x00\x0dIHDR"
  Bytes::makei(33, i => {
    match i {
      18 => (w >> 8).to_byte()
      19 => w.to_byte()
      22 => (h >> 8).to_byte()
      23 => h.to_byte()
      _ => if i < head.length() { head[i] } else { b'\x00' }
    }
  })
}

///|
/// An animated GIF without pixels: 8 by 4, a frame per delay, in hundredths of a
/// second. `loops` is the NETSCAPE count.
fn gif(delays : Array[Int32], loops? : Int32) -> Bytes {
  let out : Array[Byte] = []
  let put = fn(b : Bytes) {
    for x in b {
      out.push(x)
    }
  }
  put(b"GIF89a\x08\x00\x04\x00\x00\x00\x00")
  if loops is Some(n) {
    put(b"\x21\xff\x0bNETSCAPE2.0\x03\x01")
    out.push(n.to_byte())
    put(b"\x00\x00")
  }
  for d in delays {
    put(b"\x21\xf9\x04\x00")
    out.push(d.to_byte())
    put(b"\x00\x00\x00\x2c\x00\x00\x00\x00\x08\x00\x04\x00\x00\x02\x01\x00\x00")
  }
  put(b"\x3b")
  Bytes::from_array(out)
}

///|
fn image_box(
  driver : @signal.SceneDriver,
  scope : @signal.Scope,
  key : UInt64,
) -> @signal.NodeHandle {
  @signal.NodeHandle::box(
    scope,
    driver.scene(),
    key,
    layout=canvas_box(40.0, 20.0),
  )
}

///|
test "two nodes with one key share a decode; the picture outlives them until the budget needs it" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  images.hold()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, images~)))
  let cache = @signal.ImageCache::new(budget_bytes=2000L)
  let shown = driver.root_scope().signal("a")
  let file = png(8, 4)
  let node = image_box(driver, root.scope(), 2UL)
  let twin = image_box(driver, root.scope(), 3UL)
  root.append(node) |> ignore
  root.append(twin) |> ignore
  let status = driver.bind_image(node, () => Data(shown.get(), file), cache~)
  let other = driver.bind_image(twin, () => Data("a", file), cache~)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(status(), Loading(Some({ width_px: 8, height_px: 4, frames: 1, })))
  assert_eq(images.decode_count(), 1)
  assert_true(driver.pictures_pending())
  assert_false(driver.ext_needs_frame())
  images.finish()
  assert_true(driver.ext_needs_frame())
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(status(), Shown({ width_px: 8, height_px: 4, frames: 1, }))
  assert_eq(other(), status())
  assert_eq((port.live_count(), images.open_count()), (1, 0))
  assert_false(driver.pictures_pending())
  assert_eq(cache.used_bytes(), 8L * 4L * 12L + 33L)
  // Four more pictures: the first stays, a node still shows it; of the others
  // the one shown longest ago goes.
  for key in ["b", "c", "d", "e", "f"] {
    shown.set(key)
    for _ in 0..<3 {
      canvas_frame(driver) |> ignore
    }
    assert_true(status() is Shown(_))
  }
  assert_eq(cache.length(), 4)
  assert_eq(port.live_count(), 4)
  let decodes = images.decode_count()
  shown.set("d")
  canvas_frame(driver) |> ignore
  assert_true(status() is Shown(_))
  assert_eq(images.decode_count(), decodes)
  driver.set_surface_host(None)
  assert_eq(port.live_count(), 0)
}

///|
test "a picture ahead is decoded without a size, and another waits until it can be seen" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, images~)))
  let empty = (key : UInt64) => {
    let node = @signal.NodeHandle::box(root.scope(), driver.scene(), key)
    root.append(node) |> ignore
    node
  }
  let next = driver.bind_image(
    empty(2UL),
    () => Data("next", png(8, 4)),
    ahead=true,
  )
  let far = driver.bind_image(empty(3UL), () => Data("far", png(8, 4)))
  for _ in 0..<3 {
    canvas_frame(driver) |> ignore
  }
  assert_true(next() is Shown(_))
  assert_true(far() is Loading(_))
  assert_eq(images.decode_count(), 1)
}

///|
test "a picture ahead that never comes holds nothing up, and one decoded ahead yields to the budget" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, images~)))
  let cache = @signal.ImageCache::new(budget_bytes=0L)
  let add = (key : UInt64, source) => {
    let node = @signal.NodeHandle::box(root.scope(), driver.scene(), key)
    root.append(node) |> ignore
    driver.bind_image(node, () => source, cache~, ahead=true) |> ignore
  }
  add(2UL, Load("never", _ => ()))
  add(3UL, Data("next", png(8, 4)))
  for _ in 0..<6 {
    canvas_frame(driver) |> ignore
  }
  assert_false(driver.pictures_pending())
  assert_false(driver.ext_needs_frame())
  // Decoded once, dropped, and not asked for again before it is seen.
  assert_eq(images.decode_count(), 1)
  assert_eq(port.live_count(), 0)
}

///|
test "a loader is asked once, its failure is a status, and reload asks again" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, images~)))
  let node = image_box(driver, root.scope(), 2UL)
  root.append(node) |> ignore
  let answers : Array[(Result[Bytes, String]) -> Unit] = []
  let status = driver.bind_image(node, () => {
    Load("k", done => answers.push(done))
  })
  canvas_frame(driver) |> ignore
  assert_eq(answers.length(), 1)
  assert_eq(status(), Loading(None))
  answers[0](Err("offline"))
  assert_true(driver.ext_needs_frame())
  canvas_frame(driver) |> ignore
  assert_eq(status(), Failed(NotLoaded("offline")))
  driver.image_cache().reload("k")
  canvas_frame(driver) |> ignore
  assert_eq(status(), Loading(None))
  assert_eq(answers.length(), 2)
  // The first answer is over; only the second one counts.
  answers[0](Ok(b"junk"))
  assert_eq(status(), Loading(None))
  answers[1](Ok(png(300, 200)))
  for _ in 0..<3 {
    canvas_frame(driver) |> ignore
  }
  assert_eq(status(), Shown({ width_px: 300, height_px: 200, frames: 1, }))
  // A picture lost with its device comes back from its bytes.
  port.lose_device()
  for _ in 0..<3 {
    canvas_frame(driver) |> ignore
  }
  assert_eq(port.live_count(), 1)
  assert_eq(answers.length(), 2)
}

///|
test "a file over the pixel limit is refused before the decoder sees it" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, images~)))
  let node = image_box(driver, root.scope(), 2UL)
  root.append(node) |> ignore
  let status = driver.bind_image(node, () => {
    @signal.ImageSource::bytes(png(60000, 60000))
  })
  canvas_frame(driver) |> ignore
  assert_eq(status(), Failed(TooLarge(60000, 60000)))
  assert_eq(images.decode_count(), 0)
}

///|
test "an animation plays on the frame clock while it can be seen" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  let still = Ref(false)
  driver.set_surface_host(
    Some(
      @signal.SurfaceHost::new(port, images~, reduced_motion=() => still.val),
    ),
  )
  let hidden = driver.root_scope().signal(false)
  let node = image_box(driver, root.scope(), 2UL)
  root.append(node) |> ignore
  node.bind_layout(() => canvas_box(if hidden.get() { 0.0 } else { 40.0 }, 20.0))
  driver.bind_image(node, () => Data("g", gif([5, 5, 5], loops=0))) |> ignore
  let at = fn(ms : UInt64) {
    driver.set_frame_time_ns(ms * 1_000_000UL)
    for _ in 0..<3 {
      if driver.ext_needs_frame() {
        canvas_frame(driver) |> ignore
      }
    }
  }
  canvas_frame(driver) |> ignore
  at(1000UL)
  let frame = fn() {
    guard driver.scene().node_surface(node.id()) is Some(s) &&
      port.pixel(s.surface, 0, 0) is Some((b, _, _, _)) else {
      return -1
    }
    b.to_int()
  }
  assert_eq(frame(), 0)
  assert_eq(driver.picture_wait_ms(-1), 50)
  at(1049UL)
  assert_eq(frame(), 0)
  at(1050UL)
  assert_eq(frame(), 1)
  at(1101UL)
  assert_eq(frame(), 2)
  at(1150UL)
  assert_eq(frame(), 0)
  still.val = true
  at(1300UL)
  assert_eq(frame(), 0)
  assert_eq(driver.picture_wait_ms(-1), -1)
  still.val = false
  hidden.set(true)
  canvas_frame(driver) |> ignore
  let uploads = port.upload_count()
  at(1400UL)
  assert_eq(port.upload_count(), uploads)
  assert_eq(driver.picture_wait_ms(-1), -1)
}
