///|
/// A pixel loop runs only while the last accepted frame drew it. Every test
/// counts uploads over a second of a 60 Hz display, and what the window is owed
/// after it.
fn loop_second(driver : @signal.SceneDriver, from_ms : UInt64) -> Int32 raise {
  let mut wait = -1
  for i in 0UL..<61UL {
    wait = loop_at(driver, from_ms + i * 1000UL / 60UL)
  }
  wait
}

///|
/// An 8 by 8 loop at the top left of a clip of 100 by 100 with this radius.
fn cornered_loop(
  driver : @signal.SceneDriver,
  root : @signal.NodeHandle,
  radius : () -> Float,
) -> @signal.NodeHandle raise {
  let clip = @signal.NodeHandle::box(root.scope(), driver.scene(), 8UL, layout={
    ..canvas_box(100, 100),
    overflow: Clip,
  })
  clip.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      radius: @nb.Corners::all(radius()),
    })
  })
  assert_true(
    driver.scene().set_control_flags(clip.id(), @engine.ctrl_clip_rounded),
  )
  assert_true(root.append(clip))
  let node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    7UL,
    layout=canvas_box(8, 8),
  )
  assert_true(clip.append(node))
  node
}

///|
test "a canvas loop behind a round corner draws nothing until the corner lets it through" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let radius = root.scope().signal((50.0 : Float))
  let node = cornered_loop(driver, root, () => radius.get())
  driver.bind_canvas(node, size => size.buffer(), loop_ms=1000UL)
  assert_eq(loop_second(driver, 1000UL), -1)
  assert_eq((port.upload_count(), port.live_count()), (0, 0))
  radius.set(4.0)
  assert_true(loop_second(driver, 3000UL) > 0)
  let drawn = port.upload_count()
  assert_true(drawn is (30..<=32))
  radius.set(50.0)
  assert_eq(loop_second(driver, 5000UL), -1)
  assert_eq(port.upload_count(), drawn)
}

///|
test "a canvas loop scrolled out by less than a pixel sleeps, and wakes when a pixel shows" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let clip = picture_scroller(driver, root)
  let phases = []
  looping_canvas(driver, clip, phases) |> ignore
  assert_eq(loop_at(driver, 1000UL), -1)
  driver.scene().set_scroll_offset(clip.id(), 0, 0.25)
  assert_eq(loop_second(driver, 1000UL), -1)
  assert_eq((phases.length(), port.upload_count()), (0, 0))
  driver.scene().set_scroll_offset(clip.id(), 0, 1)
  assert_true(loop_second(driver, 3000UL) > 0)
  assert_true(port.upload_count() is (30..<=32))
}

///|
test "a repeated picture waits for a host that can repeat it" {
  for loop_ms in [1000UL, 0UL] {
    let (driver, root, port) = canvas_window()
    let caps = @engine.host_cap_all & @engine.host_cap_surface_tile.lnot()
    driver.set_surface_host(Some(@signal.SurfaceHost::new(port, caps~)))
    let node = @signal.NodeHandle::box(
      root.scope(),
      driver.scene(),
      2UL,
      layout=canvas_box(40, 20),
    )
    assert_true(root.append(node))
    driver.bind_canvas(node, size => size.buffer(), loop_ms~, fit=Tile)
    assert_eq(loop_second(driver, 1000UL), -1)
    assert_eq((port.create_count(), port.upload_count()), (0, 0))
    driver.surface_ext().set_host_caps(@engine.host_cap_all)
    assert_eq(loop_second(driver, 3000UL) > 0, loop_ms > 0UL)
    let drawn = port.upload_count()
    assert_true(if loop_ms > 0UL { drawn is (30..<=32) } else { drawn == 1 })
    driver.surface_ext().set_host_caps(caps)
    assert_eq(loop_second(driver, 5000UL), -1)
    assert_eq((port.upload_count(), port.live_count()), (drawn, 0))
    assert_true(driver.scene().node_surface(node.id()) is None)
  }
}

///|
test "a refused repeated picture gives its surface back and is not drawn again" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let phases = []
  let node = looping_canvas(driver, root, phases)
  driver.set_frame_time_ns(1_000_000_000UL)
  assert_true(canvas_frame(driver, answer=UnsupportedFeature) is Staged(_))
  assert_eq(loop_second(driver, 1100UL), -1)
  assert_eq((phases.length(), port.live_count()), (1, 0))
  assert_true(driver.scene().node_surface(node.id()) is None)
}

