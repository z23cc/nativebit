///|
fn p211_click(
  x : Float,
  y : Float,
  seq : UInt32,
  t : UInt64,
) -> Array[@engine.HostEvent] {
  [
    Pointer(1U, t, seq, Down, Primary, 0U, x, y),
    Pointer(1U, t + 10UL, seq, Up, Primary, 0U, x, y),
  ]
}

///|
test "p211_ext_runtime_rounded_click_icon_map_and_base_parity" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let app : @element.App[Int32, Int32] = {
    update: fn(s, m) { s + m },
    view: fn(_s) {
      let inner_btn : @element.Element[Int32] = @element.div()
        .key(101UL)
        .w_pt(100.0)
        .h_pt(100.0)
        .bg(@nb.Color::rgb(30, 41, 59))
        .radius(24.0)
        .clip_rounded()
        .on_click(1)
        .child(
          @element.icon(
            @engine.IconSource::SfSymbol("sparkles", 16.0, 1),
            size_pt=16.0,
            color=@nb.Color::rgb(250, 204, 21),
          )
          .key(102UL)
          .map(fn(x : Int32) { x + 10 }),
        )
      @element.div().key(100UL).w_pt(200.0).h_pt(200.0).child(inner_btn)
    },
    on_host: fn(_) { None },
  }
  let rt = @element.Runtime::new(app, 0, 200.0, 200.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)

  let mut saw_sidecar_len = 0
  let r0 = rt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_base, sc) {
      saw_sidecar_len = sc.length()
      Accepted
    },
  )
  assert_true(r0 is Some(Accepted))
  assert_true(saw_sidecar_len > 0)
  assert_eq(rt.audit_last_accepted().hard_count(), 0)
  let svg = rt.last_accepted_svg_ext().unwrap()
  assert_true(svg.length() > 0)
  assert_eq(icon_port.live_icon_count(), 1)

  // Corner (2, 2) of a 100x100 radius=24 rounded box is outside the rounded corner -> click rejected!
  let r1 = rt.frame_with_host_ext(
    p211_click(2.0, 2.0, 1U, 2_000_000UL),
    2_100_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r1 is None || r1 is Some(Accepted))
  assert_eq(rt.state(), 0)

  // Center (50, 50) is inside -> click accepted!
  let r2 = rt.frame_with_host_ext(
    p211_click(50.0, 50.0, 2U, 3_000_000UL),
    3_100_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r2 is Some(Accepted))
  assert_eq(rt.state(), 1)

  // Switch to base-only (host_cap_none): corner (2, 2) becomes clickable (visual == hit parity)!
  rt.set_host_caps(@engine.host_cap_none)
  rt.dispatch_msg(0)
  let mut base_only_sc_len = -1
  let r3 = rt.frame_with_host_ext(
    [],
    4_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_base, sc) {
      base_only_sc_len = sc.length()
      Accepted
    },
  )
  assert_true(r3 is Some(Accepted))
  assert_eq(base_only_sc_len, 0)
  let r4 = rt.frame_with_host_ext(
    p211_click(2.0, 2.0, 3U, 5_000_000UL),
    5_100_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r4 is Some(Accepted))
  assert_eq(rt.state(), 2)

  // Releasing icons on teardown drains the icon port cleanly.
  rt.release_icons(icon_port)
  assert_eq(icon_port.live_icon_count(), 0)
}

