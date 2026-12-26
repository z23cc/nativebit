///|
fn picture_scroller(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
) -> @signal.NodeHandle {
  let parent = @signal.NodeHandle::box(root.scope(), driver.scene(), 10UL, layout={
    ..canvas_box(80.0, 20.0),
    direction: Column,
    overflow: Clip,
  })
  root.append(parent) |> ignore
  let spacer = @signal.NodeHandle::box(root.scope(), driver.scene(), 11UL, layout={
    ..canvas_box(40.0, 20.0),
    flex_shrink: 0.0,
  })
  parent.append(spacer) |> ignore
  parent
}

///|
test "canvas coalesces writes while clipped, transparent or empty" {
  let (driver, root, pixels) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let clip = picture_scroller(driver, root)
  let hidden = root.scope().signal(false)
  let empty = root.scope().signal(false)
  let level = root.scope().signal(0)
  let seen = []
  clip.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      opacity: if hidden.get() {
        0.0
      } else {
        1.0
      },
    })
  })
  let canvas = driver.canvas(root.scope(), 2UL, size => {
    seen.push(level.get())
    size.buffer()
  })
  canvas.bind_layout(() => {
    ..canvas_box(if empty.get() { 0.0 } else { 40.0 }, 20.0),
    flex_shrink: 0.0,
  })
  assert_true(clip.append(canvas))
  let step = fn() { canvas_frame(driver) |> ignore }
  let write = fn() {
    for _ in 0..<20 {
      level.set(level.get() + 1)
    }
    step()
    step()
  }
  step()
  write()
  assert_eq(seen.length(), 0)
  driver.scene().set_scroll_offset(clip.id(), 0.0, 20.0)
  step()
  assert_eq(seen, [20])
  hidden.set(true)
  write()
  assert_eq(seen, [20])
  hidden.set(false)
  step()
  assert_eq(seen, [20, 40])
  empty.set(true)
  write()
  assert_eq(seen, [20, 40])
  empty.set(false)
  step()
  write()
  assert_eq(seen, [20, 40, 60, 80])
  driver.scene().set_scroll_offset(clip.id(), 0.0, 0.0)
  write()
  assert_eq(seen.length(), 4)
  assert_false(driver.ext_needs_frame())
  driver.scene().set_scroll_offset(clip.id(), 0.0, 20.0)
  step()
  step()
  assert_eq(seen, [20, 40, 60, 80, 100])
}

///|
test "a draw that changes its own input runs only once per frame" {
  let (driver, root, pixels) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let count = root.scope().signal(0)
  let node = driver.canvas(
    root.scope(),
    2UL,
    size => {
      count.set(count.get() + 1)
      size.buffer()
    },
    layout=canvas_box(10.0, 10.0),
  )
  assert_true(root.append(node))
  for i in 1..<=6 {
    assert_true(canvas_frame(driver) is Staged(_))
    assert_eq((count.get(), pixels.upload_count()), (i, i))
  }
}

///|
test "a converging self write falls idle and still tracks external writes" {
  let (driver, root, pixels) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let count = root.scope().signal(0)
  let draws = Ref(0)
  let node = driver.canvas(
    root.scope(),
    2UL,
    size => {
      draws.val += 1
      count.set_if_changed((count.get() + 1).min(3)) |> ignore
      size.buffer()
    },
    layout=canvas_box(10.0, 10.0),
  )
  assert_true(root.append(node))
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(draws.val, 1)
  for _ in 0..<5 {
    if driver.ext_needs_frame() {
      canvas_frame(driver) |> ignore
    }
  }
  assert_false(driver.ext_needs_frame())
  assert_eq(count.get(), 3)
  let before = draws.val
  count.set(2)
  assert_true(driver.ext_needs_frame())
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(draws.val, before + 1)
  assert_eq(count.get(), 3)
}

///|
test "a busy upload followed by Retry and NeedFull keeps the same drawing" {
  let (driver, root, pixels) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let draws = Ref(0)
  let node = driver.canvas(
    root.scope(),
    2UL,
    size => {
      draws.val += 1
      let b = size.buffer()
      b.set(0, 0, @nb.Color::rgb(0, 0, draws.val))
      b
    },
    layout=canvas_box(10.0, 10.0),
  )
  assert_true(root.append(node))
  pixels.refuse_uploads(1)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(pixels.upload_count(), 0)
  assert_true(driver.ext_needs_frame())
  for answer in [@engine.SubmitResult::Retry, Retry, NeedFull] {
    assert_eq(canvas_frame(driver, answer~), Staged(answer))
    assert_eq((draws.val, pixels.upload_count()), (1, 1))
  }
  assert_true(canvas_frame(driver) is Staged(Accepted))
  assert_eq((draws.val, pixels.upload_count()), (1, 1))
  let first = driver.scene().node_surface(node.id()).unwrap().surface
  assert_eq(
    pixels.pixel(first, 0, 0),
    Some((b'\x01', b'\x00', b'\x00', b'\xff')),
  )
  pixels.lose_device()
  assert_true(canvas_frame(driver) is Staged(_))
  let next = driver.scene().node_surface(node.id()).unwrap().surface
  assert_true(first != next)
  assert_eq(
    pixels.pixel(next, 0, 0),
    Some((b'\x02', b'\x00', b'\x00', b'\xff')),
  )
  assert_false(driver.ext_needs_frame())
}
