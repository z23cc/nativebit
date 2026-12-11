///|
priv struct P34SurfaceAppState {
  sref : @engine.SurfaceRef
  show_surface : Bool
  fit : @engine.SurfaceFit
}

///|
priv enum P34SurfaceAppMsg {
  SetShow(Bool)
}

///|
fn p34_surface_test_app() -> @element.App[P34SurfaceAppState, P34SurfaceAppMsg] {
  {
    update: fn(st, msg) {
      match msg {
        SetShow(v) => { ..st, show_surface: v, }
      }
    },
    view: fn(st) {
      let root = @element.div()
        .key_str("p34-root")
        .w_pt(200.0)
        .h_pt(120.0)
        .padding(8.0)
        .bg(@nb.Color::rgb(16, 20, 28))
      if st.show_surface {
        // Deliberately chain border & shadow to verify element::surface forces border=0 & shadow=none.
        root.child(
          @element.surface(
            st.sref,
            100.0,
            60.0,
            fit=st.fit,
            bg=@nb.Color::transparent(),
          )
          .key_str("p34-surface")
          .radius(10.0)
          .border(4.0, @nb.Color::rgb(255, 0, 0))
          .shadow(@nb.Color::rgb(0, 0, 0), 8.0),
        )
      } else {
        root
      }
    },
    on_host: fn(_) { None },
  }
}

