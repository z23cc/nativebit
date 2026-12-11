///|
/// Phase 3 P3.6 live hardware benchmark suite (`--bench-live <W0..W7>`).
/// - Exact thread CPU clock (`CLOCK_THREAD_CPUTIME_ID`) for Opt-2 shaping share (`docs/phase3-spec.md` §4.2)
/// - Completion-handler-captured GPU + commit-to-complete timing for Opt-3 (`W5`)
/// - Real `NSWindow` + `CAMetalDrawable.presentedTime > 0.0` hardware presentation timelines for `W0`, `W4`, `W7`
/// - Strict validation: failed submits, unpresented drawables, or missing GPU samples NEVER report 0 ms as fast work.

///|
/// Nearest-rank percentile (`ceil(pct/100 * n) - 1`) in microseconds.
fn bench_percentile_us(samples_ns : Array[UInt64], pct_num : Int32) -> Double {
  let n = samples_ns.length()
  if n == 0 {
    return -1.0
  }
  let sorted = samples_ns.copy()
  sorted.sort()
  let mut rank = (n * pct_num + 99) / 100
  if rank < 1 {
    rank = 1
  }
  if rank > n {
    rank = n
  }
  sorted[rank - 1].to_double() / 1000.0
}

///|
fn bench_mean_us(samples_ns : Array[UInt64]) -> Double {
  let n = samples_ns.length()
  if n == 0 {
    return -1.0
  }
  let mut sum = 0UL
  for s in samples_ns {
    sum = sum + s
  }
  sum.to_double() / n.to_double() / 1000.0
}

///|
fn bench_intervals_ns(ts : Array[UInt64]) -> Array[UInt64] {
  let out : Array[UInt64] = []
  for i = 1; i < ts.length(); i = i + 1 {
    if ts[i] > ts[i - 1] {
      out.push(ts[i] - ts[i - 1])
    }
  }
  out
}

///|
fn bench_fmt2(v : Double) -> String {
  let neg = v < 0.0
  let abs_f = if neg { -v } else { v }
  let scaled = (abs_f * 100.0 + 0.5).to_int64()
  let whole = scaled / 100L
  let frac = scaled % 100L
  let frac_s = if frac < 10L { "0\{frac}" } else { "\{frac}" }
  if neg {
    "-\{whole}.\{frac_s}"
  } else {
    "\{whole}.\{frac_s}"
  }
}

///|
fn bench_fmt3(v : Double) -> String {
  let neg = v < 0.0
  let abs_f = if neg { -v } else { v }
  let scaled = (abs_f * 1000.0 + 0.5).to_int64()
  let whole = scaled / 1000L
  let frac = scaled % 1000L
  let frac_s = if frac < 10L {
    "00\{frac}"
  } else if frac < 100L {
    "0\{frac}"
  } else {
    "\{frac}"
  }
  if neg {
    "-\{whole}.\{frac_s}"
  } else {
    "\{whole}.\{frac_s}"
  }
}

///|
fn bench_parse_u64(s : String) -> UInt64? {
  if s.is_empty() {
    return None
  }
  let mut acc = 0UL
  for i = 0; i < s.length(); i = i + 1 {
    let ch = s[i]
    if ch < '0' || ch > '9' {
      return None
    }
    let d = (ch.to_int() - '0'.to_int()).to_uint64()
    acc = acc * 10UL + d
  }
  Some(acc)
}

