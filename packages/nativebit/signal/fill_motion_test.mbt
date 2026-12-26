///|
fn moving_card(parent : @signal.NodeHandle) -> @signal.NodeHandle raise {
  let node = @signal.NodeHandle::box(
    parent.scope().child(),
    parent.scene(),
    12UL,
    layout={ ..canvas_box(40, 20), flex_shrink: 0, },
    paint={
      ..@engine.PaintStyle::default(),
      fill: @engine.BoxFill::stripes(3, 5, @nb.Color::rgb(255, 0, 0)),
    },
  )
  assert_true(parent.append(node))
  node
}

///|
fn stripe_shift(driver : @signal.SceneDriver) -> Float raise {
  assert_true(canvas_frame(driver) is Staged(_))
  let p = driver.staged_ext_packet().unwrap()
  let (_, e) = @engine.decode_sidecar_ext(p.base, p.sidecar.unwrap(), 8U)
  guard e.unwrap().entries is [FillQuad(_, Stripes(offset, _, _), _)] else {
    fail("missing stripes")
  }
  offset
}

///|
test "a bound fill phase repaints once per change without layout" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let node = moving_card(root)
  let value = root.scope().signal(0.0)
  assert_true(driver.surface_ext().bind_fill_phase(node, () => value.get()))
  assert_eq(stripe_shift(driver), 0)
  let layouts = driver.layout_runs()
  for v in [0.25, 0.5, 0.75] {
    value.set(v)
    assert_true(driver.needs_frame())
    assert_eq(stripe_shift(driver).to_double(), -8 * v)
    assert_false(driver.needs_frame() || driver.ext_needs_frame())
    assert_true(canvas_frame(driver) is Unchanged)
    assert_eq(driver.layout_runs(), layouts)
  }
}

///|
test "neither fill motion takes a node of another window or a dead one" {
  let (a, root_a, port_a) = canvas_window()
  let (b, root_b, port_b) = canvas_window()
  a.set_surface_host(Some(@signal.SurfaceHost::new(port_a)))
  b.set_surface_host(Some(@signal.SurfaceHost::new(port_b)))
  let ext = a.surface_ext()
  b.surface_ext() |> ignore
  let own = moving_card(root_a)
  let foreign = moving_card(root_b)
  assert_eq(own.id(), foreign.id())
  let runs = Ref(0)
  let phase = () => {
    runs.val += 1
    0.25
  }
  assert_false(ext.bind_fill_phase(foreign, phase))
  assert_false(ext.loop_fill_phase(foreign, from=0, to=1, period_ms=100UL))
  assert_eq(stripe_shift(b), 0)
  assert_eq(stripe_shift(a), 0)
  own.scope().dispose()
  assert_false(ext.bind_fill_phase(own, phase))
  assert_false(ext.loop_fill_phase(own, from=0, to=1, period_ms=100UL))
  canvas_frame(a) |> ignore
  assert_eq(runs.val, 0)
}

///|
test "a host that refuses a fill is sent the flat box once and nothing after" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let node = moving_card(root)
  assert_true(
    driver.surface_ext().loop_fill_phase(node, from=0, to=1, period_ms=100UL),
  )
  assert_true(canvas_frame(driver, answer=UnsupportedFeature) is Staged(_))
  assert_false(driver.is_in_frame())
  assert_true(driver.needs_frame())
  assert_true(canvas_frame(driver) is Staged(_))
  assert_true(
    driver.staged_ext_packet() is None ||
    driver.staged_ext_packet() is Some({ sidecar: None, .. }),
  )
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
}

///|
test "fill loops sleep out of view, at rest and after disposal" {
  let (driver, root, port) = canvas_window()
  let reduced = Ref(false)
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(port, reduced_motion=() => reduced.val)),
  )
  let ext = driver.surface_ext()
  let clip = picture_scroller(driver, root)
  assert_true(
    clip.append(
      @signal.NodeHandle::box(root.scope(), driver.scene(), 13UL, layout={
        ..canvas_box(40, 20),
        flex_shrink: 0,
      }),
    ),
  )
  let node = moving_card(clip)
  let start = (card : @signal.NodeHandle) => {
    ext.loop_fill_phase(card, from=0.25, to=0.75, period_ms=100UL)
  }
  let (_, foreign, _) = canvas_window()
  assert_false(start(foreign))
  assert_true(start(node))
  driver.set_frame_time_ns(50_000_000UL)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
  driver.scene().set_scroll_offset(clip.id(), 0, 40)
  assert_eq(stripe_shift(driver), -4)
  assert_true(driver.ext_needs_frame())
  ext.set_reduced_motion(true)
  assert_eq(stripe_shift(driver), -2)
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
  ext.set_reduced_motion(false)
  assert_true(driver.needs_frame())
  assert_eq(stripe_shift(driver), -4)
  assert_true(driver.ext_needs_frame())
  reduced.val = true
  assert_eq(stripe_shift(driver), -2)
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
  reduced.val = false
  assert_true(driver.ext_needs_frame())
  assert_eq(stripe_shift(driver), -4)
  driver.scene().set_scroll_offset(clip.id(), 0, 0)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
  driver.scene().set_scroll_offset(clip.id(), 0, 40)
  assert_eq(stripe_shift(driver), -4)
  assert_true(driver.ext_needs_frame())
  node.scope().dispose()
  assert_false(start(node))
  assert_true(canvas_frame(driver) is Staged(_))
  assert_false(driver.needs_frame() || driver.ext_needs_frame())
}