///|
test "p211_ext_runtime_unsupported_feature_single_transaction_and_halt" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  // State: (overlay_phase: 0=open, 1=exiting, 2=done, exit_done_count)
  let app : @element.App[(Int32, Int32), Int32] = {
    update: fn(s, m) {
      if m == 1 {
        (1, s.1)
      } else if m == 2 {
        (2, s.1 + 1)
      } else {
        s
      }
    },
    view: fn(s) {
      let main_view : @element.Element[Int32] = @element.div()
        .key(1UL)
        .w_pt(200.0)
        .h_pt(200.0)
        .bg(@nb.Color::rgb(15, 23, 42))
        .radius(10.0)
        .clip_rounded()
      let overlays : Array[@element.OverlayEntry[Int32]] = []
      if s.0 != 2 {
        let phase : @element.OverlayPhase = if s.0 == 1 {
          Exiting
        } else {
          Open
        }
        let target_op : Float = if s.0 == 1 { 0.0 } else { 1.0 }
        let ov_body : @element.Element[Int32] = @element.div()
          .key(20UL)
          .w_pt(100.0)
          .h_pt(60.0)
          .bg(@nb.Color::rgb(30, 41, 59))
          .radius(10.0)
          .clip_rounded()
          .opacity(target_op)
          .spring(
            Opacity,
            config=@engine.SpringConfig::snappy(),
            initial=@engine.SpringInitial::Scalar(1.0),
          )
        overlays.push(
          @element.overlay_entry(200UL, ov_body, phase~, on_exit_done=2),
        )
      }
      @element.layer_stack(main_view, overlays)
    },
    on_host: fn(_) { None },
  }

  let rt = @element.Runtime::new(app, (0, 0), 200.0, 200.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  let _ = rt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )

  // Start exiting the overlay at t=2ms (creates the exit spring at start_ns=2ms),
  // then advance to t=5s so the opacity spring hits its terminal frame on the next submission.
  rt.dispatch_msg(1)
  let r_start_exit = rt.frame_with_host_ext(
    [],
    2_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r_start_exit is Some(Accepted))
  assert_eq(rt.state().1, 0)

  let mut calls_in_frame = 0
  let r_exit = rt.frame_with_host_ext(
    [],
    5_000_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_base, sc) {
      calls_in_frame = calls_in_frame + 1
      if sc.length() > 0 {
        // First attempt with sidecar fails UnsupportedFeature -> sticky downgrade -> base-only fallback succeeds!
        UnsupportedFeature
      } else {
        Accepted
      }
    },
  )
  assert_true(r_exit is Some(Accepted))
  assert_eq(calls_in_frame, 2)
  // Only RoundedClip was used in the rejected sidecar, so sticky downgrade strips ONLY
  // host_cap_rounded_clip while preserving host_cap_r8_icon_atlas.
  assert_eq(
    rt.effective_caps(),
    @engine.host_cap_all & @engine.host_cap_rounded_clip.lnot(),
  )
  // Because settlement runs ONCE on the final fallback Accepted, submitted_terminal_keys was preserved
  // and on_exit_done fired!
  assert_eq(rt.state().1, 1)
  assert_eq(rt.state().0, 2)

  // Now simulate a broken host that rejects even base-only (effective_caps == 0U) with UnsupportedFeature:
  // must halt needs_tick() to avoid a 120Hz livelock, and resume when host caps change or msg arrives.
  let rt2 = @element.Runtime::new(app, (0, 0), 200.0, 200.0, 1.0)
  rt2.set_host_caps(@engine.host_cap_none)
  rt2.dispatch_msg(1) // activate spring
  let r_halt = rt2.frame_with_host_ext(
    [],
    10_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { UnsupportedFeature },
  )
  assert_true(r_halt is Some(UnsupportedFeature))
  assert_eq(rt2.needs_tick(), false)
  // Clearing halt via new host_caps re-enables ticking.
  rt2.set_host_caps(@engine.host_cap_all)
  assert_eq(rt2.needs_tick(), true)
}