///|
/// W0: Cold startup (`posix_spawn` -> first Accepted frame `MTLDrawable.presentedTime > 0.0` on real NSWindow).
/// Fails with exit code 1 and `spawn_to_first_present_ms: null` if presentation does not occur.
fn run_bench_w0(entry_ns : UInt64, spawn_ns_opt : UInt64?) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let win = @macos_host.NativeWindow::open(app, {
    title_utf8: b"NativeBit Bench W0",
    width_pt: 1080,
    height_pt: 700,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  win.show()
  let disp_hz = win.display_hz()
  let (w_px0, h_px0, sc0) = win.metrics()
  let sc : Float = if sc0 > 0.0 { sc0 } else { 1.0 }
  let w_px = if w_px0 > 0 { w_px0 } else { 1080 }
  let h_px = if h_px0 > 0 { h_px0 } else { 700 }
  let w_pt = Float::from_int(w_px) / sc
  let h_pt = Float::from_int(h_px) / sc

  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let host : WorkbenchHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip = @element.NoopClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px~, h_px~, scale=sc),
    w_pt,
    h_pt,
    sc,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  let enc_t0 = @macos_host.host_now_ns()
  let mut accepted = false
  for _try = 0; _try < 8; _try = _try + 1 {
    let res = rt.frame_with_host_ext(
      [],
      @macos_host.host_now_ns(),
      shaper,
      icons,
      host,
      clip,
      fn(base, sidecar) { win.submit_packet_ext(base, sidecar) },
    )
    if res is Some(Accepted) {
      accepted = true
      break
    }
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }
  let enc_t1 = @macos_host.host_now_ns()
  let mut submitted_frames : UInt64 = if accepted { 1UL } else { 0UL }
  let deadline = @macos_host.host_now_ns() + 3_000_000_000UL
  let mut tl = win.present_timestamps()
  while accepted &&
        tl.first_present_ns == 0UL &&
        @macos_host.host_now_ns() < deadline {
    let b = app.poll_dispatch(wait_ms=4)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
    tl = win.present_timestamps()
    // On macOS, QuartzCore reports presentedTime == 0.0 for the initial 1-2 drawables
    // while WindowServer binds the brand-new CAMetalLayer's CAImageQueue. Re-submit the
    // rendered first frame until the first real hardware scanout (presentedTime > 0.0).
    if tl.first_present_ns == 0UL &&
      tl.skipped_count >= submitted_frames &&
      submitted_frames < 12UL {
      if rt.last_accepted_packet() is Some(pkt) {
        let sc_bytes = rt.last_accepted_sidecar()
        if win.submit_packet_ext(pkt, sc_bytes) is Accepted {
          submitted_frames = submitted_frames + 1UL
        }
      }
    }
  }
  let gstats = win.gpu_stats()
  let first_pres = tl.first_present_ns
  let presented = accepted && first_pres != 0UL
  let enc_us = if enc_t1 >= enc_t0 {
    (enc_t1 - enc_t0).to_double() / 1000.0
  } else {
    0.0
  }
  let gpu_us = gstats.last_gpu_ns.to_double() / 1000.0
  let sstats = app.shape_stats()
  if !presented {
    println(
      "BENCH_JSON:{\"workload\":\"W0\",\"accepted\":\{accepted},\"presented\":false,\"display_hz\":\{disp_hz},\"submitted_frames\":\{submitted_frames},\"skipped_presents\":\{tl.skipped_count},\"spawn_to_first_present_ms\":null,\"entry_to_first_present_ms\":null,\"first_frame_encode_us\":\{bench_fmt2(enc_us)},\"first_frame_gpu_us\":\{bench_fmt2(gpu_us)},\"first_present_ns\":0}",
    )
    @macos_host.host_flush_stdout()
    rt.dispose(shaper, icons)
    win.destroy()
    app.destroy()
    @env.exit(1)
  }
  let entry_ms = if first_pres >= entry_ns {
    (first_pres - entry_ns).to_double() / 1_000_000.0
  } else {
    0.0
  }
  let spawn_ms = match spawn_ns_opt {
    Some(sp) =>
      if first_pres >= sp {
        (first_pres - sp).to_double() / 1_000_000.0
      } else {
        0.0
      }
    None => entry_ms
  }
  println(
    "BENCH_JSON:{\"workload\":\"W0\",\"accepted\":true,\"presented\":true,\"display_hz\":\{disp_hz},\"submitted_frames\":\{submitted_frames},\"skipped_presents\":\{tl.skipped_count},\"spawn_to_first_present_ms\":\{bench_fmt3(spawn_ms)},\"entry_to_first_present_ms\":\{bench_fmt3(entry_ms)},\"first_frame_encode_us\":\{bench_fmt2(enc_us)},\"first_frame_gpu_us\":\{bench_fmt2(gpu_us)},\"first_present_ns\":\{first_pres},\"shape_calls\":\{sstats.shape_calls},\"shape_cpu_us\":\{bench_fmt2(sstats.shape_total_ns.to_double() / 1000.0)}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  win.destroy()
  app.destroy()
}

///|
/// W1: 10s real-window idle (verifies 0 ticks / 0 submits while blocked in `poll_dispatch`).
fn run_bench_w1(idle_ms : UInt64) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let win = @macos_host.NativeWindow::open(app, {
    title_utf8: b"NativeBit Bench W1 Idle",
    width_pt: 1080,
    height_pt: 700,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  win.show()
  let (w_px0, h_px0, sc0) = win.metrics()
  let sc : Float = if sc0 > 0.0 { sc0 } else { 1.0 }
  let w_px = if w_px0 > 0 { w_px0 } else { 1080 }
  let h_px = if h_px0 > 0 { h_px0 } else { 700 }
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let host : WorkbenchHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip = @element.NoopClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px~, h_px~, scale=sc),
    Float::from_int(w_px) / sc,
    Float::from_int(h_px) / sc,
    sc,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  for _try = 0; _try < 8; _try = _try + 1 {
    if rt.frame_with_host_ext(
        [],
        @macos_host.host_now_ns(),
        shaper,
        icons,
        host,
        clip,
        fn(base, sidecar) { win.submit_packet_ext(base, sidecar) },
      )
      is Some(Accepted) {
      break
    }
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }
  win.set_frame_demand(false)
  let settle_until = @macos_host.host_now_ns() + 1_000_000_000UL
  while @macos_host.host_now_ns() < settle_until {
    let b = app.poll_dispatch(wait_ms=50)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }
  let (_, _, enc0) = rt.stats()
  let mut idle_ticks = 0
  let mut idle_submits = 0
  let t0 = @macos_host.host_now_ns()
  let end_ns = t0 + idle_ms * 1_000_000UL
  println("BENCH_IDLE_READY")
  @macos_host.host_flush_stdout()
  while @macos_host.host_now_ns() < end_ns {
    let rem_ms = ((end_ns - @macos_host.host_now_ns()) / 1_000_000UL).to_int()
    let wait = if rem_ms > 1 { rem_ms } else { 1 }
    let items = app.poll_dispatch(wait_ms=wait)
    if items.max_barrier_serial != 0UL {
      app.ack_barrier(items.max_barrier_serial)
    }
    if rt.needs_tick() {
      idle_ticks = idle_ticks + 1
      let _ = rt.frame_with_host_ext(
        [],
        @macos_host.host_now_ns(),
        shaper,
        icons,
        host,
        clip,
        fn(base, sidecar) {
          idle_submits = idle_submits + 1
          win.submit_packet_ext(base, sidecar)
        },
      )
    }
  }
  let elapsed_ms = (@macos_host.host_now_ns() - t0).to_double() / 1_000_000.0
  let (_, _, enc1) = rt.stats()
  println(
    "BENCH_JSON:{\"workload\":\"W1\",\"idle_ms\":\{bench_fmt2(elapsed_ms)},\"idle_ticks\":\{idle_ticks},\"idle_submits\":\{idle_submits},\"encodes_delta\":\{enc1 - enc0}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  win.destroy()
  app.destroy()
}

///|
/// W2: 100k VirtualList sustained scroll (240 frames, real CoreText + real Metal 2x offscreen).
/// Reports BOTH exact thread CPU (`CLOCK_THREAD_CPUTIME_ID`) shaping share & p95 AND wall elapsed.
fn run_bench_w2() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  let mut sim_ns = 1_000_000_000UL
  for w = 0; w < 20; w = w + 1 {
    rt.request_scroll(wb_vl_key, 0.0, w.to_double() * 180.0)
    let _ = rt.frame_with_host_ext([], sim_ns, shaper, icons, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    let _ = target.wait_timing()
    sim_ns = sim_ns + 8_333_333UL
  }
  app.reset_shape_stats()
  app.reset_gpu_stats()

  let frames = 240
  let thread_cpu_ns : Array[UInt64] = []
  let elapsed_ns : Array[UInt64] = []
  let shape_cpu_per_frame_ns : Array[UInt64] = []
  let gpu_ns : Array[UInt64] = []
  let wall_ns : Array[UInt64] = []
  let mut thread_cpu_total_ns = 0UL
  let mut prev_shape_cpu_ns = 0UL
  let mut accepted = 0
  for i = 0; i < frames; i = i + 1 {
    let sy = 4000.0 + i.to_double() * 420.0
    let wt0 = @macos_host.host_now_ns()
    let ct0 = @macos_host.host_thread_cpu_ns()
    rt.request_scroll(wb_vl_key, 0.0, sy)
    let res = rt.frame_with_host_ext([], sim_ns, shaper, icons, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    let ct1 = @macos_host.host_thread_cpu_ns()
    let wt1 = @macos_host.host_now_ns()
    if res is Some(Accepted) {
      accepted = accepted + 1
    }
    let c_dt = if ct1 >= ct0 { ct1 - ct0 } else { 0UL }
    let w_dt = if wt1 >= wt0 { wt1 - wt0 } else { 0UL }
    thread_cpu_ns.push(c_dt)
    elapsed_ns.push(w_dt)
    thread_cpu_total_ns = thread_cpu_total_ns + c_dt
    let cur_shape_cpu = app.shape_stats().shape_total_ns
    shape_cpu_per_frame_ns.push(
      if cur_shape_cpu >= prev_shape_cpu_ns {
        cur_shape_cpu - prev_shape_cpu_ns
      } else {
        0UL
      },
    )
    prev_shape_cpu_ns = cur_shape_cpu
    match target.wait_timing() {
      Some((g, w)) if g > 0UL && w > 0UL => {
        gpu_ns.push(g)
        wall_ns.push(w)
      }
      _ => ()
    }
    sim_ns = sim_ns + 8_333_333UL
  }
  let sstats = app.shape_stats()
  let shape_wall_ns = app.shape_wall_ns()
  let shape_cpu_pct = if thread_cpu_total_ns > 0UL {
    sstats.shape_total_ns.to_double() * 100.0 / thread_cpu_total_ns.to_double()
  } else {
    0.0
  }
  let valid = accepted == frames && gpu_ns.length() == frames
  println(
    "BENCH_JSON:{\"workload\":\"W2\",\"valid\":\{valid},\"frames\":\{frames},\"accepted\":\{accepted},\"cpu_p50_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 50) / 1000.0)},\"cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 95) / 1000.0)},\"cpu_p99_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 99) / 1000.0)},\"elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(elapsed_ns, 50) / 1000.0)},\"elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(elapsed_ns, 95) / 1000.0)},\"gpu_p50_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 50) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"commit_complete_p95_ms\":\{bench_fmt3(bench_percentile_us(wall_ns, 95) / 1000.0)},\"shape_calls\":\{sstats.shape_calls},\"shape_cpu_total_ms\":\{bench_fmt3(sstats.shape_total_ns.to_double() / 1_000_000.0)},\"shape_wall_total_ms\":\{bench_fmt3(shape_wall_ns.to_double() / 1_000_000.0)},\"shape_cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(shape_cpu_per_frame_ns, 95) / 1000.0)},\"shape_cpu_pct\":\{bench_fmt2(shape_cpu_pct)},\"glyph_hits\":\{sstats.glyph_cache_hits},\"glyph_misses\":\{sstats.glyph_cache_misses}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  target.destroy()
  app.destroy()
  if !valid {
    @env.exit(1)
  }
}

///|
/// W3: Stream flood + concurrent typing latency (120 frames, real CoreText + real Metal).
fn run_bench_w3() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  rt.open_replace_stream(wb_stream_replace_id)
  rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
  let mut sim_ns = 1_000_000_000UL
  let _ = rt.frame_with_host_ext([], sim_ns, shaper, icons, host, clip, fn(
    b,
    s,
  ) {
    target.submit_packet_ext(b, s)
  })
  let _ = target.wait_timing()
  let w3_ed = rt.scene().find_unique_by_key(wb_editor_key)
  if w3_ed.is_present() {
    if rt.scene().abs_rect(w3_ed) is Some(r) {
      sim_ns = sim_ns + 10_000_000UL
      let _ = rt.frame_with_host_ext(
        [
          Pointer(1U, sim_ns, 1U, Down, Primary, 0U, r.x + 20.0, r.y + 18.0),
          Pointer(
            1U,
            sim_ns + 1_000UL,
            1U,
            Up,
            Primary,
            0U,
            r.x + 20.0,
            r.y + 18.0,
          ),
        ],
        sim_ns + 1_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(b, s) { target.submit_packet_ext(b, s) },
      )
      let _ = target.wait_timing()
    }
  }
  let sess = rec_last_ime_session(host)
  let frames = 120
  let lat_ns : Array[UInt64] = []
  let gpu_ns : Array[UInt64] = []
  let mut seq_a = 1UL
  let mut seq_r = 1UL
  let mut accepted = 0
  for i = 0; i < frames; i = i + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let t0 = @macos_host.host_now_ns()
    for _k = 0; _k < 8; _k = _k + 1 {
      let _ = rt.post_stream_append_status(
        wb_stream_append_id,
        0UL,
        seq_a,
        "[log #\{seq_a}] token stream payload\n",
      )
      seq_a = seq_a + 1UL
    }
    for _r = 0; _r < 4; _r = _r + 1 {
      let _ = rt.post_stream_replace(
        wb_stream_replace_id,
        0UL,
        seq_r,
        ReplaceDiag("diag rev=\{seq_r}"),
      )
      seq_r = seq_r + 1UL
    }
    let ch = if i % 2 == 0 { "a" } else { "b" }
    let res = rt.frame_with_host_ext(
      [
        Key(
          1U,
          sim_ns,
          0U,
          0U,
          Down,
          false,
          false,
          sess,
          (i + 1).to_uint64(),
          ch,
          [InsertText(-1, 0, ch)],
        ),
      ],
      sim_ns,
      shaper,
      icons,
      host,
      clip,
      fn(b, s) { target.submit_packet_ext(b, s) },
    )
    let t1 = @macos_host.host_now_ns()
    if res is Some(Accepted) {
      accepted = accepted + 1
    }
    lat_ns.push(if t1 >= t0 { t1 - t0 } else { 0UL })
    match target.wait_timing() {
      Some((g, _)) if g > 0UL => gpu_ns.push(g)
      _ => ()
    }
  }
  let gstats = rt.stream_total_stats()
  let valid = accepted == frames && gpu_ns.length() == frames
  println(
    "BENCH_JSON:{\"workload\":\"W3\",\"valid\":\{valid},\"frames\":\{frames},\"accepted\":\{accepted},\"input_elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(lat_ns, 50) / 1000.0)},\"input_elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(lat_ns, 95) / 1000.0)},\"input_elapsed_p99_ms\":\{bench_fmt3(bench_percentile_us(lat_ns, 99) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"dropped_stale\":\{gstats.dropped_stale},\"dropped_dup\":\{gstats.dropped_dup},\"append_batches\":\{rt.state().append_batches}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  target.destroy()
  app.destroy()
  if !valid {
    @env.exit(1)
  }
}

///|
/// W4: Real NSWindow + CADisplayLink analytic spring hardware presentation pacing.
/// Measures consecutive `MTLDrawable.presentedTime > 0.0` intervals (captures missed vblanks!)
/// and reports the actual hosting screen refresh rate (`display_hz`) honestly.
fn run_bench_w4() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let win = @macos_host.NativeWindow::open(app, {
    title_utf8: b"NativeBit Bench W4 Spring Pacing",
    width_pt: 1080,
    height_pt: 700,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  win.show()
  let disp_hz = win.display_hz()
  let (w_px0, h_px0, sc0) = win.metrics()
  let sc : Float = if sc0 > 0.0 { sc0 } else { 1.0 }
  let w_px = if w_px0 > 0 { w_px0 } else { 1080 }
  let h_px = if h_px0 > 0 { h_px0 } else { 700 }
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let host : WorkbenchHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip = @element.NoopClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px~, h_px~, scale=sc),
    Float::from_int(w_px) / sc,
    Float::from_int(h_px) / sc,
    sc,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  // Initial warm frame & settle.
  for _try = 0; _try < 8; _try = _try + 1 {
    if rt.frame_with_host_ext(
        [],
        @macos_host.host_now_ns(),
        shaper,
        icons,
        host,
        clip,
        fn(b, s) { win.submit_packet_ext(b, s) },
      )
      is Some(Accepted) {
      break
    }
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }
  let warm_until = @macos_host.host_now_ns() + 150_000_000UL
  while @macos_host.host_now_ns() < warm_until {
    let b = app.poll_dispatch(wait_ms=16)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }

  win.reset_present_timestamps()
  win.reset_gpu_stats()
  win.set_frame_demand(true)
  let target_frames = 90
  let mut submitted_accepted = 0
  let mut last_tick = win.display_tick_serial()
  let cpu_ns : Array[UInt64] = []
  let deadline = @macos_host.host_now_ns() + 8_000_000_000UL
  let mut next_fallback = @macos_host.host_now_ns()
  let frame_budget_ns : UInt64 = 1_000_000_000UL /
    (if disp_hz > 0 { disp_hz } else { 60 }).to_uint64()
  while submitted_accepted < target_frames &&
        @macos_host.host_now_ns() < deadline {
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
    let now_ns = @macos_host.host_now_ns()
    let cur_tick = win.display_tick_serial()
    let due = if cur_tick > 0UL {
      cur_tick != last_tick
    } else {
      now_ns >= next_fallback
    }
    if !due {
      continue
    }
    if cur_tick > 0UL {
      last_tick = cur_tick
    }
    next_fallback = now_ns + frame_budget_ns
    if submitted_accepted % 24 == 0 {
      rt.dispatch_msg(OpenPalette)
    } else if submitted_accepted % 24 == 12 {
      rt.dispatch_msg(PaletteEv(Close))
    }
    let t0 = @macos_host.host_now_ns()
    let res = rt.frame_with_host_ext([], now_ns, shaper, icons, host, clip, fn(
      base,
      sc_bytes,
    ) {
      win.submit_packet_ext(base, sc_bytes)
    })
    let t1 = @macos_host.host_now_ns()
    if res is Some(Accepted) {
      submitted_accepted = submitted_accepted + 1
      cpu_ns.push(if t1 >= t0 { t1 - t0 } else { 0UL })
    }
  }
  win.set_frame_demand(false)
  // Drain final pending drawable presentations (up to 300ms).
  let drain_until = @macos_host.host_now_ns() + 300_000_000UL
  while @macos_host.host_now_ns() < drain_until {
    let tl_cur = win.present_timestamps()
    if tl_cur.total_presented.to_int() >= submitted_accepted {
      break
    }
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }
  let tl = win.present_timestamps()
  let intervals = bench_intervals_ns(tl.timestamps_ns)
  let gstats = win.gpu_stats()
  let valid = intervals.length() >= 30
  let p50_ms = if valid {
    bench_fmt3(bench_percentile_us(intervals, 50) / 1000.0)
  } else {
    "null"
  }
  let p95_ms = if valid {
    bench_fmt3(bench_percentile_us(intervals, 95) / 1000.0)
  } else {
    "null"
  }
  let p99_ms = if valid {
    bench_fmt3(bench_percentile_us(intervals, 99) / 1000.0)
  } else {
    "null"
  }
  let mean_gpu_ms = if gstats.sample_count > 0UL {
    bench_fmt3(
      gstats.total_gpu_ns.to_double() /
      gstats.sample_count.to_double() /
      1_000_000.0,
    )
  } else {
    "null"
  }
  println(
    "BENCH_JSON:{\"workload\":\"W4\",\"valid\":\{valid},\"display_hz\":\{disp_hz},\"is_120hz_display\":\{disp_hz >= 120},\"submitted_accepted\":\{submitted_accepted},\"presented_count\":\{tl.total_presented},\"skipped_presents\":\{tl.skipped_count},\"interval_samples\":\{intervals.length()},\"present_interval_p50_ms\":\{p50_ms},\"present_interval_p95_ms\":\{p95_ms},\"present_interval_p99_ms\":\{p99_ms},\"frame_cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(cpu_ns, 95) / 1000.0)},\"gpu_mean_ms\":\{mean_gpu_ms}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  win.destroy()
  app.destroy()
  if !valid {
    @env.exit(1)
  }
}

///|
/// W5: 5K (5120x2880 px @ 2.0x) single-field typing GPU + commit-to-completed + Opt-2 thread-CPU stats.
/// Strictly requires 60/60 Accepted submits, verified 60-character text edits, and 60/60 valid positive
/// GPU + completion timestamps; missing or rejected work exits non-zero with `valid: false`.
fn run_bench_w5() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 5120, 2880)
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=5120, h_px=2880, scale=2.0),
    2560.0,
    1440.0,
    2.0,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  let mut sim_ns = 1_000_000_000UL
  let _ = rt.frame_with_host_ext([], sim_ns, shaper, icons, host, clip, fn(
    b,
    s,
  ) {
    target.submit_packet_ext(b, s)
  })
  let _ = target.wait_timing()
  let w5_sf = rt.scene().find_unique_by_key(wb_search_key)
  if w5_sf.is_present() {
    if rt.scene().abs_rect(w5_sf) is Some(r) {
      sim_ns = sim_ns + 10_000_000UL
      let _ = rt.frame_with_host_ext(
        [
          Pointer(1U, sim_ns, 1U, Down, Primary, 0U, r.x + 20.0, r.y + 12.0),
          Pointer(
            1U,
            sim_ns + 1_000UL,
            1U,
            Up,
            Primary,
            0U,
            r.x + 20.0,
            r.y + 12.0,
          ),
        ],
        sim_ns + 1_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(b, s) { target.submit_packet_ext(b, s) },
      )
      let _ = target.wait_timing()
    }
  }
  let sess = rec_last_ime_session(host)
  for w = 0; w < 15; w = w + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let ch = if w % 2 == 0 { "a" } else { "b" }
    let _ = rt.frame_with_host_ext(
      [
        Key(
          1U,
          sim_ns,
          0U,
          0U,
          Down,
          false,
          false,
          sess,
          (w + 1).to_uint64(),
          ch,
          [InsertText(-1, 0, ch)],
        ),
      ],
      sim_ns,
      shaper,
      icons,
      host,
      clip,
      fn(b, s) { target.submit_packet_ext(b, s) },
    )
    let _ = target.wait_timing()
  }
  let search_len_before = rt.state().search.edit.edit.text.length()
  app.reset_shape_stats()
  app.reset_gpu_stats()

  let frames = 60
  let thread_cpu_ns : Array[UInt64] = []
  let elapsed_ns : Array[UInt64] = []
  let gpu_ns : Array[UInt64] = []
  let wall_ns : Array[UInt64] = []
  let shape_cpu_per_frame_ns : Array[UInt64] = []
  let mut thread_cpu_total_ns = 0UL
  let mut prev_shape_cpu_ns = 0UL
  let mut accepted = 0
  let alpha = ["e", "t", "a", "o", "i", "n", "s", "r"]
  for i = 0; i < frames; i = i + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let ch = alpha[i % alpha.length()]
    let wt0 = @macos_host.host_now_ns()
    let ct0 = @macos_host.host_thread_cpu_ns()
    let res = rt.frame_with_host_ext(
      [
        Key(
          1U,
          sim_ns,
          0U,
          0U,
          Down,
          false,
          false,
          sess,
          (i + 20).to_uint64(),
          ch,
          [InsertText(-1, 0, ch)],
        ),
      ],
      sim_ns,
      shaper,
      icons,
      host,
      clip,
      fn(b, s) { target.submit_packet_ext(b, s) },
    )
    let ct1 = @macos_host.host_thread_cpu_ns()
    let wt1 = @macos_host.host_now_ns()
    let c_dt = if ct1 >= ct0 { ct1 - ct0 } else { 0UL }
    let w_dt = if wt1 >= wt0 { wt1 - wt0 } else { 0UL }
    thread_cpu_ns.push(c_dt)
    elapsed_ns.push(w_dt)
    thread_cpu_total_ns = thread_cpu_total_ns + c_dt
    let cur_shape_cpu = app.shape_stats().shape_total_ns
    shape_cpu_per_frame_ns.push(
      if cur_shape_cpu >= prev_shape_cpu_ns {
        cur_shape_cpu - prev_shape_cpu_ns
      } else {
        0UL
      },
    )
    prev_shape_cpu_ns = cur_shape_cpu
    if res is Some(Accepted) {
      accepted = accepted + 1
      match target.wait_timing() {
        Some((g, w)) if g > 0UL && w > 0UL => {
          gpu_ns.push(g)
          wall_ns.push(w)
        }
        _ => ()
      }
    }
  }
  let search_len_delta = rt.state().search.edit.edit.text.length() -
    search_len_before
  let sstats = app.shape_stats()
  let shape_wall_ns = app.shape_wall_ns()
  let shape_cpu_pct = if thread_cpu_total_ns > 0UL {
    sstats.shape_total_ns.to_double() * 100.0 / thread_cpu_total_ns.to_double()
  } else {
    0.0
  }
  let valid = accepted == frames &&
    search_len_delta == frames &&
    gpu_ns.length() == frames &&
    wall_ns.length() == frames
  if !valid {
    println(
      "BENCH_JSON:{\"workload\":\"W5\",\"valid\":false,\"resolution\":\"5120x2880\",\"frames\":\{frames},\"accepted\":\{accepted},\"edit_chars_delta\":\{search_len_delta},\"gpu_samples\":\{gpu_ns.length()},\"gpu_p50_ms\":null,\"gpu_p95_ms\":null,\"commit_complete_p95_ms\":null}",
    )
    @macos_host.host_flush_stdout()
    rt.dispose(shaper, icons)
    target.destroy()
    app.destroy()
    @env.exit(1)
  }
  println(
    "BENCH_JSON:{\"workload\":\"W5\",\"valid\":true,\"resolution\":\"5120x2880\",\"frames\":\{frames},\"accepted\":\{accepted},\"edit_chars_delta\":\{search_len_delta},\"gpu_samples\":\{gpu_ns.length()},\"gpu_p50_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 50) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"gpu_p99_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 99) / 1000.0)},\"commit_complete_p50_ms\":\{bench_fmt3(bench_percentile_us(wall_ns, 50) / 1000.0)},\"commit_complete_p95_ms\":\{bench_fmt3(bench_percentile_us(wall_ns, 95) / 1000.0)},\"frame_cpu_p50_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 50) / 1000.0)},\"frame_cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 95) / 1000.0)},\"frame_elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(elapsed_ns, 50) / 1000.0)},\"frame_elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(elapsed_ns, 95) / 1000.0)},\"shape_calls\":\{sstats.shape_calls},\"shape_cpu_total_ms\":\{bench_fmt3(sstats.shape_total_ns.to_double() / 1_000_000.0)},\"shape_wall_total_ms\":\{bench_fmt3(shape_wall_ns.to_double() / 1_000_000.0)},\"shape_cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(shape_cpu_per_frame_ns, 95) / 1000.0)},\"shape_cpu_pct\":\{bench_fmt2(shape_cpu_pct)},\"glyph_hits\":\{sstats.glyph_cache_hits},\"glyph_misses\":\{sstats.glyph_cache_misses}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  target.destroy()
  app.destroy()
}

