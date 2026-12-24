///|
fn glide_node(
  m : MotionFixture,
  enabled~ : Bool = true,
) -> @signal.Signal[Float] raise {
  let pos = m.node.scope().signal(0.0F)
  m.node.bind_layout(() => {
    let x = pos.get()
    {
      ..@engine.LayoutStyle::default().with_w(Pt(80 + x)).with_h(Pt(40)),
      margin_l: x,
      overflow: Clip,
    }
  })
  m.node.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      bg: @nb.Color::rgb(100, 0, 0),
      radius: @nb.Corners::all(10),
    })
  })
  if enabled {
    assert_true(m.ext.glide(m.node, Timed(100, Linear)))
  }
  pos
}

///|
fn glide_quads(m : MotionFixture) -> Array[@engine.NbQuad] raise {
  @engine.decode_packet(m.ext.last_accepted().unwrap().0).quads
}

///|
test "glide draws and resizes at the accepted sample, hits at the final layout, then idles" {
  let m = motion_fixture()
  let x = glide_node(m)
  motion_frame(m)
  motion_idle(m)
  x.set(120)
  motion_frame(m)
  let scene = m.f.scene()
  let layouts = scene.layout_count()
  assert_eq(motion_position(m), 120)
  assert_true(
    scene.hit_test_accepted_ext(130, 5, require_action=false) == m.node.id(),
  )
  assert_false(
    scene.hit_test_accepted_ext(10, 5, require_action=false) == m.node.id(),
  )
  let first = glide_quads(m)[0]
  assert_eq((first.x, first.w), (0.0F, 80.0F))
  motion_frame(m, dt=50_000_000UL)
  let mid = glide_quads(m)[0]
  assert_eq((mid.x, mid.w), (60.0F, 140.0F))
  assert_eq(scene.layout_count(), layouts)
  motion_frame(m, dt=50_000_000UL)
  let last = glide_quads(m)[0]
  assert_eq((last.x, last.w), (120.0F, 200.0F))
  motion_idle(m)
}

///|
test "glide Retry freezes progress and interruption resumes at the last accepted box" {
  let m = motion_fixture()
  let x = glide_node(m)
  motion_frame(m)
  x.set(100)
  motion_frame(m)
  motion_frame(m, dt=40_000_000UL, result=Retry)
  assert_eq(glide_quads(m)[0].x, 0)
  assert_true(motion_begin(m, dt=30_000_000UL) is HeldForRetry)
  m.f.driver.on_submit_result_ext(Accepted)
  assert_eq(glide_quads(m)[0].x, 40)
  x.set(160)
  motion_frame(m)
  assert_eq(glide_quads(m)[0].x, 40)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(glide_quads(m)[0].x, 100)
  m.ext.set_reduced_motion(true)
  motion_frame(m)
  assert_eq(glide_quads(m)[0].x, 160)
  motion_idle(m)
}

///|
test "glide enter fades a new generation, duplicate and foreign registrations fail" {
  let m = motion_fixture()
  let other = motion_fixture()
  assert_false(m.ext.glide(other.node, Timed(100, Linear)))
  assert_false(m.ext.glide(m.node, Timed(-1, Linear)))
  let _ = glide_node(m)
  assert_false(m.ext.glide(m.node, Timed(100, Linear)))
  motion_frame(m)
  m.node.scope().dispose()
  assert_false(m.ext.glide(m.node, Timed(100, Linear)))
  let fresh = @signal.NodeHandle::box(
    m.f.scope.child(),
    m.f.scene(),
    2UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(80)).with_h(Pt(40)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 100, 0), },
  )
  assert_true(m.f.root.append(fresh))
  assert_true(m.ext.glide(fresh, Timed(100, Linear)))
  motion_frame(m)
  assert_eq(glide_quads(m).length(), 0)
  motion_frame(m, dt=50_000_000UL)
  let alpha = glide_quads(m)[0].fill.a()
  assert_true(alpha == 128 || alpha == 127)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(glide_quads(m)[0].fill.a(), 255)
  motion_idle(m)
}

