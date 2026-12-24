///|
fn p210_cfg(k : Double, c : Double, m : Double) -> @engine.SpringConfig {
  { stiffness: k, damping: c, mass: m, eps_pos: 0.0, eps_vel: 0.0, }
}

///|
fn p210_approx_eq(a : Double, b : Double, tol : Double) -> Bool {
  let diff = (a - b).abs()
  diff <= tol || diff <= tol * b.abs()
}

///|
test "p210_spring_eval_all_regimes_precision" {
  // 1. Exact dt_ns == 0 returns bit-identical (x0, v0)
  let (x_zero, v_zero) = @engine.spring_eval_scalar(
    1.23456789012345,
    -98.7654321,
    0.0001,
    @engine.SpringConfig::snappy(),
    0UL,
  )
  assert_eq(x_zero, 1.23456789012345)
  assert_eq(v_zero, -98.7654321)

  // 2. Underdamped: k=300, m=1, c=24, d0=100, v0=0, t=0.1s
  let (xu, vu) = @engine.spring_eval_scalar(
    100.0,
    0.0,
    0.0,
    p210_cfg(300.0, 24.0, 1.0),
    100_000_000UL,
  )
  assert_true(p210_approx_eq(xu, 36.978305242320445, 1.0e-11))
  assert_true(p210_approx_eq(vu, -686.3097161451287, 1.0e-11))

  // 3. Exact critical damping (disc == 0.0): k=100, m=1, c=20, d0=100, v0=50, t=0.25s
  let (xc, vc) = @engine.spring_eval_scalar(
    100.0,
    50.0,
    0.0,
    p210_cfg(100.0, 20.0, 1.0),
    250_000_000UL,
  )
  assert_true(p210_approx_eq(xc, 29.755812001163315, 1.0e-11))
  assert_true(p210_approx_eq(vc, -211.3688714565394, 1.0e-11))

  // 4. Extreme near-critical oracle (v3 Codex 60-digit fixture):
  // k=1e6, m=0.01, c=200.00000000010002, d0=100, v0=0, t=0.0001s (100_000 ns)
  let (xnc, vnc) = @engine.spring_eval_scalar(
    100.0,
    0.0,
    0.0,
    p210_cfg(1.0e6, 200.00000000010002, 0.01),
    100_000UL,
  )
  assert_true(p210_approx_eq(xnc, 73.5758882342946, 1.0e-10))
  assert_true(p210_approx_eq(vnc, -367879.4411713197, 1.0e-10))

  // 5. Near-critical both sides: m=1, k=1, c=2 +/- 2e-6, d0=1, v0=0, t=1s (60-digit exact)
  let (xnp, vnp) = @engine.spring_eval_scalar(
    1.0,
    0.0,
    0.0,
    p210_cfg(1.0, 2.000002, 1.0),
    1_000_000_000UL,
  )
  assert_true(p210_approx_eq(xnp, 0.735759004969316, 1.0e-11))
  assert_true(p210_approx_eq(vnp, -0.36787919591861645, 1.0e-11))
  let (xnm, vnm) = @engine.spring_eval_scalar(
    1.0,
    0.0,
    0.0,
    p210_cfg(1.0, 1.999998, 1.0),
    1_000_000_000UL,
  )
  assert_true(p210_approx_eq(xnm, 0.7357587597163552, 1.0e-11))
  assert_true(p210_approx_eq(vnm, -0.367879686424538, 1.0e-11))

  // 6. Strongly overdamped (zeta=50, m=1, k=1, c=100) including u = 2*s*t > 700 branch (t=10s -> u ~ 1999.8)
  let (xo, vo) = @engine.spring_eval_scalar(
    1.0,
    0.0,
    0.0,
    p210_cfg(1.0, 100.0, 1.0),
    10_000_000_000UL,
  )
  assert_true(p210_approx_eq(xo, 0.9049188778876038, 1.0e-11))
  assert_true(p210_approx_eq(vo, -0.00905009387878296, 1.0e-11))

  // 7. Extreme parameter sanitization (k=1e308, m=1e-4, c=1e-4 & NaN/Inf) & huge t=1e10s -> finite, zero NaN/Inf
  let extreme_cfg = p210_cfg(1.0e308, 1.0e-4, 1.0e-4).sanitize()
  assert_true(extreme_cfg.stiffness == 1.0e6)
  assert_true(extreme_cfg.mass == 1.0e-2)
  assert_true(
    extreme_cfg.damping >=
    0.1 * (extreme_cfg.stiffness * extreme_cfg.mass).sqrt() - 1.0e-9,
  )
  let (xe, ve) = @engine.spring_eval_scalar(
    50.0, 10.0, 0.0, extreme_cfg, 1_000_000UL,
  )
  assert_true(!xe.is_nan() && !xe.is_inf() && !ve.is_nan() && !ve.is_inf())

  let nan_val = 0.0 / 0.0
  let nan_cfg = p210_cfg(nan_val, -5.0, 0.0).sanitize()
  assert_true(
    !nan_cfg.stiffness.is_nan() &&
    !nan_cfg.damping.is_nan() &&
    !nan_cfg.mass.is_nan(),
  )
  let (xh, vh) = @engine.spring_eval_scalar(
    100.0,
    50.0,
    25.0,
    @engine.SpringConfig::snappy(),
    10_000_000_000_000_000_000UL,
  )
  assert_eq(xh, 25.0)
  assert_eq(vh, 0.0)

  // 8. Bouncy scale 10 -> 1 has genuine negative analytic undershoot (~ -0.0824 at t = pi/wd ~= 212ms)
  let (xb, _) = @engine.spring_eval_scalar(
    10.0,
    0.0,
    1.0,
    @engine.SpringConfig::bouncy(),
    212_000_000UL,
  )
  assert_true(xb < 0.0)
}

