///|
priv struct MotionFixture {
  f : Fx
  ext : @signal.WorkbenchExt
  node : @signal.NodeHandle
  target : @signal.Signal[Float]
  mut now : UInt64
}

///|
fn motion_fixture(reduced~ : Bool = false) -> MotionFixture raise {
  let f = fx()
  let ext = @signal.WorkbenchExt::new(f.driver)
  assert_true(ext.install())
  if reduced {
    ext.set_reduced_motion(true)
  }
  let node = @signal.NodeHandle::box(
    f.scope.child(),
    f.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80.0)).with_h(Pt(40.0)),
  )
  assert_true(f.root.append(node))
  let target = node.scope().signal((0.0 : Float))
  ext.bind_transform(node, () => {
    ..@engine.TransformStyle::default(),
    translate_x_pt: target.get(),
  })
  { f, ext, node, target, now: 1_000_000_000UL, }
}

///|
fn motion_x(initial~ : @engine.SpringInitial = None) -> @engine.SpringSpec {
  @engine.SpringSpec::new(TranslateX, @engine.SpringConfig::snappy(), initial~)
}

///|
fn motion_step(
  m : MotionFixture,
  dt~ : UInt64 = 16_000_000UL,
  submit~ : (FixedArray[Byte]) -> @engine.SubmitResult = _ => Accepted,
) -> @signal.FrameOutcome {
  m.now += dt
  m.f.driver.set_frame_time_ns(m.now)
  m.f.driver.frame_ext(
    @engine.DeterministicMetricsShaper::new(),
    viewport_w=480,
    viewport_h=640,
    submit~,
  )
}

///|
fn motion_frame(
  m : MotionFixture,
  dt~ : UInt64 = 16_000_000UL,
  result~ : @engine.SubmitResult = Accepted,
) -> Unit raise {
  assert_eq(motion_step(m, dt~, submit=_ => result), Staged(result))
}

///|
fn motion_position(m : MotionFixture) -> Float {
  m.ext.presented_rect(m.node).unwrap().x
}

///|
fn motion_idle(m : MotionFixture) -> Unit raise {
  assert_eq(m.f.scene().active_spring_count(), 0)
  assert_false(m.f.driver.needs_frame())
  assert_false(m.f.driver.ext_needs_frame())
}

///|
fn motion_start() -> MotionFixture raise {
  let m = motion_fixture()
  assert_true(m.f.ui.transition(m.node, m.ext, [motion_x()]))
  motion_frame(m)
  m.target.set(100.0)
  motion_frame(m)
  assert_eq(motion_position(m), 0.0)
  assert_true(m.f.driver.ext_needs_frame())
  motion_frame(m)
  let x = motion_position(m)
  assert_true(x > 0.0 && x < 100.0)
  m
}

///|
fn motion_settle(m : MotionFixture, target : Float) -> Unit raise {
  for _ in 0..<200 {
    if !m.f.driver.ext_needs_frame() {
      break
    }
    motion_frame(m)
  }
  assert_eq(motion_position(m), target)
  motion_idle(m)
}

///|
test "transition moves through an intermediate position and settles" {
  motion_settle(motion_start(), 100.0)
}

///|
test "transition retargets from the current presentation without a jump" {
  let m = motion_start()
  let before = motion_position(m)
  m.target.set(0.0)
  // Sample at the same instant to isolate any jump from elapsed motion.
  motion_frame(m, dt=0UL)
  assert_eq(motion_position(m), before)
  motion_settle(m, 0.0)
}

///|
fn motion_alpha(m : MotionFixture) -> Int32 raise {
  let (base, _, _) = m.ext.last_accepted().unwrap()
  let quads = @engine.decode_packet(base).quads
  assert_eq(quads.length(), 1)
  quads[0].fill.a()
}

