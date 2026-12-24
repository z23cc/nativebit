///|
test "keyframes reverse each easing and inherit the outgoing slope at stops" {
  let stops : Array[(Int32, Double, @engine.Ease)] = [
    (100, 10, In),
    (300, 40, Linear),
  ]
  let t = @engine.MotionTrack::frames(0, stops, plays=2, alternate=true).unwrap()
  stops.clear()
  assert_eq(t.sample(50_000_000UL), (2.5, 100.0, false))
  assert_eq(t.sample(100_000_000UL), (10.0, 150.0, false))
  assert_eq(t.sample(300_000_000UL), (40.0, -150.0, false))
  assert_eq(t.sample(400_000_000UL), (25.0, -150.0, false))
  assert_eq(t.sample(500_000_000UL), (10.0, -200.0, false))
  assert_eq(t.sample(550_000_000UL), (2.5, -100.0, false))
  assert_eq(t.sample(600_000_000UL), (0.0, 0.0, true))
}

///|
test "keyframes count passes with integer time including beyond double precision" {
  let t = @engine.MotionTrack::frames(3, [(1, 4, Linear)], plays=0).unwrap()
  assert_eq(t.sample(10_000_000_000_000_000UL), (3.0, 1000.0, false))
  let (x, _, _) = t.sample(10_000_000_000_000_001UL)
  assert_true((x - 3.000001).abs() < 0.000000001)
  let finite = @engine.MotionTrack::frames(
    3,
    [(100, 4, Linear)],
    plays=3,
    alternate=true,
  ).unwrap()
  assert_eq(finite.sample(300_000_000UL), (4.0, 0.0, true))
}

///|
test "motion ramp is linear premultiplied, clamps and preserves transparent stops" {
  let black = @nb.Color::rgb(0, 0, 0)
  let white = @nb.Color::rgb(255, 255, 255)
  let clear = @nb.Color::rgba(0, 0, 255, 0)
  let stops : Array[(Double, @nb.Color, @engine.Ease)] = [
    (-1, black, Linear),
    (0, white, Linear),
    (1, clear, In),
    (2, black, Out),
  ]
  let ramp = @engine.MotionRamp::new(stops).unwrap()
  stops.clear()
  assert_true(ramp.color(-2) == black)
  assert_true(ramp.color(-0.5) == @nb.Color::rgb(188, 188, 188))
  assert_true(ramp.color(0) == white)
  assert_true(ramp.color(0.5) == @nb.Color::rgba(255, 255, 255, 191))
  assert_true(ramp.color(1) == clear)
  assert_true(ramp.color(3) == black)
}

///|
test "keyframes interrupted in reverse hand negative speed to spring" {
  let m = motion_fixture()
  let v = moving_value(m)
  let results = []
  assert_true(
    v.frames([(100, 10, Linear)], plays=0, alternate=true, delay_ms=100, done=r => {
      results.push(r)
    }),
  )
  motion_frame(m, dt=50_000_000UL)
  motion_idle(m)
  motion_frame(m, dt=200_000_000UL)
  assert_eq(v.read(), (5.0, -100.0))
  assert_eq(m.f.driver.effect_runs_in_frame(), 0)
  assert_true(v.to(20, Spring(@engine.SpringConfig::snappy())))
  assert_eq(v.read(), (5.0, -100.0))
  motion_frame(m)
  assert_true(results is [Interrupted])
}

///|
test "keyframes hidden Retry catches up once and reduced motion parks loops" {
  let m = motion_fixture()
  let v = moving_value(m)
  let results = []
  let d = m.f.driver
  assert_true(v.jump(4))
  assert_true(
    v.frames([(10, 12, Linear)], plays=3, alternate=true, done=r => {
      results.push(r)
    }),
  )
  motion_frame(m, dt=12_000_000UL, result=Retry)
  d.set_occluded(true)
  motion_idle(m)
  d.set_occluded(false)
  motion_frame(m, dt=900_000_000UL)
  assert_eq(motion_position(m), 12.0)
  assert_true(results.is_empty())
  drain_motion(m)
  assert_true(results is [Finished])
  assert_true(v.frames([(100, 0, Linear)], plays=0, done=r => results.push(r)))
  motion_frame(m, dt=50_000_000UL)
  assert_eq(motion_position(m), 6.0)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  assert_eq(motion_position(m), 12.0)
  drain_motion(m)
  assert_true(results is [Finished, Finished])
  motion_idle(m)
}

///|
test "keyframes reject invalid stops or color writers without interrupting a run" {
  let m = motion_fixture()
  let v = moving_value(m)
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(v.frames([(100, 5, Linear)]))
  assert_false(v.frames([]))
  assert_false(v.frames([(0, 1, Linear)]))
  assert_false(v.frames([(1, 0, In), (1, 2, InOut)]))
  assert_false(v.frames([(100, nan, Linear)]))
  assert_false(v.frames([(100, 0, Linear)], plays=-1))
  assert_false(v.frames([(100, 1, Bezier(0.4, 0, inf, 1))]))
  let red = @nb.Color::rgb(255, 0, 0)
  let ramp : Array[(Double, @nb.Color, @engine.Ease)] = [
    (0, red, Linear),
    (1, red, In),
  ]
  assert_false(v.bind_color(m.node, Opacity, ramp))
  assert_false(v.bind_color(m.node, Bg, []))
  assert_false(v.bind_color(m.node, Bg, [(0, red, Linear), (0, red, Linear)]))
  assert_false(v.bind_color(m.node, Bg, [(0, red, Linear), (inf, red, In)]))
  assert_true(v.bind_color(m.node, Bg, ramp))
  assert_false(v.bind_color(m.node, Bg, ramp))
  assert_false(
    m.ext.set_springs(m.node, [
      @engine.SpringSpec::new(Bg, @engine.SpringConfig::snappy()),
    ]),
  )
  motion_frame(m, dt=100_000_000UL)
  assert_eq(motion_position(m), 5.0)
}

///|
test "keyframe colors change paint together then match the static packet byte for byte" {
  let m = motion_fixture()
  let p = motion_fixture()
  let start = @nb.Color::rgb(220, 20, 10)
  let finish = @nb.Color::rgb(7, 80, 180)
  for a in [m, p] {
    a.node.bind_paint(() => {
      Some({
        ..@engine.PaintStyle::default(),
        bg: finish,
        border_color: finish,
      })
    })
    motion_frame(a)
  }
  let v = m.ext.motion_value(m.f.scope, 0).unwrap()
  let colors : Array[(Double, @nb.Color, @engine.Ease)] = [
    (0, start, Linear),
    (1, finish, Linear),
  ]
  for prop in [@engine.SpringProp::Bg, BorderColor] {
    assert_true(v.bind_color(m.node, prop, colors))
  }
  assert_true(v.frames([(100, 1, Linear)]))
  for i in 0..<2 {
    p.f.scene().mark_dirty(@engine.dirty_paint)
    motion_frame(p, dt=50_000_000UL)
    motion_frame(m, dt=50_000_000UL)
    let (bytes, side, caps) = m.ext.last_accepted().unwrap()
    let (plain, other, want) = p.ext.last_accepted().unwrap()
    assert_true((bytes == plain) == (i == 1))
    assert_true(side == other && caps == want)
  }
  motion_idle(m)
}