///|
test "p210_affine2d_nested_scale_and_scroll" {
  // Parent A at (100, 50, 200, 100), scale=2 about center (0.5, 0.5) => pivot=(200, 100)
  let xf_a : @engine.TransformStyle = {
    translate_x_pt: 0.0,
    translate_y_pt: 0.0,
    scale_x: 2.0,
    scale_y: 2.0,
    pivot_x: 0.5,
    pivot_y: 0.5,
    zooms_text: false,
    rotate: 0.0,
    skew: 0.0,
  }
  let m_a = @engine.compose_node_affine(
    @engine.Affine2D::identity(),
    100.0,
    50.0,
    200.0,
    100.0,
    xf_a,
  )
  let (ax, ay, aw, ah) = m_a.map_rect_d(100.0, 50.0, 200.0, 100.0)
  assert_true(p210_approx_eq(ax, 0.0, 1.0e-6))
  assert_true(p210_approx_eq(ay, 0.0, 1.0e-6))
  assert_true(p210_approx_eq(aw, 400.0, 1.0e-6))
  assert_true(p210_approx_eq(ah, 200.0, 1.0e-6))

  // Child B at layout ox=110, oy=60, w=20, h=20 with scale=0.5 about center (120, 70)
  let xf_b : @engine.TransformStyle = {
    translate_x_pt: 0.0,
    translate_y_pt: 0.0,
    scale_x: 0.5,
    scale_y: 0.5,
    pivot_x: 0.5,
    pivot_y: 0.5,
    zooms_text: false,
    rotate: 0.0,
    skew: 0.0,
  }
  let m_b = @engine.compose_node_affine(m_a, 110.0, 60.0, 20.0, 20.0, xf_b)
  let (bx, by, bw, bh) = m_b.map_rect_d(110.0, 60.0, 20.0, 20.0)
  assert_true(p210_approx_eq(bx, 30.0, 1.0e-6))
  assert_true(p210_approx_eq(by, 30.0, 1.0e-6))
  assert_true(p210_approx_eq(bw, 20.0, 1.0e-6))
  assert_true(p210_approx_eq(bh, 20.0, 1.0e-6))

  // Two valid local scales 0.001 compose cleanly without clamping accumulated matrix
  let tiny = {
    ..@engine.TransformStyle::default(),
    scale_x: 0.001,
    scale_y: 0.001,
  }
  let m1 = @engine.compose_node_affine(
    @engine.Affine2D::identity(),
    0.0,
    0.0,
    100.0,
    100.0,
    tiny,
  )
  let m2 = @engine.compose_node_affine(m1, 0.0, 0.0, 100.0, 100.0, tiny)
  assert_true(p210_approx_eq(m2.sx, 1.0e-6, 1.0e-12))
  assert_true(p210_approx_eq(m2.sy, 1.0e-6, 1.0e-12))
}