///|
test "p211_ext_runtime_need_icon_refresh_recovery_and_placeholder_fallback" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let app : @element.App[Bool, Bool] = {
    update: fn(_, m) { m },
    view: fn(show_icon) {
      let mut root = @element.div()
        .key(1UL)
        .w_pt(200.0)
        .h_pt(100.0)
        .child(@element.text("Stable text shape", size_pt=14.0).key(2UL))
      if show_icon {
        root = root.child(
          @element.icon(
            @engine.IconSource::SfSymbol("star.fill", 16.0, 1),
            size_pt=16.0,
            color=@nb.Color::rgb(250, 204, 21),
          ).key(3UL),
        )
      }
      root
    },
    on_host: fn(_) { None },
  }

  let rt = @element.Runtime::new(app, true, 200.0, 100.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)

  // Case 1: Single NeedIconRefresh recovers in-frame without invalidating text shapes!
  let mut attempts1 = 0
  let mut sc_len_1 = 0
  let mut sc_len_2 = 0
  let r1 = rt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_base, sc) {
      attempts1 = attempts1 + 1
      if attempts1 == 1 {
        sc_len_1 = sc.length()
        NeedIconRefresh
      } else {
        sc_len_2 = sc.length()
        Accepted
      }
    },
  )
  assert_true(r1 is Some(Accepted))
  assert_eq(attempts1, 2)
  assert_true(sc_len_1 > 0)
  assert_true(sc_len_2 > 0)
  assert_eq(rt.effective_caps(), @engine.host_cap_all)
  assert_eq(icon_port.live_icon_count(), 1)

  // Case 2: Persistent NeedIconRefresh (2 misses in one frame) strips icon cap -> placeholder Accepted.
  rt.dispatch_msg(true)
  let mut attempts2 = 0
  let mut last_sc_len = -1
  let r2 = rt.frame_with_host_ext(
    [],
    2_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_base, sc) {
      attempts2 = attempts2 + 1
      last_sc_len = sc.length()
      if sc.length() > 0 {
        NeedIconRefresh
      } else {
        Accepted
      }
    },
  )
  assert_true(r2 is Some(Accepted))
  assert_eq(attempts2, 3)
  assert_eq(last_sc_len, 0)
  assert_eq(rt.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)

  // Case 3: Host bumps icon_epoch -> Runtime automatically restores icon cap on next frame!
  let _ = icon_port.bump_icon_epoch()
  rt.dispatch_msg(true)
  let mut saw_restored_sc = false
  let r3 = rt.frame_with_host_ext(
    [],
    3_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_base, sc) {
      if sc.length() > 0 {
        saw_restored_sc = true
      }
      Accepted
    },
  )
  assert_true(r3 is Some(Accepted))
  assert_true(saw_restored_sc)
  assert_eq(rt.effective_caps(), @engine.host_cap_all)

  // Case 4: Unmounting the icon evicts it from icon_port via atomic (id, expected_epoch) release.
  rt.dispatch_msg(false)
  let r4 = rt.frame_with_host_ext(
    [],
    4_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r4 is Some(Accepted))
  assert_eq(icon_port.live_icon_count(), 0)
}

///|
test "p211_ext_runtime_inspector_snapshot_idle_lifecycle_and_spring_retry_stale" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let app : @element.App[Float, Float] = {
    update: fn(_, m) { m },
    view: fn(tx) {
      @element.div()
      .key(1UL)
      .w_pt(200.0)
      .h_pt(100.0)
      .bg(@nb.Color::rgb(15, 23, 42))
      .child(
        @element.div()
        .key(2UL)
        .w_pt(60.0)
        .h_pt(40.0)
        .bg(@nb.Color::rgb(59, 130, 246))
        .translate(tx, 0.0)
        .spring(TranslateX, config=@engine.SpringConfig::snappy()),
      )
    },
    on_host: fn(_) { None },
  }

  let rt = @element.Runtime::new(app, 0.0, 200.0, 100.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)

  // Before first accepted frame: waiting state (None).
  assert_true(rt.capture_inspector_snapshot() is None)

  // Accept frame 1 with inspector capture OFF (default).
  let r1 = rt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r1 is Some(Accepted))
  let f1 = rt.scene().accepted_frame_id()
  assert_eq(f1, 1U)

  // Open Inspector on idle clean window: immediate fresh snapshot with ZERO extra submission!
  rt.set_inspector_capture(true)
  let s1 = rt.capture_inspector_snapshot()
  assert_true(s1 is Some(_))
  let snap1 = s1.unwrap()
  assert_eq(snap1.accepted_frame_id, f1)
  assert_eq(snap1.stale, false)
  assert_eq(rt.scene().accepted_frame_id(), f1) // Zero extra submit!

  // Close Inspector at frame 1 (must clear cached snapshot), advance to frame 2 while closed,
  // then reopen idle -> must return frame 2 fresh (never stale frame 1!).
  rt.set_inspector_capture(false)
  rt.dispatch_msg(40.0)
  let r2 = rt.frame_with_host_ext(
    [],
    10_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r2 is Some(Accepted))
  let f2 = rt.scene().accepted_frame_id()
  assert_true(f2 > f1)
  rt.set_inspector_capture(true)
  let snap2 = rt.capture_inspector_snapshot().unwrap()
  assert_eq(snap2.accepted_frame_id, f2)
  assert_eq(snap2.stale, false)

  // Pure spring-only Retry (no view/layout change): must mark snapshot stale == true!
  let r_retry = rt.frame_with_host_ext(
    [],
    26_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Retry },
  )
  assert_true(r_retry is Some(Retry))
  let snap_retry = rt.capture_inspector_snapshot().unwrap()
  assert_eq(snap_retry.accepted_frame_id, f2)
  assert_eq(snap_retry.stale, true)

  // Next Accepted frame clears stale back to false.
  let r3 = rt.frame_with_host_ext(
    [],
    34_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r3 is Some(Accepted))
  let snap3 = rt.capture_inspector_snapshot().unwrap()
  assert_true(snap3.accepted_frame_id > f2)
  assert_eq(snap3.stale, false)

  // Defensive copy check (P1 #6): mutating caller's snap3.nodes/rclip_floats MUST NOT corrupt cache!
  let orig_node_len = snap3.nodes.length()
  assert_true(orig_node_len > 0)
  snap3.nodes.clear()
  snap3.rclip_floats.clear()
  let snap3_again = rt.capture_inspector_snapshot().unwrap()
  assert_eq(snap3_again.nodes.length(), orig_node_len)
}

