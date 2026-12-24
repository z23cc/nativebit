///|
fn moving_value(m : MotionFixture) -> @signal.MotionValue raise {
  motion_frame(m)
  let v = m.ext.motion_value(m.node.scope(), 0).unwrap()
  assert_true(v.bind(m.node, TranslateX))
  v
}

///|
fn drain_motion(m : MotionFixture) -> Unit raise {
  assert_true(m.f.driver.ext_needs_frame())
  match motion_begin(m) {
    Staged(_) => m.f.driver.on_submit_result_ext(Accepted)
    Unchanged => ()
    _ => fail("expected a visible frame")
  }
}

///|
test "motion interruption preserves speed for springs and coast, timed takes its own slope" {
  let m = motion_fixture()
  let v = moving_value(m)
  let results = []
  let done = r => results.push(r)
  assert_true(v.to(100, Timed(1000, Linear), done~))
  motion_frame(m, dt=250_000_000UL)
  assert_eq(motion_position(m), 25.0)
  assert_eq(m.f.driver.effect_runs_in_frame(), 0)
  assert_true(v.to(0, Spring(@engine.SpringConfig::snappy()), done~))
  assert_eq(v.read(), (25.0, 100.0))
  assert_true(v.coast(min=0, max=30, done~))
  assert_eq(v.read(), (25.0, 100.0))
  assert_true(v.to(0, Timed(500, Linear), done~))
  assert_eq(v.read(), (25.0, -50.0))
  motion_frame(m, dt=250_000_000UL)
  assert_true(results is [Interrupted, Interrupted, Interrupted])
  v.stop()
  assert_eq(v.read(), (12.5, 0.0))
  assert_true(v.jump(42))
  motion_frame(m)
  assert_eq(motion_position(m), 42.0)
  assert_true(results is [Interrupted, Interrupted, Interrupted, Interrupted])
  motion_idle(m)
}

///|
test "motion Retry freezes the packet and finishes only after acceptance" {
  let m = motion_fixture()
  let v = moving_value(m)
  let results = []
  assert_true(v.to(100, Timed(100, InOut), done=r => results.push(r)))
  motion_frame(m, dt=100_000_000UL, result=Retry)
  let d = m.f.driver
  let packet = d.staged_packet().unwrap()
  assert_true(motion_begin(m) is HeldForRetry)
  assert_true(physical_equal(packet, d.staged_packet().unwrap()))
  assert_eq(motion_position(m), 0.0)
  assert_true(results.is_empty())
  d.on_submit_result_ext(Accepted)
  assert_true(results.is_empty())
  assert_eq(motion_position(m), 100.0)
  drain_motion(m)
  assert_true(results is [Finished])
  motion_idle(m)
}

///|
test "motion hidden window retires Retry and catches up exactly once" {
  let m = motion_fixture()
  let v = moving_value(m)
  let d = m.f.driver
  let results = []
  assert_true(v.coast(speed=-200, min=-10, max=10, done=r => results.push(r)))
  motion_frame(m, dt=100_000_000UL, result=Retry)
  d.set_occluded(true)
  assert_false(d.needs_frame())
  assert_false(d.ext_needs_frame())
  assert_true(results.is_empty())
  d.set_occluded(false)
  motion_frame(m, dt=1_000_000_000UL)
  assert_eq(motion_position(m), -10.0)
  drain_motion(m)
  assert_true(results is [Finished])
  motion_idle(m)
}

///|
test "motion dispose in done cancels later callbacks of the same owner" {
  let m = motion_fixture()
  let v = moving_value(m)
  let sc = m.node.scope()
  let u = m.ext.motion_value(sc, 1).unwrap()
  let results = []
  assert_true(
    v.to(1, Timed(0, Linear), done=r => {
      results.push(r)
      sc.dispose()
    }),
  )
  assert_true(u.to(2, Timed(0, Out), done=r => results.push(r)))
  motion_frame(m)
  drain_motion(m)
  assert_true(results is [Finished])
  assert_false(m.node.is_alive())
  assert_false(u.jump(0))
  motion_idle(m)
}

///|
test "motion reduced motion settles delayed and running values without replay" {
  let m = motion_fixture()
  let v = moving_value(m)
  let results = []
  assert_true(
    v.to(20, Timed(1000, In), delay_ms=300, done=r => results.push(r)),
  )
  motion_frame(m, dt=100_000_000UL)
  motion_idle(m)
  assert_eq(m.f.driver.work_wait_ms(m.f.driver.frame_ms(), -1), 200)
  m.ext.set_reduced_motion(true)
  assert_true(m.f.driver.ext_needs_frame())
  motion_frame(m)
  assert_eq(motion_position(m), 20.0)
  drain_motion(m)
  assert_true(results is [Finished])
  m.ext.set_reduced_motion(false)
  motion_frame(m)
  assert_eq(motion_position(m), 20.0)
  assert_true(v.to(90, Spring(@engine.SpringConfig::gentle())))
  motion_frame(m)
  assert_true(motion_position(m) < 90.0)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  assert_eq(motion_position(m), 90.0)
  motion_idle(m)
}