///|
test "nested glides subtract ancestor displacement and respect the resizing clip" {
  let m = motion_fixture()
  let x = glide_node(m)
  let child = @signal.NodeHandle::box(
    m.node.scope().child(),
    m.f.scene(),
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(32)).with_h(Pt(20)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 100, 0), },
  )
  assert_true(m.node.append(child))
  assert_true(m.ext.glide(child, Timed(100, Linear)))
  motion_frame(m)
  x.set(100)
  motion_frame(m)
  motion_frame(m, dt=50_000_000UL)
  let qs = glide_quads(m)
  assert_eq((qs[0].x, qs[1].x), (50.0F, 50.0F))
  motion_frame(m, dt=50_000_000UL)
  motion_idle(m)
}

///|
test "glide last packet byte-identical to the layout without motion" {
  let m = motion_fixture()
  let p = motion_fixture()
  let x = glide_node(m)
  let y = glide_node(p, enabled=false)
  motion_frame(m)
  motion_frame(p)
  x.set(120)
  y.set(120)
  motion_frame(m)
  motion_frame(p)
  for i in 0..<2 {
    p.f.scene().mark_dirty(@engine.dirty_paint)
    motion_frame(p, dt=50_000_000UL)
    motion_frame(m, dt=50_000_000UL)
    let (bytes, side, caps) = m.ext.last_accepted().unwrap()
    let (plain, other, want) = p.ext.last_accepted().unwrap()
    assert_true((bytes == plain) == (i == 1))
    assert_true(side == other && caps == want)
  }
}

///|
test "glide scroll applies once while moving and a pure scroll never starts a glide" {
  let m = motion_fixture()
  m.node.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(120)).with_h(Pt(80)),
    overflow: Clip,
  })
  let y = m.node.scope().signal(30.0F)
  let child = @signal.NodeHandle::box(
    m.node.scope().child(),
    m.f.scene(),
    3UL,
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 100, 0), },
  )
  child.bind_layout(() => {
    ..@engine.LayoutStyle::default().with_w(Pt(32)).with_h(Pt(200)),
    margin_t: y.get(),
    flex_shrink: 0,
  })
  assert_true(m.node.append(child))
  assert_true(m.ext.glide(child, Timed(100, Linear)))
  motion_frame(m)
  assert_eq(glide_quads(m)[0].y, 30)
  let scene = m.f.scene()
  scene.set_scroll_offset(m.node.id(), 0, 10)
  scene.mark_dirty(@engine.dirty_paint)
  motion_frame(m)
  assert_eq(glide_quads(m)[0].y, 20)
  motion_idle(m)
  y.set(70)
  motion_frame(m)
  scene.set_scroll_offset(m.node.id(), 0, 20)
  motion_frame(m, dt=50_000_000UL)
  assert_eq(glide_quads(m)[0].y, 30)
  assert_eq(m.ext.presented_rect(child).unwrap().y, 50)
  motion_frame(m, dt=50_000_000UL)
  motion_idle(m)
}

///|
test "glide rounded hits use final clipping while sidecar draws an intermediate box" {
  let m = motion_fixture()
  let p = motion_fixture()
  for f in [m, p] {
    f.ext.set_host_caps(@engine.host_cap_rounded_clip)
    f.node.bind_control_flags(() => @engine.ctrl_clip_rounded)
  }
  let x = glide_node(m)
  let y = glide_node(p, enabled=false)
  motion_frame(m)
  motion_frame(p)
  x.set(120)
  y.set(120)
  motion_frame(m)
  motion_frame(p)
  let scene = m.f.scene()
  assert_true(
    scene.hit_test_accepted_ext(140, 10, require_action=false) == m.node.id(),
  )
  assert_false(
    scene.hit_test_accepted_ext(20, 10, require_action=false) == m.node.id(),
  )
  let (_, side, caps) = m.ext.last_accepted().unwrap()
  assert_true(caps != 0U && side is Some(_))
  assert_true(side != p.ext.last_accepted().unwrap().1)
  p.f.scene().mark_dirty(@engine.dirty_paint)
  motion_frame(p, dt=100_000_000UL)
  motion_frame(m, dt=100_000_000UL)
  assert_true(m.ext.last_accepted() == p.ext.last_accepted())
}