///|
test "reduced motion snaps transform and opacity on the next accepted frame" {
  let m = motion_fixture()
  let opacity = m.node.scope().signal((1.0 : Float))
  m.node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(30, 90, 180),
      opacity: opacity.get(),
    })
  })
  assert_true(
    m.f.ui.transition(m.node, m.ext, [
      motion_x(),
      @engine.SpringSpec::new(Opacity, @engine.SpringConfig::snappy()),
    ]),
  )
  motion_frame(m)
  assert_eq(motion_alpha(m), 255)
  m.target.set(100.0)
  opacity.set(0.2)
  motion_frame(m)
  motion_frame(m)
  let x = motion_position(m)
  let alpha = motion_alpha(m)
  assert_true(x > 0.0 && x < 100.0)
  assert_true(alpha > 51 && alpha < 255)
  m.ext.set_reduced_motion(true)
  assert_true(m.ext.reduced_motion())
  motion_frame(m)
  assert_eq(motion_position(m), 100.0)
  assert_eq(motion_alpha(m), 51)
  motion_idle(m)
  assert_eq(motion_step(m), Unchanged)
}

///|
test "a transition declared while reduced resumes without replaying its initial value" {
  let m = motion_fixture(reduced=true)
  assert_true(
    m.f.ui.transition(m.node, m.ext, [motion_x(initial=Scalar(80.0))]),
  )
  motion_frame(m)
  assert_eq(motion_position(m), 0.0)
  motion_idle(m)
  m.target.set(40.0)
  motion_frame(m)
  assert_eq(motion_position(m), 40.0)
  motion_idle(m)
  m.ext.set_reduced_motion(false)
  assert_false(m.ext.reduced_motion())
  motion_frame(m)
  assert_eq(motion_position(m), 40.0)
  motion_idle(m)
  m.target.set(100.0)
  motion_frame(m)
  assert_eq(motion_position(m), 40.0)
  motion_frame(m)
  let x = motion_position(m)
  assert_true(x > 40.0 && x < 100.0)
}

///|
test "toggling reduced motion during submit schedules both the snap and the new baseline" {
  let m = motion_start()
  assert_true(
    motion_step(m, submit=_ => {
      m.f.driver.invoke_app(() => m.ext.set_reduced_motion(true))
      Accepted
    })
    is Staged(Accepted),
  )
  assert_true(motion_position(m) < 100.0)
  assert_true(m.f.driver.needs_frame())
  motion_frame(m)
  assert_eq(motion_position(m), 100.0)
  motion_idle(m)

  m.target.set(40.0)
  assert_true(
    motion_step(m, submit=_ => {
      m.f.driver.invoke_app(() => m.ext.set_reduced_motion(false))
      Accepted
    })
    is Staged(Accepted),
  )
  assert_eq(motion_position(m), 40.0)
  assert_true(m.f.driver.needs_frame())
  motion_frame(m)
  motion_idle(m)
  m.target.set(0.0)
  motion_frame(m)
  assert_eq(motion_position(m), 40.0)
  motion_frame(m)
  let x = motion_position(m)
  assert_true(x > 0.0 && x < 40.0)
}

///|
test "NeedFull keeps the old presentation until the snap is accepted" {
  let m = motion_start()
  let before = motion_position(m)
  m.ext.set_reduced_motion(true)
  motion_frame(m, result=NeedFull)
  assert_eq(motion_position(m), before)
  assert_true(m.f.driver.needs_frame())
  motion_frame(m)
  assert_eq(motion_position(m), 100.0)
  motion_idle(m)
}

///|
test "disposing a reduced node drops its transition and rejects new declarations" {
  let m = motion_fixture(reduced=true)
  assert_true(m.f.ui.transition(m.node, m.ext, [motion_x()]))
  motion_frame(m)
  m.node.scope().dispose()
  motion_frame(m)
  assert_false(m.f.ui.transition(m.node, m.ext, [motion_x()]))
  m.ext.set_reduced_motion(false)
  motion_idle(m)
  assert_eq(motion_step(m), Unchanged)
}

