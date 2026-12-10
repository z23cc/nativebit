///|
test "Phase 2 P2.4 host unified titlebar 6-tuple metricsGen bump, idempotency, and ViewportChanged wake" {
  assert_true(@macos_host.host_arc_enabled())
  let app = @macos_host.AppContext::new()
  let win = @macos_host.NativeWindow::new(
    app, b"P2.4 MetricsGen Test", 900, 600,
  )
  // Drain any creation-time events
  let _ = app.poll_events(wait_ms=0)
  let gen0 = win.metrics_gen()
  assert_true(gen0 >= 1U)

  // Enabling unified titlebar MUST bump metricsGen, emit ViewportChanged, and report positive titlebar_h
  win.set_unified_titlebar(true)
  let gen1 = win.metrics_gen()
  assert_true(gen1 > gen0)
  let (tb_h, safe_l) = win.titlebar_insets()
  assert_true(tb_h >= 20.0)
  assert_true(safe_l >= 40.0)
  let evs1 = app.poll_events(wait_ms=0)
  let mut saw_vp = false
  for ev in evs1 {
    if ev is Signal(_, _, ViewportChanged(_, _, _)) {
      saw_vp = true
    }
  }
  assert_true(saw_vp)

  // Repeating set_unified_titlebar(true) is strictly idempotent: no metricsGen bump and no extra signal
  win.set_unified_titlebar(true)
  assert_eq(win.metrics_gen(), gen1)
  let evs2 = app.poll_events(wait_ms=0)
  let mut saw_dup_vp = false
  for ev in evs2 {
    if ev is Signal(_, _, ViewportChanged(_, _, _)) {
      saw_dup_vp = true
    }
  }
  assert_false(saw_dup_vp)

  // Disabling unified titlebar bumps metricsGen again and emits ViewportChanged
  win.set_unified_titlebar(false)
  let gen2 = win.metrics_gen()
  assert_true(gen2 > gen1)
  let evs3 = app.poll_events(wait_ms=0)
  let mut saw_vp_off = false
  for ev in evs3 {
    if ev is Signal(_, _, ViewportChanged(_, _, _)) {
      saw_vp_off = true
    }
  }
  assert_true(saw_vp_off)

  win.destroy()
  app.destroy()
}