///|
/// W6: Chinese IME composition active while scrolling continuously (60 frames, discard_ime == 0).
fn run_bench_w6() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.RecordingHostOutbound::new()
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt.set_host_caps(app.caps())
  let mut sim_ns = 1_000_000_000UL
  let _ = rt.frame_with_host_ext([], sim_ns, shaper, icons, host, clip, fn(
    b,
    s,
  ) {
    target.submit_packet_ext(b, s)
  })
  let _ = target.wait_timing()
  let w6_ed = rt.scene().find_unique_by_key(wb_editor_key)
  if w6_ed.is_present() {
    if rt.scene().abs_rect(w6_ed) is Some(r) {
      sim_ns = sim_ns + 10_000_000UL
      let _ = rt.frame_with_host_ext(
        [
          Pointer(1U, sim_ns, 1U, Down, Primary, 0U, r.x + 20.0, r.y + 18.0),
          Pointer(
            1U,
            sim_ns + 1_000UL,
            1U,
            Up,
            Primary,
            0U,
            r.x + 20.0,
            r.y + 18.0,
          ),
        ],
        sim_ns + 1_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(b, s) { target.submit_packet_ext(b, s) },
      )
      let _ = target.wait_timing()
    }
  }
  let sess = rec_last_ime_session(host)
  sim_ns = sim_ns + 10_000_000UL
  let _ = rt.frame_with_host_ext(
    [
      Key(1U, sim_ns, 45U, 0U, Down, false, false, sess, 1UL, "z", [
        SetMarkedText(-1, 0, 8, 0, "zhongwen", []),
      ]),
    ],
    sim_ns,
    shaper,
    icons,
    host,
    clip,
    fn(b, s) { target.submit_packet_ext(b, s) },
  )
  let _ = target.wait_timing()
  let frames = 60
  let cpu_ns : Array[UInt64] = []
  let gpu_ns : Array[UInt64] = []
  let mut accepted = 0
  for i = 0; i < frames; i = i + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let t0 = @macos_host.host_now_ns()
    rt.request_scroll(wb_vl_key, 0.0, (i + 1).to_double() * 120.0)
    let res = rt.frame_with_host_ext([], sim_ns, shaper, icons, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    let t1 = @macos_host.host_now_ns()
    if res is Some(Accepted) {
      accepted = accepted + 1
    }
    cpu_ns.push(if t1 >= t0 { t1 - t0 } else { 0UL })
    match target.wait_timing() {
      Some((g, _)) if g > 0UL => gpu_ns.push(g)
      _ => ()
    }
  }
  let valid = accepted == frames &&
    gpu_ns.length() == frames &&
    host.discard_ime_count == 0 &&
    rt.state().editor.edit.has_marked()
  println(
    "BENCH_JSON:{\"workload\":\"W6\",\"valid\":\{valid},\"frames\":\{frames},\"scroll_elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(cpu_ns, 50) / 1000.0)},\"scroll_elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(cpu_ns, 95) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"discard_ime\":\{host.discard_ime_count},\"marked_preserved\":\{rt.state().editor.edit.has_marked()}}",
  )
  @macos_host.host_flush_stdout()
  rt.dispose(shaper, icons)
  target.destroy()
  app.destroy()
  if !valid {
    @env.exit(1)
  }
}