///|
test "a turn moves on its spring to the number and settles there" {
  let m = motion_fixture()
  m.ext.set_host_caps(@engine.host_cap_all)
  let angle = m.node.scope().signal((350.0 : Float))
  let lean = m.node.scope().signal((0.0 : Float))
  m.f.ui.turn(
    m.node,
    () => angle.get(),
    skew=() => lean.get(),
    pivot=(0.0, 0.0),
    spring=@engine.SpringConfig::critical(400.0),
  )
  // Where the right end of the top edge is, and so the angle.
  let shown = () => {
    let (x, y) = m.f
      .scene()
      .accepted_node(m.node.id())
      .unwrap()
      .window_point(80.0, 0.0)
    @math.atan2(y.to_double(), x.to_double()) * 180.0 / @math.PI
  }
  motion_frame(m)
  assert_true((shown() + 10.0).abs() < 0.01)
  angle.set(370.0)
  motion_frame(m)
  assert_true((shown() + 10.0).abs() < 0.01)
  let mut last = shown()
  let mut steps = 0
  while m.f.driver.ext_needs_frame() {
    motion_frame(m)
    let now = shown()
    assert_true(now >= last - 0.001 && now < 10.01, msg="\{last} then \{now}")
    last = now
    steps += 1
    assert_true(steps < 200)
  }
  assert_true(steps > 5 && (last - 10.0).abs() < 0.001)
  motion_idle(m)
  // A lean stops at 80 degrees, also when the spring starts from there.
  let foot = () => {
    m.f.scene().accepted_node(m.node.id()).unwrap().window_point(0.0, 40.0)
  }
  angle.set(0.0)
  lean.set(500.0)
  for _ in 0..<200 {
    if m.f.driver.needs_frame() || m.f.driver.ext_needs_frame() {
      motion_frame(m)
    }
  }
  let tan = @math.tan(80.0 * @math.PI / 180.0)
  assert_true((foot().0.to_double() - 40.0 * tan).abs() < 0.01)
}

///|
test "a transform bound to a node of another window moves no node" {
  let binds : Array[(MotionFixture, @signal.NodeHandle) -> Unit] = [
    (m, node) => m.f.ui.turn(node, () => 90.0),
    (m, node) => {
      m.f.ui.turn(node, () => 90.0, spring=@engine.SpringConfig::snappy())
    },
    (m, node) => {
      m.ext.bind_transform(node, () => {
        ..@engine.TransformStyle::default(),
        scale_x: 2.0,
      })
    },
    (m, node) => m.ext.bind_zoom(node, () => (2.0, 5.0, 5.0)),
  ]
  for bind in binds {
    let here = motion_fixture()
    let there = motion_fixture()
    // The same slot and generation in two scenes.
    assert_eq(here.node.id(), there.node.id())
    for m in [here, there] {
      m.ext.set_host_caps(@engine.host_cap_all)
      motion_frame(m)
    }
    let before = here.ext.presented_rect(here.node).unwrap()
    bind(here, there.node)
    for m in [here, there] {
      assert_eq(motion_step(m), Unchanged)
      assert_true(m.ext.presented_rect(m.node).unwrap() == before)
    }
  }
}

///|
test "a pressed node can turn and lean" {
  let m = motion_fixture()
  m.ext.set_host_caps(@engine.host_cap_all)
  m.ext.bind_transform(m.node, () => @engine.TransformStyle::default(), deltas=[
    {
      mask: @engine.StateMask::hover(),
      patch: @engine.TransformPatch::new().rotate(90.0).skew(0.0),
    },
  ])
  motion_frame(m)
  let rect = m.ext.presented_rect(m.node).unwrap()
  assert_eq((rect.w, rect.h), (80.0, 40.0))
  m.f.driver.push_pointer(40.0, 20.0, Move)
  motion_frame(m)
  let rect = m.ext.presented_rect(m.node).unwrap()
  assert_eq((rect.w, rect.h), (40.0, 80.0))
}

///|
test "clearing a running transition succeeds once and snaps on the next frame" {
  let m = motion_start()
  assert_true(m.f.ui.transition(m.node, m.ext, []))
  assert_false(m.f.ui.transition(m.node, m.ext, []))
  motion_frame(m)
  assert_eq(motion_position(m), 100.0)
  motion_idle(m)
}

///|
test "transition rejects another driver's extension or node" {
  let a = motion_fixture()
  let b = motion_fixture()
  assert_false(a.f.ui.transition(a.node, b.ext, [motion_x()]))
  assert_false(a.f.ui.transition(b.node, a.ext, [motion_x()]))
}

///|
test "setting the current reduced motion preference requests no frame" {
  let m = motion_fixture()
  assert_true(m.f.ui.transition(m.node, m.ext, [motion_x()]))
  motion_frame(m)
  m.ext.set_reduced_motion(false)
  motion_idle(m)
  assert_eq(motion_step(m), Unchanged)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  m.ext.set_reduced_motion(true)
  motion_idle(m)
  assert_eq(motion_step(m), Unchanged)
}
