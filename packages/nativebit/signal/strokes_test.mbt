///|
fn a_curve(y : Double) -> @engine.Stroke {
  @engine.Stroke::curve(
    0.0,
    y,
    30.0,
    y,
    30.0,
    y + 30.0,
    60.0,
    y + 30.0,
    width=2.0,
    color=@nb.Color::rgb(255, 0, 0),
  )
}

///|
fn stroke_box(parent : @signal.NodeHandle) -> @signal.NodeHandle raise {
  let node = @signal.NodeHandle::box(
    parent.scope().child(),
    parent.scene(),
    12UL,
    layout={ ..canvas_box(100, 60), flex_shrink: 0, },
  )
  assert_true(parent.append(node))
  node
}

///|
/// How many boxes the staged base packet has.
fn staged_quads(driver : @signal.SceneDriver) -> Int32 raise {
  let packet = @engine.decode_packet(driver.staged_packet().unwrap())
  packet.quads.length()
}

///|
/// The strokes of the last staged sidecar.
fn staged_strokes(driver : @signal.SceneDriver) -> Int32 raise {
  guard driver.staged_ext_packet() is Some({ base, sidecar: Some(bytes), .. }) else {
    return 0
  }
  let mut n = 0
  for
    e in @engine.decode_sidecar_ext(base, bytes, @engine.host_cap_all).1.unwrap().entries {
    if e is Strokes(_, _, run) {
      n += run.length()
    }
  }
  n
}

///|
test "strokes draw once per change, without layout, and rest between" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(port, caps=@engine.host_cap_all)),
  )
  let node = stroke_box(root)
  let list = root.scope().signal([a_curve(0.0)])
  let runs = Ref(0)
  assert_true(
    driver.bind_strokes(node, () => {
      runs.val += 1
      list.get()
    }),
  )
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(staged_strokes(driver), 1)
  let layouts = driver.layout_runs()
  list.set([a_curve(0.0), a_curve(8.0)])
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(staged_strokes(driver), 2)
  assert_eq(driver.layout_runs(), layouts)
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
  assert_true(canvas_frame(driver) is Unchanged)
  assert_eq(runs.val, 2)
  list.set([])
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(staged_strokes(driver), 0)
  assert_eq(driver.scene().stroke_node_count(), 0)
}

///|
test "a window without an extension shows strokes as boxes, by either way to draw a frame" {
  for ext in [false, true] {
    let (driver, root, port) = canvas_window()
    let node = stroke_box(root)
    let frame = () => {
      if ext {
        canvas_frame(driver)
      } else {
        driver.frame(@engine.DeterministicMetricsShaper::new())
      }
    }
    assert_true(frame() is Staged(_))
    let bare = staged_quads(driver)
    let list = root.scope().signal([a_curve(0.0)])
    assert_true(driver.bind_strokes(node, () => list.get()))
    assert_true(driver.frame_ext_hook() is None)
    assert_true(frame() is Staged(_))
    assert_true(staged_quads(driver) > bare + 20)
    assert_true(frame() is Unchanged)
    // Solid and along an axis: one box.
    list.set([
      @engine.Stroke::line(
        0.0,
        9.0,
        90.0,
        9.0,
        width=2.0,
        color=@nb.Color::rgb(255, 0, 0),
      ),
    ])
    assert_true(frame() is Staged(_))
    assert_eq(staged_quads(driver), bare + 1)
    list.set([])
    assert_true(frame() is Staged(_))
    assert_eq(staged_quads(driver), bare)
    // A host that comes later has the real ones.
    list.set([a_curve(0.0)])
    driver.set_surface_host(
      Some(@signal.SurfaceHost::new(port, caps=@engine.host_cap_all)),
    )
    assert_true(canvas_frame(driver) is Staged(_))
    assert_eq(staged_strokes(driver), 1)
  }
}

///|
test "a host that refuses strokes gets them as boxes in the frame after" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(port, caps=@engine.host_cap_all)),
  )
  let node = stroke_box(root)
  assert_true(driver.bind_strokes(node, () => [a_curve(0.0)]))
  let mut refused = 0
  assert_true(
    driver.frame_ext(
      @engine.DeterministicMetricsShaper::new(),
      viewport_w=300,
      viewport_h=200,
      submit=bytes => {
        refused = (try! @engine.decode_packet(bytes)).quads.length()
        UnsupportedFeature
      },
    )
    is Staged(UnsupportedFeature),
  )
  assert_true(driver.staged_packet() is None)
  assert_true(driver.needs_frame())
  assert_true(canvas_frame(driver) is Staged(_))
  assert_eq(staged_strokes(driver), 0)
  assert_true(staged_quads(driver) > refused + 20)
  assert_true(
    driver.surface_ext().effective_caps() == @engine.host_cap_all - 256U,
  )
}

///|
test "strokes go with their node, and take none of another window or a dead one" {
  let (a, root_a, _) = canvas_window()
  let (_, root_b, _) = canvas_window()
  let foreign = stroke_box(root_b)
  let runs = Ref(0)
  let draw = () => {
    runs.val += 1
    [a_curve(0.0)]
  }
  assert_false(a.bind_strokes(foreign, draw))
  let node = stroke_box(root_a)
  assert_true(a.bind_strokes(node, draw))
  assert_true(canvas_frame(a) is Staged(_))
  assert_eq(runs.val, 1)
  node.scope().dispose()
  assert_true(canvas_frame(a) is Staged(_))
  assert_false(a.bind_strokes(node, draw))
  assert_eq(runs.val, 1)
  assert_eq(a.scene().stroke_node_count(), 0)
}