///|
priv struct MismatchedEpochIconPort {
  ep : UInt32
  mut released_id : UInt32
  mut released_ep : UInt32
}

///|
impl @engine.IconPort for MismatchedEpochIconPort with fn icon_epoch(self) {
  self.ep
}

///|
impl @engine.IconPort for MismatchedEpochIconPort with fn resolve_icon(
  self,
  _src,
) {
  // Simulate concurrent epoch bump right inside resolve: allocated under ep + 1!
  Some({
    icon_id: 77U,
    icon_epoch: self.ep + 1U,
    width_pt: 16.0,
    height_pt: 16.0,
  })
}

///|
impl @engine.IconPort for MismatchedEpochIconPort with fn release_icon(
  self,
  icon_id,
  expected_epoch,
) {
  self.released_id = icon_id
  self.released_ep = expected_epoch
}

///|
test "p211_review_downgrade_cause_isolation_halt_wake_and_mismatched_icon_release" {
  let shaper = @engine.DeterministicMetricsShaper::new()
  let icon_port = @engine.DeterministicIconPort::new()
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let app : @element.App[Int32, Int32] = {
    update: fn(s, m) { s + m },
    view: fn(_s) {
      @element.div()
      .key(1UL)
      .w_pt(120.0)
      .h_pt(60.0)
      .child(
        @element.icon(
          @engine.IconSource::SfSymbol("star.fill", 16.0, 1),
          size_pt=16.0,
        ).key(2UL),
      )
    },
    on_host: fn(_) { None },
  }

  // 1. UnsupportedFeature on icon -> base Accepted -> icon_epoch bump MUST NOT re-submit icon sidecar!
  let rt = @element.Runtime::new(app, 0, 120.0, 60.0, 1.0)
  rt.set_host_caps(@engine.host_cap_all)
  let r0 = rt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_b, sc) { if sc.length() > 0 { UnsupportedFeature } else { Accepted } },
  )
  assert_true(r0 is Some(Accepted))
  assert_eq(rt.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)

  let _ = icon_port.bump_icon_epoch()
  rt.dispatch_msg(1)
  let mut sidecar_len_after_bump = -1
  let r1 = rt.frame_with_host_ext(
    [],
    2_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_b, sc) {
      sidecar_len_after_bump = sc.length()
      Accepted
    },
  )
  assert_true(r1 is Some(Accepted))
  assert_eq(sidecar_len_after_bump, 0)
  assert_eq(rt.effective_caps() & @engine.host_cap_r8_icon_atlas, 0U)

  // 2. Base UnsupportedFeature at caps=0 -> set_host_caps(0) MUST wake needs_tick() / dirty_paint!
  let rt_halt = @element.Runtime::new(app, 0, 120.0, 60.0, 1.0)
  rt_halt.set_host_caps(@engine.host_cap_none)
  let r_h = rt_halt.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    icon_port,
    host,
    clip,
    fn(_, _) { UnsupportedFeature },
  )
  assert_true(r_h is Some(UnsupportedFeature))
  assert_eq(rt_halt.needs_tick(), false)
  rt_halt.set_host_caps(@engine.host_cap_none)
  assert_eq(
    rt_halt.scene().dirty_flags() & @engine.dirty_paint,
    @engine.dirty_paint,
  )

  // 3. Mismatched epoch handle returned by resolve_icon MUST be released with its actual epoch!
  let bad_port : MismatchedEpochIconPort = {
    ep: 5U,
    released_id: 0U,
    released_ep: 0U,
  }
  let rt_mm = @element.Runtime::new(app, 0, 120.0, 60.0, 1.0)
  rt_mm.set_host_caps(@engine.host_cap_all)
  let r_mm = rt_mm.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    bad_port,
    host,
    clip,
    fn(_, _) { Accepted },
  )
  assert_true(r_mm is Some(Accepted))
  assert_eq(bad_port.released_id, 77U)
  assert_eq(bad_port.released_ep, 6U)

  // 4. Cross-capability recovery: icon-only NeedIconRefresh x2 (caps=1) -> add rounded node ->
  //    rounded-only UnsupportedFeature (caps=0) -> bump icon_epoch -> icon-only caps=2 MUST restore!
  let app_cross : @element.App[Bool, Bool] = {
    update: fn(_, m) { m },
    view: fn(with_rounded) {
      let mut root = @element.div()
        .key(1UL)
        .w_pt(120.0)
        .h_pt(60.0)
        .child(
          @element.icon(
            @engine.IconSource::SfSymbol("star.fill", 16.0, 1),
            size_pt=16.0,
          ).key(2UL),
        )
      if with_rounded {
        root = root.child(
          @element.div()
          .key(3UL)
          .w_pt(40.0)
          .h_pt(40.0)
          .bg(@nb.Color::rgb(30, 41, 59))
          .radius(8.0)
          .clip_rounded(),
        )
      }
      root
    },
    on_host: fn(_) { None },
  }
  let cross_port = @engine.DeterministicIconPort::new()
  let rt_c = @element.Runtime::new(app_cross, false, 120.0, 60.0, 1.0)
  rt_c.set_host_caps(
    @engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas,
  )
  // Step A: icon-only frame gets NeedIconRefresh twice -> strips icon cap -> effective_caps == 1 (rounded only)
  let r_ca = rt_c.frame_with_host_ext(
    [],
    1_000_000UL,
    shaper,
    cross_port,
    host,
    clip,
    fn(_b, sc) { if sc.length() > 0 { NeedIconRefresh } else { Accepted } },
  )
  assert_true(r_ca is Some(Accepted))
  assert_eq(rt_c.effective_caps(), @engine.host_cap_rounded_clip)

  // Step B: add rounded node -> rounded-only UnsupportedFeature -> effective_caps == 0 (base Accepted)
  rt_c.dispatch_msg(true)
  let r_cb = rt_c.frame_with_host_ext(
    [],
    2_000_000UL,
    shaper,
    cross_port,
    host,
    clip,
    fn(_b, sc) { if sc.length() > 0 { UnsupportedFeature } else { Accepted } },
  )
  assert_true(r_cb is Some(Accepted))
  assert_eq(rt_c.effective_caps(), @engine.host_cap_none)

  // Step C: bump icon_epoch -> MUST restore host_cap_r8_icon_atlas (2U) while keeping rounded stripped!
  let _ = cross_port.bump_icon_epoch()
  rt_c.dispatch_msg(true)
  let mut restored_sc_len = 0
  let r_cc = rt_c.frame_with_host_ext(
    [],
    3_000_000UL,
    shaper,
    cross_port,
    host,
    clip,
    fn(_b, sc) {
      restored_sc_len = sc.length()
      Accepted
    },
  )
  assert_true(r_cc is Some(Accepted))
  assert_eq(rt_c.effective_caps(), @engine.host_cap_r8_icon_atlas)
  assert_true(restored_sc_len > 0)
}
