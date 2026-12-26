///|
fn fade_packet(m : MotionFixture) -> Array[@engine.SidecarEntry] raise {
  guard m.f.driver.staged_ext_packet()
    is Some({ base, sidecar: Some(side), .. }) else {
    return []
  }
  @engine.decode_sidecar_ext(base, side, @engine.host_cap_all).1.unwrap().entries
}

///|
test "exit retains strokes and the animated fill phase" {
  let m = motion_fixture()
  m.ext.set_host_caps(@engine.host_cap_all)
  let sc = m.f.scope.child()
  let row = leaving_row(m, sc, 80, 0)
  assert_true(m.f.root.append(row))
  row.bind_paint(() => {
    Some({
      ..@engine.PaintStyle::default(),
      fill: m.f.ui.stripes(2, 4, @nb.Color::rgb(20, 30, 40)),
    })
  })
  assert_true(m.f.driver.bind_strokes(row, () => [across(6.0)]))
  assert_true(
    m.f
    .scene()
    .set_fill_motion(
      row.id(),
      Some({ from: 0.25, to: 0.75, period_ns: 1000000000UL, }),
    ),
  )
  motion_frame(m)
  let original = fade_packet(m)
  assert_true(original.any(e => e is Strokes(_, _, _)))
  sc.dispose()
  motion_frame(m)
  motion_frame(m, dt=50000000UL)
  let mid = fade_packet(m)
  assert_true(mid.any(e => e is Strokes(_, _, _)))
  assert_true(mid.any(e => e is FillQuad(_, Stripes(at, _, _), _) && at < 0))
}

///|
test "nested exits keep inner box and text in one scope and across a 30ms stagger" {
  for delay in [false, true] {
    let m = motion_fixture()
    let baseline = m.f.scene().live_node_count()
    let sc = m.f.scope.child()
    let outer = leaving_row(m, sc, 81, 0)
    let child = if delay { sc.child() } else { sc }
    let inner = leaving_row(m, child, 82, 0)
    assert_true(m.f.root.append(outer))
    assert_true(outer.append(inner))
    assert_true(
      inner.append(@signal.NodeHandle::text(child, m.f.scene(), 83UL, "Note")),
    )
    motion_frame(m)
    if delay {
      child.dispose()
      motion_frame(m)
      motion_frame(m, dt=30000000UL)
    }
    sc.dispose()
    motion_frame(m, dt=0UL)
    motion_frame(m, dt=30000000UL)
    let packet = @engine.decode_packet(m.ext.last_accepted().unwrap().0)
    assert_eq(packet.quads.length(), 2)
    assert_true(packet.cmds.any(c => c is DrawShape(_, _, _, _, _, _, _, _)))
    motion_frame(m, dt=100000000UL)
    assert_eq(m.f.scene().live_node_count(), baseline)
  }
}

///|
fn fade_canvas(
  m : MotionFixture,
  parent : @signal.NodeHandle,
) -> (@signal.Scope, @engine.MockPixelPort) raise {
  let pixels = @engine.MockPixelPort::new()
  m.f.driver.set_surface_host(Some(@signal.SurfaceHost::new(pixels)))
  let sc = parent.scope().child()
  let row = leaving_row(m, sc, 84, 0)
  assert_true(parent.append(row))
  m.f.driver.bind_canvas(row, size => size.buffer())
  motion_frame(m)
  assert_eq(pixels.create_count(), 1)
  assert_eq(pixels.live_count(), 1)
  assert_true(fade_packet(m).any(e => e is SurfaceQuad(_, _, _, _, _)))
  (sc, pixels)
}

///|
test "exit returns the surface before detach or swap without forwarding an id" {
  for swap in [false, true] {
    let m = motion_fixture()
    let baseline = m.f.scene().live_node_count()
    let (sc, a) = fade_canvas(m, m.f.root)
    let b = @engine.MockPixelPort::new()
    let owned = @engine.PixelPort::create(b, 60, 24).unwrap()
    sc.dispose()
    motion_frame(m)
    assert_eq(a.live_count(), 1)
    m.f.driver.set_surface_host(
      if swap {
        Some(@signal.SurfaceHost::new(b))
      } else {
        None
      },
    )
    assert_eq(a.live_count(), 0)
    assert_eq(m.f.scene().live_node_count(), baseline)
    motion_frame(m)
    assert_false(fade_packet(m).any(e => e is SurfaceQuad(_, _, _, _, _)))
    assert_true(@engine.SurfacePort::is_alive(b, owned))
    @engine.SurfacePort::release(b, owned)
  }
}