///|
/// W7: Real multi-window concurrency through live macOS windows (Peer A + Peer B + Isolated Inspector NSPanel).
/// Peer A scrolls 100k VL continuously while Peer B receives continuous typing and Inspector updates at 10Hz.
/// Captures per-window hardware `presentedTime` intervals AND Peer B end-to-end event-to-present latency!
fn run_bench_w7() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let win_a = @macos_host.NativeWindow::open(app, {
    title_utf8: b"NativeBit W7 Peer A (Scroll)",
    width_pt: 960,
    height_pt: 640,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  let win_b = @macos_host.NativeWindow::open(app, {
    title_utf8: b"NativeBit W7 Peer B (VarVL + Editor)",
    width_pt: 840,
    height_pt: 560,
    role: Peer,
    domain_policy: MainShared,
    owner_window_id: 0U,
  })
  let win_i = @macos_host.NativeWindow::open(app, {
    title_utf8: b"NativeBit W7 Inspector",
    width_pt: 420,
    height_pt: 600,
    role: AuxiliaryNonactivating,
    domain_policy: NewIsolated,
    owner_window_id: win_a.window_id(),
  })
  win_a.show()
  win_b.show()
  win_i.show()
  let disp_hz = win_a.display_hz()

  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let insp_shaper = @macos_host.MacosTextShaper::for_window(app, win_i)
  let insp_icons = @macos_host.MacosIconPort::for_window(app, win_i)
  let host_a : WorkbenchHostAdapter = {
    win: win_a,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let host_b : WorkbenchHostAdapter = {
    win: win_b,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let host_i = @element.NoopHostOutbound::new()
  let clip = @element.MemoryClipboard::new()

  let (wa_px0, ha_px0, sca0) = win_a.metrics()
  let sca : Float = if sca0 > 0.0 { sca0 } else { 1.0 }
  let wa_px = if wa_px0 > 0 { wa_px0 } else { 960 }
  let ha_px = if ha_px0 > 0 { ha_px0 } else { 640 }

  let (wb_px0, hb_px0, scb0) = win_b.metrics()
  let scb : Float = if scb0 > 0.0 { scb0 } else { 1.0 }
  let wb_px = if wb_px0 > 0 { wb_px0 } else { 840 }
  let hb_px = if hb_px0 > 0 { hb_px0 } else { 560 }

  let (wi_px0, hi_px0, sci0) = win_i.metrics()
  let sci : Float = if sci0 > 0.0 { sci0 } else { 1.0 }
  let wi_px = if wi_px0 > 0 { wi_px0 } else { 420 }
  let hi_px = if hi_px0 > 0 { hi_px0 } else { 600 }

  let rt_a = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=wa_px, h_px=ha_px, scale=sca),
    Float::from_int(wa_px) / sca,
    Float::from_int(ha_px) / sca,
    sca,
    clear_color=@base.Theme::dark().bg_surface,
  )
  let rt_b = @element.Runtime::new(
    workbench_app(),
    {
      ..WorkbenchState::initial(w_px=wb_px, h_px=hb_px, scale=scb),
      var_vl_mode: true,
    },
    Float::from_int(wb_px) / scb,
    Float::from_int(hb_px) / scb,
    scb,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt_a.set_host_caps(app.caps())
  rt_b.set_host_caps(app.caps())
  rt_a.set_inspector_capture(true)

  let snap_ref : Ref[@engine.InspectorSnapshot?] = { val: None, }
  let insp_app : @element.App[
    @base.InspectorPanelModel,
    @base.InspectorPanelEvent,
  ] = {
    update: fn(m, ev) { @base.inspector_panel_update(m, ev, snap_ref.val) },
    view: fn(m) {
      @base.inspector_panel_view(
        m,
        snap_ref.val,
        fn(ev) { ev },
        @base.Theme::dark(),
        width_pt=Float::from_int(wi_px) / sci,
        height_pt=Float::from_int(hi_px) / sci,
      )
    },
    on_host: fn(_) { None },
  }
  let insp_rt = @element.Runtime::new(
    insp_app,
    @base.InspectorPanelModel::new(),
    Float::from_int(wi_px) / sci,
    Float::from_int(hi_px) / sci,
    sci,
    clear_color=@base.Theme::dark().bg_surface,
  )
  insp_rt.set_host_caps(app.caps())

  // Initial Accepted frames for all 3 real windows + focus Peer B editor.
  let _ = rt_a.frame_with_host_ext(
    [],
    @macos_host.host_now_ns(),
    shaper,
    icons,
    host_a,
    clip,
    fn(b, s) { win_a.submit_packet_ext(b, s) },
  )
  let _ = rt_b.frame_with_host_ext(
    [],
    @macos_host.host_now_ns(),
    shaper,
    icons,
    host_b,
    clip,
    fn(b, s) { win_b.submit_packet_ext(b, s) },
  )
  let w7_ed = rt_b.scene().find_unique_by_key(wb_editor_key)
  if w7_ed.is_present() {
    if rt_b.scene().abs_rect(w7_ed) is Some(r) {
      let t_click = @macos_host.host_now_ns()
      let _ = rt_b.frame_with_host_ext(
        [
          Pointer(
            win_b.window_id(),
            t_click,
            1U,
            Down,
            Primary,
            0U,
            r.x + 20.0,
            r.y + 18.0,
          ),
          Pointer(
            win_b.window_id(),
            t_click + 1_000UL,
            1U,
            Up,
            Primary,
            0U,
            r.x + 20.0,
            r.y + 18.0,
          ),
        ],
        t_click + 1_000UL,
        shaper,
        icons,
        host_b,
        clip,
        fn(b, s) { win_b.submit_packet_ext(b, s) },
      )
    }
  }
  // Wait briefly for initial presentation settle.
  let settle_until = @macos_host.host_now_ns() + 150_000_000UL
  while @macos_host.host_now_ns() < settle_until {
    let b = app.poll_dispatch(wait_ms=16)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }

  win_a.reset_present_timestamps()
  win_b.reset_present_timestamps()
  win_i.reset_present_timestamps()
  win_a.set_frame_demand(true)
  win_b.set_frame_demand(true)

  let sess_b = rt_b.ime_session_id()
  let target_frames = 72
  let mut steps = 0
  let mut last_tick = win_a.display_tick_serial()
  let frame_budget_ns : UInt64 = 1_000_000_000UL /
    (if disp_hz > 0 { disp_hz } else { 60 }).to_uint64()
  let mut next_fallback = @macos_host.host_now_ns()
  let deadline = @macos_host.host_now_ns() + 8_000_000_000UL
  let peer_b_inject_ns : Array[UInt64] = []
  let peer_b_edit_len_before = rt_b.state().editor.edit.edit.text.length()

  while steps < target_frames && @macos_host.host_now_ns() < deadline {
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
    let now_ns = @macos_host.host_now_ns()
    let cur_tick = win_a.display_tick_serial()
    let due = if cur_tick > 0UL {
      cur_tick != last_tick
    } else {
      now_ns >= next_fallback
    }
    if !due {
      continue
    }
    if cur_tick > 0UL {
      last_tick = cur_tick
    }
    next_fallback = now_ns + frame_budget_ns

    // Peer A: continuous 100k scroll
    rt_a.request_scroll(wb_vl_key, 0.0, (steps + 1).to_double() * 260.0)
    let _ = rt_a.frame_with_host_ext([], now_ns, shaper, icons, host_a, clip, fn(
      base,
      sc_bytes,
    ) {
      win_a.submit_packet_ext(base, sc_bytes)
    })

    // Peer B: continuous typing with real event-inject timestamp for event->present latency!
    let ch = if steps % 2 == 0 { "x" } else { "y" }
    let inject_ns = @macos_host.host_now_ns()
    let res_b = rt_b.frame_with_host_ext(
      [
        Key(
          win_b.window_id(),
          inject_ns,
          0U,
          0U,
          Down,
          false,
          false,
          sess_b,
          (steps + 1).to_uint64(),
          ch,
          [InsertText(-1, 0, ch)],
        ),
      ],
      inject_ns,
      shaper,
      icons,
      host_b,
      clip,
      fn(base, sc_bytes) { win_b.submit_packet_ext(base, sc_bytes) },
    )
    if res_b is Some(Accepted) {
      peer_b_inject_ns.push(inject_ns)
    }

    // Inspector NSPanel (isolated domain): 10Hz snapshot update (every 6 ticks @ 60Hz)
    if steps % 6 == 0 {
      if rt_a.capture_inspector_snapshot() is Some(sn) {
        snap_ref.val = Some(sn)
      }
      insp_rt.dispatch_msg(@base.InspectorPanelEvent::SelectTab(0))
      let _ = insp_rt.frame_with_host_ext(
        [],
        now_ns,
        insp_shaper,
        insp_icons,
        host_i,
        clip,
        fn(base, sc_bytes) { win_i.submit_packet_ext(base, sc_bytes) },
      )
    }
    steps = steps + 1
  }

  win_a.set_frame_demand(false)
  win_b.set_frame_demand(false)
  // Wait up to 350ms for final presented handlers to arrive on both Peer windows.
  let drain_until = @macos_host.host_now_ns() + 350_000_000UL
  while @macos_host.host_now_ns() < drain_until {
    let tla = win_a.present_timestamps()
    let tlb = win_b.present_timestamps()
    if tla.total_presented.to_int() >= steps &&
      tlb.total_presented.to_int() >= peer_b_inject_ns.length() {
      break
    }
    let b = app.poll_dispatch(wait_ms=8)
    if b.max_barrier_serial != 0UL {
      app.ack_barrier(b.max_barrier_serial)
    }
  }
  let tl_a = win_a.present_timestamps()
  let tl_b = win_b.present_timestamps()
  let tl_i = win_i.present_timestamps()
  let iv_a = bench_intervals_ns(tl_a.timestamps_ns)
  let iv_b = bench_intervals_ns(tl_b.timestamps_ns)

  // Match each Peer B event inject timestamp with its corresponding next hardware presentation timestamp.
  let e2p_ns : Array[UInt64] = []
  let mut p_idx = 0
  for inj in peer_b_inject_ns {
    while p_idx < tl_b.timestamps_ns.length() && tl_b.timestamps_ns[p_idx] < inj {
      p_idx = p_idx + 1
    }
    if p_idx < tl_b.timestamps_ns.length() {
      e2p_ns.push(tl_b.timestamps_ns[p_idx] - inj)
      p_idx = p_idx + 1
    }
  }
  let edit_delta = rt_b.state().editor.edit.edit.text.length() -
    peer_b_edit_len_before
  let valid = iv_a.length() >= 20 &&
    iv_b.length() >= 20 &&
    e2p_ns.length() >= 20 &&
    edit_delta > 0 &&
    host_b.discards == 0
  println(
    "BENCH_JSON:{\"workload\":\"W7\",\"valid\":\{valid},\"display_hz\":\{disp_hz},\"steps\":\{steps},\"peer_a_presented\":\{tl_a.total_presented},\"peer_b_presented\":\{tl_b.total_presented},\"inspector_presented\":\{tl_i.total_presented},\"peer_a_skipped\":\{tl_a.skipped_count},\"peer_b_skipped\":\{tl_b.skipped_count},\"peer_a_interval_p50_ms\":\{bench_fmt3(bench_percentile_us(iv_a, 50) / 1000.0)},\"peer_a_interval_p95_ms\":\{bench_fmt3(bench_percentile_us(iv_a, 95) / 1000.0)},\"peer_b_interval_p95_ms\":\{bench_fmt3(bench_percentile_us(iv_b, 95) / 1000.0)},\"peer_b_input_to_present_p50_ms\":\{bench_fmt3(bench_percentile_us(e2p_ns, 50) / 1000.0)},\"peer_b_input_to_present_p95_ms\":\{bench_fmt3(bench_percentile_us(e2p_ns, 95) / 1000.0)},\"peer_b_input_to_present_mean_us\":\{bench_fmt2(bench_mean_us(e2p_ns))},\"peer_b_edit_chars_delta\":\{edit_delta},\"peer_b_discard_ime\":\{host_b.discards}}",
  )
  @macos_host.host_flush_stdout()
  insp_rt.dispose(insp_shaper, insp_icons)
  rt_b.dispose(shaper, icons)
  rt_a.dispose(shaper, icons)
  win_i.destroy()
  win_b.destroy()
  win_a.destroy()
  app.destroy()
  if !valid {
    @env.exit(1)
  }
}

///|
fn run_live_bench(
  workload : String,
  entry_ns : UInt64,
  spawn_ns_opt : UInt64?,
  idle_ms : UInt64,
) -> Unit raise {
  match workload {
    "W0" => run_bench_w0(entry_ns, spawn_ns_opt)
    "W1" => run_bench_w1(idle_ms)
    "W2" => run_bench_w2()
    "W3" => run_bench_w3()
    "W4" => run_bench_w4()
    "W5" => run_bench_w5()
    "W6" => run_bench_w6()
    "W7" => run_bench_w7()
    _ => {
      println(
        "workbench --bench-live error: unknown workload '\{workload}' (expected: W0 | W1 | W2 | W3 | W4 | W5 | W6 | W7)",
      )
      @env.exit(1)
    }
  }
}