///|
test "motion last frame byte-identical to static transform and paint" {
  let m = motion_fixture()
  let p = motion_fixture()
  for a in [m, p] {
    a.node.bind_paint(() => {
      Some({ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(210, 0, 220), })
    })
    motion_frame(a)
  }
  let v = m.ext.motion_value(m.f.scope, 0).unwrap()
  assert_true(v.bind(m.node, TranslateX, gain=40, bias=10))
  assert_true(v.bind(m.node, Opacity, gain=0.5, bias=0.5))
  assert_true(v.to(1, Timed(200, Bezier(0.4, 0, 0.6, 1))))
  for i in 0..<2 {
    p.target.set(if i == 0 { 30 } else { 50 })
    motion_frame(p, dt=100_000_000UL)
    motion_frame(m, dt=100_000_000UL)
    assert_eq(motion_position(m), motion_position(p))
    let (bytes, side, caps) = m.ext.last_accepted().unwrap()
    let (plain, other, want) = p.ext.last_accepted().unwrap()
    assert_true((bytes == plain) == (i == 1))
    assert_true(side == other && caps == want)
  }
  motion_idle(m)
}

///|
test "motion rejects invalid parameters and duplicate writers without stopping" {
  let m = motion_fixture()
  let v = moving_value(m)
  let f = fx()
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(m.ext.motion_value(f.scope, 1) is None)
  assert_true(m.ext.motion_value(m.f.scope, nan) is None)
  assert_true(v.to(1, Timed(100, Out)))
  assert_false(v.to(2, Timed(1, Bezier(-1, 0, 0, 0))))
  assert_false(v.to(2, Timed(-1, Linear)))
  assert_false(v.jump(inf))
  assert_false(v.coast(min=1, max=0))
  assert_false(v.coast(min=0, max=2, speed=nan))
  assert_false(v.bind(f.root, Opacity))
  assert_false(v.bind(m.node, Opacity, gain=nan))
  assert_false(v.bind(m.node, Bg))
  assert_false(v.bind(m.node, TranslateX))
  assert_false(m.ext.set_springs(m.node, [motion_x()]))
  assert_true(
    m.ext.set_springs(m.node, [
      @engine.SpringSpec::new(Opacity, @engine.SpringConfig::snappy()),
    ]),
  )
  assert_false(v.bind(m.node, Opacity))
  motion_frame(m, dt=100_000_000UL)
  assert_eq(motion_position(m), 1.0)
}

///|
test "motion delay uses a deadline and one value drives two nodes and both axes" {
  let m = motion_fixture()
  m.target.set(15)
  let v = moving_value(m)
  assert_true(v.bind(m.node, TranslateY, gain=2, bias=1))
  let other = @signal.NodeHandle::box(
    m.f.scope.child(),
    m.f.scene(),
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(60)).with_h(Pt(30)),
  )
  assert_true(m.f.root.append(other))
  assert_true(v.bind(other, TranslateX, gain=3))
  assert_true(v.to(10, Timed(100, Linear), delay_ms=200))
  motion_frame(m, dt=0UL)
  motion_idle(m)
  assert_eq(motion_position(m), 0.0)
  assert_eq(m.ext.presented_rect(m.node).unwrap().y, 1.0)
  m.f.driver.set_frame_time_ns(m.now + 250_000_000UL)
  assert_true(m.f.driver.needs_frame())
  motion_frame(m, dt=250_000_000UL)
  assert_eq(motion_position(m), 5.0)
  assert_eq(m.ext.presented_rect(m.node).unwrap().y, 11.0)
  assert_eq(m.ext.presented_rect(other).unwrap().x, 15.0)
  motion_frame(m, dt=50_000_000UL)
  motion_idle(m)
}

///|
test "motion reinstall drops the old registry and its deadline" {
  let m = motion_fixture()
  let v = moving_value(m)
  assert_true(v.to(1, Timed(20, Linear), delay_ms=200))
  motion_frame(m)
  assert_true(m.ext.install())
  assert_false(v.jump(5))
  assert_eq(m.ext.part_count(), 0)
  assert_eq(m.f.driver.work_wait_ms(m.f.driver.frame_ms(), -1), -1)
  let u = m.ext.motion_value(m.f.scope, 5).unwrap()
  assert_true(u.bind(m.node, TranslateX))
  motion_frame(m)
  assert_eq(motion_position(m), 5.0)
  motion_idle(m)
}