///|
test "occlusion retires existing exits and suppresses new ones before the window returns" {
  for before in [true, false] {
    let m = motion_fixture()
    let baseline = m.f.scene().live_node_count()
    let (sc, pixels) = fade_canvas(m, m.f.root)
    if before {
      m.f.driver.set_occluded(true)
    }
    sc.dispose()
    if !before {
      motion_frame(m)
      m.f.driver.set_occluded(true)
    }
    assert_eq(pixels.live_count(), 0)
    assert_eq(m.f.scene().live_node_count(), baseline)
    m.f.driver.set_occluded(false)
    motion_frame(m, dt=10000000000UL)
    assert_false(fade_packet(m).any(e => e is SurfaceQuad(_, _, _, _, _)))
  }
}

///|
priv enum CanvasTeardown {
  DisposeOwner
  DisposeMain
  ReplaceRoot
}

///|
fn check_canvas_teardown(how : CanvasTeardown) -> Unit raise {
  for exiting in [true, false] {
    let m = motion_fixture()
    let driver = m.f.driver
    let owner = driver.root_scope().child()
    let root = driver.mount_root_in(owner, 80UL).unwrap()
    let baseline = m.f.scene().live_node_count()
    let (sc, pixels) = fade_canvas(m, root)
    if exiting {
      sc.dispose()
      motion_frame(m)
      assert_eq(pixels.live_count(), 1)
      assert_eq(m.f.scene().live_node_count(), baseline + 1)
    }
    // Teardown must retire a running exit and prevent a live canvas starting one.
    let replacement = match how {
      DisposeOwner => {
        owner.dispose()
        None
      }
      DisposeMain => {
        root.scope().dispose()
        None
      }
      ReplaceRoot => Some(driver.mount_root(81UL).unwrap())
    }
    assert_eq(pixels.live_count(), 0)
    assert_false(root.is_alive())
    assert_true(sc.is_disposed())
    if replacement is Some(next) {
      assert_eq(m.f.scene().live_node_count(), baseline)
      owner.dispose()
      assert_true(next.is_alive())
      assert_true(driver.root().unwrap().id() == next.id())
    } else {
      assert_true(driver.root() is None)
      assert_eq(m.f.scene().live_node_count(), 0)
    }
  }
}

///|
test "owner disposal releases exiting and live canvases without another frame" {
  check_canvas_teardown(DisposeOwner)
}

///|
test "main scope disposal releases exiting and live canvases without another frame" {
  check_canvas_teardown(DisposeMain)
}

///|
test "root replacement releases exiting and live canvases without another frame" {
  check_canvas_teardown(ReplaceRoot)
}

///|
test "exit host loss after Retry releases the old owner on detach and wrap_images" {
  for wrap in [false, true] {
    let m = motion_fixture()
    let baseline = m.f.scene().live_node_count()
    let (sc, pixels) = fade_canvas(m, m.f.root)
    sc.dispose()
    let mut live = (0, 0)
    assert_true(
      motion_step(m, submit=_ => {
        live = (pixels.live_count(), m.f.scene().live_node_count())
        Retry
      })
      is Staged(Retry),
    )
    assert_eq(live, (1, baseline + 1))
    assert_eq(pixels.live_count(), 1)
    assert_eq(m.f.scene().live_node_count(), baseline + 1)
    // The host returns its surfaces between steps, while its context is still alive.
    if wrap {
      assert_true(m.f.driver.wrap_images(_ => @engine.MockImagePort::new()))
    } else {
      m.f.driver.set_surface_host(None)
    }
    assert_eq(pixels.live_count(), 0)
    assert_eq(m.f.scene().live_node_count(), baseline)
    motion_frame(m)
    assert_false(fade_packet(m).any(e => e is SurfaceQuad(_, _, _, _, _)))
  }
}

///|
test "teardown of the extension or driver root releases every exit" {
  for root in [true, false] {
    let m = motion_fixture()
    let baseline = m.f.scene().live_node_count()
    let (sc, pixels) = fade_canvas(m, m.f.root)
    sc.dispose()
    motion_frame(m)
    if root {
      m.f.scope.dispose()
    } else {
      assert_true(m.f.driver.set_frame_ext(None))
    }
    assert_eq(pixels.live_count(), 0)
    assert_eq(m.f.scene().live_node_count(), if root { 0 } else { baseline })
  }
}