///|
/// The number of the frame staged last.
fn staged_frame_id(driver : @signal.SceneDriver) -> Int32 {
  let base = match driver.staged_ext_packet() {
    Some(p) => p.base
    None => driver.staged_packet().unwrap()
  }
  base[8].to_int() | (base[9].to_int() << 8) | (base[10].to_int() << 16)
}

///|
test "a frame of a canvas loop is encoded once, and one where a canvas appears twice" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let phases = []
  looping_canvas(driver, root, phases) |> ignore
  loop_at(driver, 1000UL) |> ignore
  let mut last = staged_frame_id(driver)
  assert_eq((last, phases.length()), (2, 1))
  assert_true(driver.staged_ext_packet() is Some({ sidecar: Some(_), .. }))
  for i in 1UL..<=5UL {
    loop_at(driver, 1000UL + i * 40UL) |> ignore
    assert_eq(staged_frame_id(driver), last + 1)
    last += 1
  }
  assert_eq((phases.length(), port.upload_count()), (6, 6))
}

///|
test "a canvas bound in a window at rest asks for the frame that draws it" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let node = @signal.NodeHandle::box(
    root.scope(),
    driver.scene(),
    2UL,
    layout=canvas_box(40, 20),
  )
  assert_true(root.append(node))
  assert_eq(loop_at(driver, 1000UL), -1)
  for refused in [false, true] {
    let before = port.upload_count()
    if refused {
      driver.scene().mark_dirty(@engine.dirty_paint)
      assert_true(canvas_frame(driver, answer=Retry) is Staged(_))
    }
    driver.bind_canvas(node, size => size.buffer())
    assert_eq(loop_at(driver, 1000UL), -1)
    assert_eq(port.upload_count(), before + 1)
  }
}

///|
test "a canvas loop keeps its next tick due across a refusal without drawing twice" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let phases = []
  looping_canvas(driver, root, phases) |> ignore
  loop_at(driver, 1000UL) |> ignore
  driver.set_frame_time_ns(1_040_000_000UL)
  let result = driver.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    try! assert_eq((phases.length(), port.upload_count()), (2, 2))
    driver.set_frame_time_ns(2_000_000_000UL)
    try! assert_eq(driver.picture_wait_ms(-1), 0)
    try! assert_eq(driver.picture_wait_ms(8), 0)
    try! assert_eq((phases.length(), port.upload_count()), (2, 2))
    Retry
  })
  assert_true(result is Staged(Retry))
  assert_eq(driver.picture_wait_ms(8), 0)
  assert_true(canvas_frame(driver) is Staged(Accepted))
  assert_eq((phases.length(), port.upload_count()), (3, 3))
}

///|
test "a canvas loop takes the clock of a window that has its own" {
  let (driver, root, port) = canvas_window()
  let now = Ref(0UL)
  let ext = @signal.WorkbenchExt::new(driver, host_caps=@engine.host_cap_all, clock=() => {
    now.val
  })
  assert_true(ext.install())
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let phases = []
  looping_canvas(driver, root, phases) |> ignore
  assert_true(loop_second(driver, 1000UL) > 0)
  assert_eq(phases, [0.0])
  now.val = 1_250_000_000UL
  assert_true(loop_at(driver, 2000UL) is (1..<=34))
  assert_eq(phases.length(), 2)
  assert_true((phases[1] - 0.25).abs() < 0.034)
}

///|
test "an animation behind a round corner is not played" {
  let (driver, root, port) = canvas_window()
  let images = @engine.MockImagePort::new()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port, images~)))
  let radius = root.scope().signal((50.0 : Float))
  let node = cornered_loop(driver, root, () => radius.get())
  let source = @signal.ImageSource::bytes(gif([4, 4, 4], loops=0))
  driver.bind_image(node, () => source) |> ignore
  assert_eq(loop_second(driver, 1000UL), -1)
  let still = port.upload_count()
  assert_true(still <= 1)
  radius.set(0.0)
  assert_true(loop_second(driver, 3000UL) > 0)
  let played = port.upload_count() - still
  assert_true(played is (20..<=27))
}
