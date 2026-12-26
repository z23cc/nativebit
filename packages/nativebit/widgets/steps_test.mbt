///|
test "steps include the requested endpoints and have zero velocity at each jump" {
  let track = (p : @engine.StepPosition) => {
    @engine.MotionTrack::to(0, 8, 12, Timed(300, Steps(3, p))).unwrap()
  }
  for
    (pos, expected) in [
      (@engine.JumpStart, [4.0, 8.0, 12.0]),
      (JumpEnd, [0.0, 4.0, 8.0]),
      (JumpBoth, [3.0, 6.0, 9.0]),
      (JumpNone, [0.0, 6.0, 12.0]),
    ] {
    let t = track(pos)
    for i, x in expected {
      let at = i.to_uint64() * 100_000_000UL
      assert_eq(t.sample(at), (x, 0.0, false))
      assert_eq(t.sample(at + 99_999_999UL), (x, 0.0, false))
    }
    assert_eq(t.sample(300_000_000UL), (12.0, 0.0, true))
  }
  let many = @engine.MotionTrack::frames(
    0,
    [(100, 1, Steps(100, JumpEnd))],
    plays=2,
    alternate=true,
  ).unwrap()
  assert_eq(many.sample(29_000_000UL), (0.29, 0.0, false))
  assert_eq(many.sample(171_000_000UL), (0.29, 0.0, false))
}

///|
test "limited motion holds on unrelated frames and wakes for the exact final sample" {
  let m = motion_fixture()
  let v = moving_value(m)
  let d = m.f.driver
  let results = []
  assert_true(
    v.to(100, Timed(250, Linear), max_fps=5, done=r => results.push(r)),
  )
  motion_frame(m, dt=25_000_000UL)
  assert_eq(motion_position(m), 10.0)
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), 200)
  m.target.set(50.0)
  motion_frame(m, dt=100_000_000UL)
  assert_eq(motion_position(m), 10.0)
  assert_eq(v.read(), (10.0, 400.0))
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), 100)
  motion_frame(m, dt=100_000_000UL)
  assert_eq(motion_position(m), 90.0)
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), 25)
  motion_frame(m, dt=25_000_000UL, result=Retry)
  assert_true(results.is_empty())
  assert_eq(motion_position(m), 90.0)
  motion_frame(m, dt=0UL)
  assert_eq(motion_position(m), 100.0)
  drain_motion(m)
  assert_true(results is [Finished])
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), -1)
}

///|
test "limited animations share one deadline, catch up after hiding and settle immediately" {
  let m = motion_fixture()
  let v = moving_value(m)
  let d = m.f.driver
  let u = m.ext.motion_value(m.node.scope(), 0).unwrap()
  assert_true(v.frames([(1000, 100, Steps(10, JumpEnd))], plays=0, max_fps=10))
  assert_true(u.coast(min=0, max=100, speed=100, max_fps=20))
  motion_frame(m, dt=100_000_000UL)
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), 50)
  let x = u.read().0
  motion_frame(m, dt=50_000_000UL)
  assert_eq(motion_position(m), 10.0)
  assert_true(u.read().0 > x)
  d.set_occluded(true)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), -1)
  d.set_occluded(false)
  motion_frame(m, dt=1_200_000_000UL)
  assert_eq(motion_position(m), 30.0)
  assert_true(v.to(80, Spring(@engine.SpringConfig::snappy()), max_fps=2))
  motion_frame(m)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  assert_eq(motion_position(m), 80.0)
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), -1)
}

///|
test "invalid counts and frame limits preserve the previous animation" {
  let m = motion_fixture()
  let v = moving_value(m)
  assert_true(v.to(10, Timed(100, Linear)))
  assert_false(v.to(0, Timed(1, Steps(1, JumpNone))))
  assert_false(v.frames([(100, 5, Steps(0, JumpBoth))]))
  assert_false(v.frames([(100, 5, Steps(-2, JumpEnd))]))
  assert_false(v.to(1, Timed(100, Linear), max_fps=0))
  assert_false(v.frames([(100, 1, In)], max_fps=-1))
  assert_false(v.coast(min=0, max=1, max_fps=0))
  motion_frame(m, dt=50_000_000UL)
  assert_eq(motion_position(m), 5.0)
}

///|
test "a delayed 4 Hz loop has only four due frames per second and stops its timer" {
  let m = motion_fixture()
  let v = moving_value(m)
  let d = m.f.driver
  assert_true(
    v.frames([(1000, 100, Steps(4, JumpEnd))], plays=0, max_fps=4, delay_ms=100),
  )
  motion_frame(m, dt=50_000_000UL)
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), 50)
  motion_frame(m, dt=50_000_000UL)
  for i in 1..<5 {
    motion_idle(m)
    assert_eq(d.work_wait_ms(d.frame_ms(), -1), 250)
    d.set_frame_time_ns(m.now + 249_999_999UL)
    motion_idle(m)
    d.set_frame_time_ns(m.now + 250_000_000UL)
    assert_true(d.needs_frame())
    motion_frame(m, dt=250_000_000UL)
    assert_eq(motion_position(m), Float::from_int(i % 4 * 25))
  }
  v.stop()
  motion_frame(m)
  motion_idle(m)
  assert_eq(d.work_wait_ms(d.frame_ms(), -1), -1)
}