///|
test "a fill loop installed during submit runs from the frame after" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let ext = driver.surface_ext()
  let node = moving_card(root)
  let faults = driver.record_faults()
  let result = driver.frame_ext(@engine.DeterministicMetricsShaper::new(), submit=_ => {
    try! assert_true(ext.loop_fill_phase(node, from=0, to=1, period_ms=100UL))
    Accepted
  })
  assert_true(result is Staged(Accepted))
  assert_eq(faults.map(f => f.code), [ChangedInSubmit])
  assert_true(driver.needs_frame())
  assert_eq(stripe_shift(driver), 0)
  driver.set_frame_time_ns(25_000_000UL)
  assert_eq(stripe_shift(driver), -2)
  assert_true(driver.ext_needs_frame())
}

///|
test "a loop over text or a border runs while that shows, and never lays out" {
  for on_text in [true, false] {
    let (driver, root, port) = canvas_window()
    driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
    let clip = picture_scroller(driver, root)
    let fill = @engine.BoxFill::stripes(3, 5, @nb.Color::rgb(255, 0, 0))
    let layout = { ..canvas_box(40, 20), flex_shrink: 0, border_width: 2, }
    let node = if on_text {
      let paint = { ..@engine.PaintStyle::default(), fill: fill.on_text(), }
      @signal.NodeHandle::text(
        clip.scope(),
        driver.scene(),
        12UL,
        "ink",
        layout~,
        paint~,
      )
    } else {
      let paint = { ..@engine.PaintStyle::default(), fill: fill.on_border(), }
      @signal.NodeHandle::box(
        clip.scope(),
        driver.scene(),
        12UL,
        layout~,
        paint~,
      )
    }
    assert_true(clip.append(node))
    assert_true(
      driver.surface_ext().loop_fill_phase(node, from=0, to=1, period_ms=100UL),
    )
    // Below the clip.
    assert_true(canvas_frame(driver) is Staged(_))
    assert_false(driver.needs_frame() || driver.ext_needs_frame())
    driver.scene().set_scroll_offset(clip.id(), 0, 20)
    assert_true(canvas_frame(driver) is Staged(_))
    assert_true(driver.ext_needs_frame())
    let layouts = driver.layout_runs()
    let shapes = [0UL, 25_000_000UL].map(now => {
      driver.set_frame_time_ns(now)
      canvas_frame(driver) |> ignore
      let p = driver.staged_ext_packet().unwrap()
      let (_, e) = @engine.decode_sidecar_ext(p.base, p.sidecar.unwrap(), 24U)
      match e.unwrap().entries {
        [FillText(_, Stripes(at, _, _), _)] if on_text => at.to_double()
        [FillBorder(_, Stripes(at, _, _), _)] if !on_text => at.to_double()
        other => fail("no single fill in \{other.length()}")
      }
    })
    // A quarter of a period of 8, on either side of a line.
    let moved = shapes[0] - shapes[1]
    assert_true(
      (moved - 2).abs() < 0.001 || (moved + 6).abs() < 0.001,
      msg="\{moved}",
    )
    assert_eq(driver.layout_runs(), layouts)
    node.scope().dispose()
    canvas_frame(driver) |> ignore
    assert_false(driver.needs_frame() || driver.ext_needs_frame())
  }
}

///|
test "a fill starting at the bottom of the clip cannot keep the window awake" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let clip = picture_scroller(driver, root)
  let node = moving_card(clip)
  assert_true(
    driver.surface_ext().loop_fill_phase(node, from=0, to=1, period_ms=100UL),
  )
  assert_true(canvas_frame(driver) is Staged(_))
  assert_false(driver.ext_needs_frame())
  driver.scene().set_scroll_offset(clip.id(), 0, 1)
  assert_true(canvas_frame(driver) is Staged(_))
  assert_true(driver.ext_needs_frame())
}
