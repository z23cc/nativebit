///|
/// Phase 3 P3.6 whitebox tests:
/// - Opt-2 domain shaping & glyph-cache instrumentation (`shape_stats` thread CPU vs wall ns)
/// - Opt-3 Metal GPU & offscreen zero-readback timing (`OffscreenTarget::wait_timing` caller-delay invariance)
/// - Per-window hardware presentation timeline & display_hz APIs
/// - `--bench-live` CLI argument parsing & mutual exclusion

///|
test "p36_opt2_shape_stats_and_opt3_offscreen_gpu_timing_instruments" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 640, 400)
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  app.reset_shape_stats()
  app.reset_gpu_stats()
  let s0 = app.shape_stats()
  assert_eq(s0.shape_calls, 0UL)
  assert_eq(s0.glyph_cache_hits, 0UL)
  assert_eq(s0.glyph_cache_misses, 0UL)
  assert_eq(app.shape_wall_ns(), 0UL)
  let g0 = app.gpu_stats()
  assert_eq(g0.sample_count, 0UL)

  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=640, h_px=400, scale=1.0),
    640.0,
    400.0,
    1.0,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  assert_eq(
    rt.frame_with_host_ext([], 1_000UL, shaper, icons, host, clip, fn(b, s) {
      target.submit_packet_ext(b, s)
    }),
    Some(Accepted),
  )
  // Codex P1-4 regression: deliberately delay 60ms AFTER submission (long after GPU completes)
  // before calling wait_timing(); commit_to_complete_ns MUST reflect actual completion handler time
  // (< 45ms), NOT include the caller's 60ms sleep!
  let spin_until = @macos_host.host_now_ns() + 60_000_000UL
  while @macos_host.host_now_ns() < spin_until {
    let _ = app.poll_dispatch(wait_ms=10)
  }
  let t1 = target.wait_timing()
  assert_true(t1 is Some(_))
  let (_, commit_ns1) = t1.unwrap()
  assert_true(commit_ns1 > 0UL)
  assert_true(commit_ns1 < 45_000_000UL)

  let s1 = app.shape_stats()
  assert_true(s1.shape_calls > 0UL)
  assert_true(s1.shape_total_ns > 0UL)
  assert_true(app.shape_wall_ns() > 0UL)
  assert_true(s1.glyph_cache_misses > 0UL)

  // Warm second frame (theme toggle): glyph cache MUST produce hits.
  app.reset_shape_stats()
  rt.dispatch_msg(ToggleTheme)
  assert_eq(
    rt.frame_with_host_ext([], 2_000UL, shaper, icons, host, clip, fn(b, s) {
      target.submit_packet_ext(b, s)
    }),
    Some(Accepted),
  )
  assert_true(target.wait_timing() is Some(_))
  let s2 = app.shape_stats()
  assert_true(s2.glyph_cache_hits > 0UL)

  // Thread CPU clock monotonic sanity check.
  let c0 = @macos_host.host_thread_cpu_ns()
  let mut acc = 0
  for i = 0; i < 10_000; i = i + 1 {
    acc = acc + i
  }
  let c1 = @macos_host.host_thread_cpu_ns()
  assert_true(acc > 0 && c1 >= c0)

  rt.dispose(shaper, icons)
  target.destroy()
  app.destroy()
}

///|
test "p36_cli_parse_bench_live_and_mutual_exclusion" {
  match
    parse_cli_args([
      "workbench", "--bench-live", "W5", "--spawn-ns", "123456", "--idle-ms", "2000",
    ]) {
    Ok(LiveBench(wl, sp, im)) => {
      assert_eq(wl, "W5")
      assert_eq(sp, Some(123456UL))
      assert_eq(im, 2000UL)
    }
    _ => fail("expected LiveBench(W5, Some(123456), 2000)")
  }
  assert_true(
    parse_cli_args(["workbench", "--bench-live", "W0", "--script", "builtin"])
    is Err(_),
  )
  assert_true(parse_cli_args(["workbench", "--bench-live"]) is Err(_))
}