///|
test "Phase 2 P2.4 workbench Metal offscreen render, safe drag_rects exclusion, and dynamic resize VL height lock" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  assert_eq(
    rt.frame_with_host([], 1000UL, shaper, host, clip, fn(pkt) {
      target.submit_packet(pkt)
    }),
    Some(Accepted),
  )
  target.save_png(b"/tmp/nativebit_workbench_test.png")
  let px = target.read_pixel(20, 20)
  assert_true(px.a() == 255)
  // P2.5 audit regression: zero Hard and zero Warn at standard 2160x1400@2 CoreText layout
  let audit_initial = rt.audit_last_accepted()
  assert_eq(audit_initial.stale, false)
  assert_eq(audit_initial.hard_count(), 0)
  assert_eq(audit_initial.warn_count(), 0)

  // Verify safe drag_rects exclude traffic lights (>= safe_left=78), top 4pt edge, and right buttons
  let rects = compute_safe_drag_rects(rt.scene(), rt.state())
  assert_eq(rects.length(), 1)
  let dr = rects[0]
  assert_true(dr.x >= 78.0)
  assert_true(dr.y >= 4.0)
  assert_true(dr.w > 100.0)
  let actions_id = rt
    .scene()
    .find_by_key(@element.hash_key_str("wb-titlebar-actions"))
  match rt.scene().abs_rect(actions_id) {
    Some(ar) => assert_true(dr.x + dr.w <= ar.x + 0.5)
    None => assert_true(false)
  }
  // Fullscreen / zero titlebar_h produces empty drag_rects
  assert_eq(
    compute_safe_drag_rects(rt.scene(), { ..rt.state(), titlebar_h: 0.0, }).length(),
    0,
  )
  assert_eq(
    compute_safe_drag_rects(rt.scene(), {
      ..rt.state(),
      unified_titlebar: false,
    }).length(),
    0,
  )

  // Dynamic resize (1080x700 -> 900x520) via ViewportChanged keeps VL height locked with zero uncovered rows
  let target2 = @macos_host.OffscreenTarget::new(app, 1800, 1040)
  assert_eq(
    rt.frame_with_host(
      [Signal(1U, 2000UL, ViewportChanged(1800, 1040, 2.0))],
      2100UL,
      shaper,
      host,
      clip,
      fn(pkt) { target2.submit_packet(pkt) },
    ),
    Some(Accepted),
  )
  let vl_id = rt.scene().find_by_key(wb_vl_key)
  assert_eq(rt.scene().virtual_list_needs_bucket(vl_id), None)
  // P2.5 audit regression: zero Hard and zero Warn after narrow resize (1800x1040@2)
  let audit_resized = rt.audit_last_accepted()
  assert_eq(audit_resized.stale, false)
  assert_eq(audit_resized.hard_count(), 0)
  assert_eq(audit_resized.warn_count(), 0)

  // Regression (Claude Opus P1-1): VL bottom MUST fit strictly inside left-pane content bottom
  // (accounting for BOTH left_pad=10 and left_border=1) across odd & even scales/sizes!
  let check_vl_fit = fn(w_px : Int32, h_px : Int32, sc : Float) -> Unit raise {
    let sh_det = @engine.DeterministicMetricsShaper::new()
    let rt_f = @element.Runtime::new(
      workbench_app(),
      WorkbenchState::initial(w_px~, h_px~, scale=sc),
      Float::from_int(w_px) / sc,
      Float::from_int(h_px) / sc,
      sc,
    )
    assert_eq(
      rt_f.frame_with_host([], 1000UL, sh_det, host, clip, fn(_) { Accepted }),
      Some(Accepted),
    )
    let lp_id = rt_f.scene().find_by_key(@element.hash_key_str("wb-left-pane"))
    let fvl_id = rt_f.scene().find_by_key(wb_vl_key)
    match (rt_f.scene().abs_rect(lp_id), rt_f.scene().abs_rect(fvl_id)) {
      (Some(lp), Some(vlr)) => {
        let lp_content_bottom = lp.y + lp.h - 11.0 // left_pad(10) + left_border(1)
        assert_true(vlr.y + vlr.h <= lp_content_bottom + 0.001)
      }
      _ => assert_true(false)
    }
  }
  check_vl_fit(2160, 1400, 2.0)
  check_vl_fit(1081, 701, 1.0)
  check_vl_fit(2161, 1399, 2.0)

  target2.destroy()
  target.destroy()
  app.destroy()
}

///|
test "Phase 2 P2.4 workbench CLI parser and all 4 built-in headless --script suites" {
  // CLI argument validation
  assert_true(parse_cli_args(["workbench"]) is Ok(LiveWindow))
  assert_true(
    parse_cli_args(["workbench", "--snap"])
    is Ok(OffscreenSnap("/tmp/nativebit_workbench.png")),
  )
  assert_true(
    parse_cli_args(["workbench", "--snap", "/tmp/custom.png"])
    is Ok(OffscreenSnap("/tmp/custom.png")),
  )
  assert_true(
    parse_cli_args(["workbench", "--script", "builtin"])
    is Ok(HeadlessScript("builtin")),
  )
  assert_true(
    parse_cli_args(["workbench", "--snap", "--script", "builtin"]) is Err(_),
  )
  assert_true(parse_cli_args(["workbench", "--script"]) is Err(_))
  assert_true(parse_cli_args(["workbench", "--bogus"]) is Err(_))
  assert_true(run_headless_script("nonexistent") is Err(_))

  // All 4 built-in deterministic scripts pass byte-identical double-run + hard invariants
  assert_true(run_headless_script("builtin") is Ok(_))
  assert_true(run_headless_script("ime-scroll-retry") is Ok(_))
  assert_true(run_headless_script("vl-100k") is Ok(_))
  assert_true(run_headless_script("stream-flood") is Ok(_))
}