///|
test "p210_color_endpoints_premul_and_30s_hard_timeout" {
  let scene = @engine.Scene::new()
  let arena = @engine.FrameArena::new()
  let shaper = @engine.DeterministicMetricsShaper::new()

  let transparent_red = @nb.Color::rgba(255, 0, 0, 0)
  let opaque_white = @nb.Color::rgba(255, 255, 255, 255)
  let transparent_white = @nb.Color::rgba(255, 255, 255, 0)

  let border_keep = @nb.Color::rgb(1, 2, 3)
  let box_layout = {
    ..@engine.LayoutStyle::default().with_w(Pt(100.0)).with_h(Pt(100.0)),
    border_width: 1.0,
  }
  let root = arena.push_box(
    -1,
    1UL,
    box_layout,
    Some({
      ..@engine.PaintStyle::default(),
      bg: opaque_white,
      border_color: border_keep,
    }),
    -1,
    -1,
  )
  arena.set_springs(root, [
    @engine.SpringSpec::new(
      Bg,
      @engine.SpringConfig::gentle(),
      initial=Color(transparent_white),
    ),
  ])
  arena.set_root(root)
  scene.reconcile_with_springs(arena)
  scene.layout(100.0, 100.0, shaper)
  scene.sync_spring_targets(1_000_000_000UL)
  assert_eq(scene.active_spring_count(), 1)

  // At t=0 (same timestamp), encoded quad color must be bit-identical to transparent_white (a=0, rgb=255)
  let _ = scene.evaluate_springs_and_xforms(1_000_000_000UL)
  let pkt0 = scene.encode_presented(100.0, 100.0, 1.0, @nb.Color::rgb(0, 0, 0))
  let quads0 = @engine.decode_packet(pkt0).quads
  assert_eq(quads0.length(), 1)
  assert_eq(quads0[0].fill, transparent_white)

  // Mid-flight (t = 60ms): transparent white -> opaque white must stay pure white RGB (255,255,255) with 0 < a < 255 (zero dark fringe!)
  let _ = scene.evaluate_springs_and_xforms(1_060_000_000UL)
  let pkt_mid = scene.encode_presented(
    100.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let quads_mid = @engine.decode_packet(pkt_mid).quads
  assert_eq(quads_mid.length(), 1)
  assert_eq(quads_mid[0].fill.r(), 255)
  assert_eq(quads_mid[0].fill.g(), 255)
  assert_eq(quads_mid[0].fill.b(), 255)
  assert_true(quads_mid[0].fill.a() > 10 && quads_mid[0].fill.a() < 250)

  // Target transparent_red (preserving hidden RGB=255,0,0 at a=0) with ultra-slow spring -> 30s hard timeout!
  arena.clear()
  let root2 = arena.push_box(
    -1,
    1UL,
    box_layout,
    Some({
      ..@engine.PaintStyle::default(),
      bg: transparent_red,
      border_color: border_keep,
    }),
    -1,
    -1,
  )
  let ultra_slow = p210_cfg(0.01, 1.0, 10000.0)
  arena.set_springs(root2, [@engine.SpringSpec::new(Bg, ultra_slow)])
  arena.set_root(root2)
  scene.reconcile_with_springs(arena)
  scene.sync_spring_targets(1_100_000_000UL)
  // Monotonicity clamp when now_ns < t0_ns
  let _ = scene.evaluate_springs_and_xforms(1_050_000_000UL)
  assert_eq(scene.active_spring_count(), 1)
  // At t0 + 30.0s, 30s hard timeout snaps bit-identically to transparent_red!
  let _ = scene.evaluate_springs_and_xforms(31_100_000_000UL)
  let pkt_end = scene.encode_presented(
    100.0,
    100.0,
    1.0,
    @nb.Color::rgb(0, 0, 0),
  )
  let quads_end = @engine.decode_packet(pkt_end).quads
  assert_eq(quads_end.length(), 1)
  assert_eq(quads_end[0].fill, transparent_red)
  // TerminalAwaitingAccept stays alive across Retry until Accepted, then retires cleanly
  assert_eq(scene.active_spring_count(), 1)
  scene.on_submit_result_presented(Retry, 100.0, 100.0)
  assert_eq(scene.active_spring_count(), 1)
  let _ = scene.evaluate_springs_and_xforms(31_108_000_000UL)
  scene.on_submit_result_presented(Accepted, 100.0, 100.0)
  assert_eq(scene.active_spring_count(), 0)
}