///|
test "p34_multi_window_shared_surface_poll_occlusion_and_downgrade" {
  let port = @engine.MockSurfacePort::new()
  let sref = port.create(100, 60)
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host_a = @element.NoopHostOutbound::new()
  let host_b = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let init : P34SurfaceAppState = {
    sref,
    show_surface: true,
    fit: TopLeft1to1,
  }
  let rt_a = @element.Runtime::new(
    p34_surface_test_app(),
    init,
    200.0,
    120.0,
    1.0,
  )
  let rt_b = @element.Runtime::new(
    p34_surface_test_app(),
    init,
    200.0,
    120.0,
    1.0,
  )
  rt_a.set_host_caps(@engine.host_cap_all)
  rt_b.set_host_caps(@engine.host_cap_all)

  // Initial mount & Accepted on both windows; capture exact sidecar with transparent placeholder bg!
  let mut sc_a_len = 0
  assert_eq(
    rt_a.frame_with_host_ext([], 1_000UL, shaper, icon_port, host_a, clip, fn(
      _b,
      sc,
    ) {
      sc_a_len = sc.length()
      Accepted
    }),
    Some(Accepted),
  )
  assert_true(sc_a_len > 0)
  assert_eq(
    rt_b.frame_with_host_ext([], 1_000UL, shaper, icon_port, host_b, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )

  // Verify forced border=0, 0 Hard/0 Warn audit, InspectorNode.has_surface, and SVG export
  let audit_a = rt_a.audit_last_accepted()
  assert_eq(audit_a.hard_count(), 0)
  assert_eq(audit_a.warn_count(), 0)
  rt_a.set_inspector_capture(true)
  let snap_a = rt_a.capture_inspector_snapshot().unwrap()
  assert_eq(snap_a.nodes[1].has_surface, true)
  let svg_a = rt_a.last_accepted_svg_ext().unwrap()
  assert_true(svg_a.contains("data-surface-id=\"\{sref.id}\""))
  assert_true(svg_a.contains("data-fit=\"top_left_1to1\""))

  // Initial poll_surfaces seeds both windows' private last_seen_surface_rev; settle once.
  assert_true(rt_a.poll_surfaces(port))
  assert_true(rt_b.poll_surfaces(port))
  let _ = rt_a.frame_with_host_ext(
    [],
    2_000UL,
    shaper,
    icon_port,
    host_a,
    clip,
    fn(_, _) { Accepted },
  )
  let _ = rt_b.frame_with_host_ext(
    [],
    2_000UL,
    shaper,
    icon_port,
    host_b,
    clip,
    fn(_, _) { Accepted },
  )
  // Idle poll returns false and keeps needs_tick() == false
  assert_true(!rt_a.poll_surfaces(port))
  assert_true(!rt_b.poll_surfaces(port))
  assert_true(!rt_a.needs_tick())
  assert_true(!rt_b.needs_tick())

  // Producer publishes new frame -> BOTH Window A & Window B independently mark dirty_paint (ZERO layout!)
  let (_, lay_a0, enc_a0) = rt_a.stats()
  let (_, lay_b0, enc_b0) = rt_b.stats()
  assert_true(port.publish(sref))
  assert_true(rt_a.poll_surfaces(port))
  assert_true(rt_b.poll_surfaces(port))
  assert_true(rt_a.needs_tick())
  assert_true(rt_b.needs_tick())
  assert_eq(
    rt_a.frame_with_host_ext([], 3_000UL, shaper, icon_port, host_a, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  assert_eq(
    rt_b.frame_with_host_ext([], 3_000UL, shaper, icon_port, host_b, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    Some(Accepted),
  )
  let (_, lay_a1, enc_a1) = rt_a.stats()
  let (_, lay_b1, enc_b1) = rt_b.stats()
  assert_eq(lay_a1, lay_a0)
  assert_eq(lay_b1, lay_b0)
  assert_eq(enc_a1, enc_a0 + 1)
  assert_eq(enc_b1, enc_b0 + 1)

  // Occluded Window B retains pending surface dirty until WindowExposed
  assert_eq(
    rt_b.frame_with_host_ext(
      [Signal(1U, 3_500UL, WindowOccluded)],
      3_500UL,
      shaper,
      icon_port,
      host_b,
      clip,
      fn(_, _) { Accepted },
    ),
    None,
  )
  assert_true(port.publish(sref))
  assert_true(rt_b.poll_surfaces(port))
  assert_eq(
    rt_b.frame_with_host_ext([], 4_000UL, shaper, icon_port, host_b, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    None,
  )
  assert_eq(
    rt_b.frame_with_host_ext(
      [Signal(1U, 5_000UL, WindowExposed)],
      5_000UL,
      shaper,
      icon_port,
      host_b,
      clip,
      fn(_, _) { Accepted },
    ),
    Some(Accepted),
  )

  // Surface destroy triggers revision -> 0UL -> both windows independently repaint!
  assert_true(port.destroy(sref))
  assert_true(rt_a.poll_surfaces(port))
  assert_true(rt_b.poll_surfaces(port))
  assert_true(!rt_a.poll_surfaces(port))

  // UnsupportedFeature downgrade strips ONLY host_cap_offscreen_surface and accepts placeholder fallback
  let mut attempts = 0
  let res_uf = rt_a.frame_with_host_ext(
    [],
    6_000UL,
    shaper,
    icon_port,
    host_a,
    clip,
    fn(_b, sc) {
      attempts = attempts + 1
      if sc.length() > 0 {
        UnsupportedFeature
      } else {
        Accepted
      }
    },
  )
  assert_eq(res_uf, Some(Accepted))
  assert_eq(attempts, 2)
  assert_eq(
    rt_a.effective_caps(),
    @engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
  )

  // After UnsupportedFeature strips host_cap_offscreen_surface, poll_surfaces MUST NOT mark dirty_paint!
  let sref2 = port.create(40, 40)
  let rt_c = @element.Runtime::new(
    p34_surface_test_app(),
    { sref: sref2, show_surface: true, fit: TopLeft1to1, },
    200.0,
    120.0,
    1.0,
  )
  rt_c.set_host_caps(
    @engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
  )
  let mut sc_c_len = -1
  assert_eq(
    rt_c.frame_with_host_ext([], 6_500UL, shaper, icon_port, host_a, clip, fn(
      _,
      sc,
    ) {
      sc_c_len = sc.length()
      Accepted
    }),
    Some(Accepted),
  )
  assert_eq(sc_c_len, 0)
  let (_, _, enc_c0) = rt_c.stats()
  assert_true(port.publish(sref2))
  assert_true(!rt_c.poll_surfaces(port))
  assert_true(!rt_c.needs_tick())
  assert_eq(
    rt_c.frame_with_host_ext([], 6_600UL, shaper, icon_port, host_a, clip, fn(
      _,
      _,
    ) {
      Accepted
    }),
    None,
  )
  let (_, _, enc_c1) = rt_c.stats()
  assert_eq(enc_c1, enc_c0)

  // Unmounting surface prunes last_seen_surface_rev cleanly
  rt_b.dispatch_msg(SetShow(false))
  let _ = rt_b.frame_with_host_ext(
    [],
    7_000UL,
    shaper,
    icon_port,
    host_b,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(!rt_b.poll_surfaces(port))
}
