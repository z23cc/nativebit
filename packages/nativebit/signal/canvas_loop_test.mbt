///|
/// A canvas that loops once a second in `clip`, below a spacer that hides it
/// until the clip scrolls by 20. `phases` takes one entry per draw.
fn looping_canvas(
  driver : @signal.SceneDriver,
  clip : @signal.NodeHandle,
  phases : Array[Double],
) -> @signal.NodeHandle raise {
  let node = @signal.NodeHandle::box(
    clip.scope().child(),
    driver.scene(),
    2UL,
    layout={ ..canvas_box(40, 20), flex_shrink: 0, },
  )
  assert_true(clip.append(node))
  driver.bind_canvas(
    node,
    size => {
      phases.push(size.phase())
      size.buffer()
    },
    loop_ms=1000UL,
  )
  node
}

///|
/// What a host does at `ms`: frames for as long as the window asks for one, and
/// then how long it may sleep.
fn loop_at(driver : @signal.SceneDriver, ms : UInt64) -> Int32 raise {
  driver.set_frame_time_ns(ms * 1_000_000UL)
  for _ in 0..<4 {
    if !driver.ext_needs_frame() && !driver.needs_frame() {
      return driver.picture_wait_ms(-1)
    }
    canvas_frame(driver) |> ignore
  }
  fail("the window never sleeps")
}

///|
test "a canvas loop draws at most 30 times a second, each on its own step" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let phases = []
  looping_canvas(driver, root, phases) |> ignore
  // A 120 Hz display.
  for i in 0UL..<120UL {
    let wait = loop_at(driver, 1000UL + i * 1000UL / 120UL)
    assert_true(wait > 0 && wait <= 34)
  }
  assert_true(phases.length() is (30..<=31))
  assert_eq(port.upload_count(), phases.length())
  for i in 1..<phases.length() {
    let step = phases[i] - phases[i - 1]
    let step = if step < 0.0 { step + 1.0 } else { step }
    assert_true((step - 1.0 / 30.0).abs() < 0.001)
  }
}

///|
test "a canvas loop leaves out steps where frames are slow" {
  let cost = Ref(0.0)
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(
    Some(@signal.SurfaceHost::new(port, frame_cost_ms=() => cost.val)),
  )
  let phases = []
  looping_canvas(driver, root, phases) |> ignore
  let mut second = 1UL
  let draws = (ms : Double) => {
    cost.val = ms
    let before = phases.length()
    second += 1UL
    for i in 0UL..<60UL {
      loop_at(driver, second * 1000UL + i * 1000UL / 60UL) |> ignore
    }
    phases.length() - before
  }
  assert_true(draws(0) is (29..<=31))
  assert_true(draws(3.9) is (29..<=31))
  assert_true(draws(4) is (14..<=16))
  assert_true(draws(12.2) is (7..<=9))
  // It never stops, however slow the page is, and picks up speed again.
  assert_true(draws(5000) is (2..<=3))
  assert_true(draws(0.0 / 0.0) is (29..<=31))
  cost.val = 12.2
  assert_true(loop_at(driver, second * 1000UL + 1000UL) is (100..<=134))
}

///|
test "a canvas loop sleeps out of view, in a hidden window and after its end" {
  let (driver, root, port) = canvas_window()
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let clip = picture_scroller(driver, root)
  let phases = []
  let node = looping_canvas(driver, clip, phases)
  for ms in [1000UL, 1100UL, 1200UL] {
    assert_eq(loop_at(driver, ms), -1)
  }
  assert_eq(phases.length(), 0)
  driver.scene().set_scroll_offset(clip.id(), 0, 20)
  assert_true(loop_at(driver, 1250UL) > 0)
  assert_eq(phases.length(), 1)
  driver.scene().set_scroll_offset(clip.id(), 0, 0)
  for ms in [1300UL, 1400UL] {
    assert_eq(loop_at(driver, ms), -1)
  }
  assert_eq(phases.length(), 1)
  driver.scene().set_scroll_offset(clip.id(), 0, 20)
  assert_true(loop_at(driver, 1500UL) > 0)
  assert_eq(phases.length(), 2)
  driver.set_occluded(true)
  for ms in [1600UL, 1700UL] {
    driver.set_frame_time_ns(ms * 1_000_000UL)
    assert_false(driver.ext_needs_frame())
    assert_eq(driver.picture_wait_ms(-1), -1)
  }
  assert_eq((phases.length(), port.upload_count()), (2, 2))
  driver.set_occluded(false)
  assert_true(loop_at(driver, 1800UL) > 0)
  assert_eq(phases.length(), 3)
  // It picks up where the clock is, not where it stopped.
  assert_true((phases[2] - 0.8).abs() < 0.034)
  node.scope().dispose()
  assert_eq(loop_at(driver, 1900UL), -1)
  assert_eq((phases.length(), port.live_count()), (3, 0))
}

///|
test "a canvas loop rests at its first picture while motion is reduced" {
  for system in [true, false] {
    let (driver, root, port) = canvas_window()
    let reduced = Ref(true)
    driver.set_surface_host(
      Some(
        @signal.SurfaceHost::new(port, reduced_motion=() => {
          system && reduced.val
        }),
      ),
    )
    driver.surface_ext().set_reduced_motion(!system)
    let phases = []
    looping_canvas(driver, root, phases) |> ignore
    for ms in [1250UL, 1500UL, 1750UL] {
      assert_eq(loop_at(driver, ms), -1)
    }
    assert_eq(phases, [0.0])
    reduced.val = false
    driver.surface_ext().set_reduced_motion(false)
    assert_true(loop_at(driver, 1750UL) > 0)
    assert_eq(phases.length(), 2)
    assert_true(phases[1] > 0.7)
    reduced.val = true
    driver.surface_ext().set_reduced_motion(!system)
    assert_eq(loop_at(driver, 1800UL), -1)
    assert_eq(loop_at(driver, 1900UL), -1)
    assert_eq((phases.length(), phases[2]), (3, 0.0))
  }
}

///|
test "a canvas loop that gets no surface owes no frame" {
  let (driver, root, _) = canvas_window()
  let port = @engine.MockPixelPort::new(max_size=8)
  driver.set_surface_host(Some(@signal.SurfaceHost::new(port)))
  let phases = []
  looping_canvas(driver, root, phases) |> ignore
  assert_eq(loop_at(driver, 1000UL), -1)
  assert_eq(loop_at(driver, 1100UL), -1)
  assert_eq(phases.length(), 0)
}
