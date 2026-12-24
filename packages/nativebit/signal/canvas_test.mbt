///|
fn canvas_window() -> (
  @signal.SceneDriver,
  @signal.NodeHandle,
  @engine.MockPixelPort,
) {
  let driver = @signal.SceneDriver::new(
    @signal.Graph::new(),
    viewport_w=300.0,
    viewport_h=200.0,
  )
  let root = driver.mount_root(1UL).unwrap()
  let port = @engine.MockPixelPort::new()
  (driver, root, port)
}

///|
fn canvas_box(w : Float, h : Float) -> @engine.LayoutStyle {
  @engine.LayoutStyle::default().with_w(Pt(w)).with_h(Pt(h))
}

///|
fn canvas_frame(
  driver : @signal.SceneDriver,
  scale~ : Float = 1.0,
  answer~ : @engine.SubmitResult = Accepted,
) -> @signal.FrameOutcome {
  let out = driver.begin_frame_ext(
    300.0,
    200.0,
    scale,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
  if out is Staged(_) {
    driver.on_submit_result_ext(answer)
  }
  out
}

///|
test "a canvas mounted by an effect installs the extension and is in that frame's sidecar" {
  let (driver, root, port) = canvas_window()
  let shown = driver.root_scope().signal(false)
  let level = driver.root_scope().signal(7)
  let draws = Ref(0)
  @signal.show_in(driver.root_scope(), root, () => shown.get(), sc => {
    driver.canvas(
      sc,
      2UL,
      size => {
        draws.val += 1
        let buf = size.buffer()
        buf.set(0, 0, @nb.Color::rgb(level.get(), 0, 0))
        buf
      },
      layout=canvas_box(40.0, 20.0),
    )
  })
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  assert_true(canvas_frame(driver) is Staged(_))
  // No picture yet: no hook, and the base packet alone.
  assert_true(driver.frame_ext_hook() is None)
  assert_true(driver.staged_ext_packet() is None)
  shown.set(true)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(draws.val, 1)
  assert_eq(port.live_count(), 1)
  assert_true(
    driver.staged_ext_packet()
    is Some({ sidecar: Some(_), required_caps: 4U, .. }),
  )
  // Settled: nothing is owed, and a frame asked for anyway is not staged.
  assert_false(driver.ext_needs_frame())
  assert_true(canvas_frame(driver) is Unchanged)
  // Only the draw function reads `level`: writing it wakes an idle window.
  level.set(200)
  assert_true(driver.ext_needs_frame())
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(draws.val, 2)
  assert_false(driver.ext_needs_frame())
  assert_eq(port.live_count(), 1)
  shown.set(false)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(port.live_count(), 0)
}

///|
test "a canvas redraws for scale and device loss, not for a refused packet" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let seen : Array[(Int32, Int32, Float)] = []
  let node = driver.canvas(
    root.scope(),
    2UL,
    size => {
      seen.push((size.width_px(), size.height_px(), size.scale()))
      size.buffer()
    },
    layout=canvas_box(40.0, 20.0),
  )
  root.append(node) |> ignore
  assert_true(canvas_frame(driver, answer=NeedFull) is Staged(_))
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(seen, [(40, 20, 1.0)])
  assert_true(canvas_frame(driver, scale=2.0) is Staged(_))
  assert_eq(seen, [(40, 20, 1.0), (80, 40, 2.0)])
  assert_eq(port.create_count(), 1)
  port.lose_device()
  assert_true(driver.ext_needs_frame())
  assert_true(canvas_frame(driver, scale=2.0) is Staged(_))
  assert_eq(seen.length(), 3)
  assert_eq(port.live_count(), 1)
  // Every buffer in use: the drawing waits, it is not drawn again.
  driver.scene().mark_dirty(@engine.dirty_paint)
  port.lose_device()
  port.refuse_uploads(1)
  assert_true(canvas_frame(driver, scale=2.0) is Staged(_))
  assert_true(driver.ext_needs_frame())
  assert_true(canvas_frame(driver, scale=2.0) is Staged(_))
  assert_eq(seen.length(), 4)
  assert_false(driver.ext_needs_frame())
}

///|
test "an app's own extension takes over the canvases, before or after them" {
  for before in [true, false] {
    let (driver, root, port) = canvas_window()
    let own = @signal.WorkbenchExt::new(driver)
    if before {
      assert_true(own.install())
    }
    driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
    let node = driver.canvas(
      root.scope(),
      2UL,
      size => size.buffer(),
      layout=canvas_box(40.0, 20.0),
    )
    root.append(node) |> ignore
    assert_true(canvas_frame(driver) is Staged(_))
    if !before {
      assert_true(own.install())
      driver.scene().mark_dirty(@engine.dirty_paint)
      assert_true(canvas_frame(driver) is Staged(_))
    }
    assert_true(physical_equal(driver.surface_ext(), own))
    assert_eq(own.host_caps(), @engine.host_cap_all)
    assert_true(driver.staged_ext_packet() is Some({ sidecar: Some(_), .. }))
    assert_eq(port.live_count(), 1)
    driver.set_surface_host(None)
    assert_eq(port.live_count(), 0)
  }
}

///|
test "foreign picture bindings cannot claim the matching slot of another window" {
  let (driver, a, port) = canvas_window()
  let (_, b, _) = canvas_window()
  let child = (n : @signal.NodeHandle) => {
    let c = @signal.NodeHandle::box(
      n.scope(),
      n.scene(),
      5UL,
      layout=canvas_box(40, 20),
    )
    ignore(n.append(c))
    c
  }
  let root = child(a)
  let foreign = child(b)
  assert_eq(root.id(), foreign.id())
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let mut calls = 0
  driver.bind_canvas(foreign, size => {
    calls += 1
    size.buffer()
  })
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(calls, 0)
  let source = () => {
    calls += 1
    @signal.ImageSource::Data("test", b"")
  }
  ignore(driver.bind_image(foreign, source))
  ignore(driver.bind_image(root, source, frame=foreign))
  driver.bind_squiggles(foreign, () => {
    calls += 1
    []
  })
  let size = driver.watch_node_size(foreign)
  driver.watch_scroll(foreign) |> ignore
  ignore(canvas_frame(driver))
  assert_eq(size(), (0.0F, 0.0F))
  assert_eq(calls, 0)
  assert_eq(port.live_count(), 0)
}
