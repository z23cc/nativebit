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
fn motion_begin(
  m : MotionFixture,
  dt~ : UInt64 = 16_000_000UL,
) -> @signal.FrameOutcome {
  m.now += dt
  m.f.driver.set_frame_time_ns(m.now)
  m.f.driver.begin_frame_ext(
    480.0,
    640.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
    @engine.DeterministicMetricsShaper::new(),
  )
}

///|
fn motion_frame(
  m : MotionFixture,
  dt~ : UInt64 = 16_000_000UL,
  result~ : @engine.SubmitResult = Accepted,
) -> Unit raise {
  assert_true(motion_begin(m, dt~) is Staged(_))
  m.f.driver.on_submit_result_ext(result)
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
  assert_eq(motion_begin(m), Unchanged)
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
test "toggling reduced motion in flight schedules both the snap and the new baseline" {
  let m = motion_start()
  assert_true(motion_begin(m) is Staged(_))
  m.ext.set_reduced_motion(true)
  m.f.driver.on_submit_result_ext(Accepted)
  assert_true(motion_position(m) < 100.0)
  assert_true(m.f.driver.needs_frame())
  motion_frame(m)
  assert_eq(motion_position(m), 100.0)
  motion_idle(m)

  m.target.set(40.0)
  assert_true(motion_begin(m) is Staged(_))
  m.ext.set_reduced_motion(false)
  m.f.driver.on_submit_result_ext(Accepted)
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
  assert_eq(motion_begin(m), Unchanged)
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
  assert_eq(motion_begin(m), Unchanged)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  m.ext.set_reduced_motion(true)
  motion_idle(m)
  assert_eq(motion_begin(m), Unchanged)
}