///|
test "glide window resize resets history and reduced motion prevents entrance" {
  let m = motion_fixture()
  let x = glide_node(m)
  motion_frame(m)
  x.set(100)
  m.now += 20_000_000UL
  m.f.driver.set_frame_time_ns(m.now)
  assert_true(
    m.f.driver.begin_frame_ext(
      520,
      640,
      1,
      @nb.Color::rgb(0, 0, 0),
      @engine.DeterministicMetricsShaper::new(),
    )
    is Staged(_),
  )
  m.f.driver.on_submit_result_ext(Accepted)
  assert_eq(glide_quads(m)[0].x, 100)
  motion_idle(m)
  m.ext.set_reduced_motion(true)
  let child = @signal.NodeHandle::box(
    m.node.scope().child(),
    m.f.scene(),
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(32)).with_h(Pt(20)),
    paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 100, 0), },
  )
  assert_true(m.node.append(child))
  assert_true(m.ext.glide(child, Spring(@engine.SpringConfig::snappy())))
  motion_frame(m)
  assert_eq(glide_quads(m)[1].fill.a(), 255)
  motion_idle(m)
}

///|
test "glide rounded fallback retains final child hit bounds without rounded host support" {
  let m = motion_fixture()
  m.node.bind_control_flags(() => @engine.ctrl_clip_rounded)
  let x = glide_node(m)
  let child = @signal.NodeHandle::box(
    m.node.scope().child(),
    m.f.scene(),
    3UL,
    layout=@engine.LayoutStyle::default().with_w(Pt(32)).with_h(Pt(20)),
  )
  assert_true(m.node.append(child))
  motion_frame(m)
  x.set(120)
  motion_frame(m)
  assert_true(
    m.f.scene().hit_test_accepted_ext(140, 10, require_action=false) ==
    child.id(),
  )
}

///|
test "glide spends entrance on the first accepted attachment even under a turn" {
  for first in [@engine.SubmitResult::Accepted, NeedFull] {
    let m = motion_fixture()
    let angle = m.node.scope().signal(0.0F)
    let parent = @signal.NodeHandle::box(
      m.f.scope.child(),
      m.f.scene(),
      4UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(120)).with_h(Pt(80)),
    )
    assert_true(m.f.root.append(parent))
    m.ext.bind_transform(parent, () => {
      ..@engine.TransformStyle::default(),
      rotate: angle.get(),
    })
    motion_frame(m)
    let child = @signal.NodeHandle::box(
      parent.scope().child(),
      m.f.scene(),
      3UL,
      layout=@engine.LayoutStyle::default().with_w(Pt(32)).with_h(Pt(20)),
      paint={ ..@engine.PaintStyle::default(), bg: @nb.Color::rgb(0, 100, 0), },
    )
    assert_true(parent.append(child))
    assert_true(m.ext.glide(child, Timed(100, Linear)))
    angle.set(30)
    motion_frame(m, result=first)
    angle.set(0)
    motion_frame(m)
    if first is NeedFull {
      assert_true(glide_quads(m).is_empty())
      motion_frame(m, dt=120_000_000UL)
    }
    assert_eq(glide_quads(m).map(q => q.fill.a()), [255])
    angle.set(30)
    motion_frame(m)
    angle.set(0)
    motion_frame(m)
    assert_eq(glide_quads(m).map(q => q.fill.a()), [255])
    motion_idle(m)
  }
}
