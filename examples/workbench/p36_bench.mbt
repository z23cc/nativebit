///|
using @wb_app {
  wb_vl_key,
  wb_search_key,
  wb_editor_key,
  wb_stream_replace_id,
  wb_stream_append_id,
}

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
/// A workbench drawn into a live native window at its point size and scale.
priv struct BenchWin {
  wb : Workbench
  win : @macos_host.NativeWindow
  w_pt : Float
  h_pt : Float
  scale : Float
}

///|
fn bench_open_window(
  app : @macos_host.AppContext,
  title : Bytes,
  width : Int32,
  height : Int32,
  role~ : @macos_host.WindowRole = Peer,
  domain_policy~ : @macos_host.DomainPolicy = MainShared,
  owner_window_id~ : UInt32 = 0U,
) -> @macos_host.NativeWindow raise {
  @macos_host.NativeWindow::open(app, {
    title_utf8: title,
    width_pt: width,
    height_pt: height,
    role,
    domain_policy,
    owner_window_id,
  })
}

///|
/// The window's size in points and its scale, `width` × `height` at 1x until it reports one.
fn bench_metrics(
  win : @macos_host.NativeWindow,
  width : Int32,
  height : Int32,
) -> (Float, Float, Float) {
  let (w_px0, h_px0, sc0) = win.metrics()
  let sc : Float = if sc0 > 0.0 { sc0 } else { 1.0 }
  let w_px = if w_px0 > 0 { w_px0 } else { width }
  let h_px = if h_px0 > 0 { h_px0 } else { height }
  (Float::from_int(w_px) / sc, Float::from_int(h_px) / sc, sc)
}

///|
/// A mounted workbench of `w_pt` × `h_pt` drawing the app's extended capabilities.
fn bench_workbench(
  app : @macos_host.AppContext,
  icons : @macos_host.MacosIconPort,
  w_pt : Float,
  h_pt : Float,
  var_vl~ : Bool = false,
) -> Workbench raise {
  let wb = Workbench::load(
    platform="macos",
    width=w_pt,
    height=h_pt,
    host_caps=app.caps(),
    icon_port=icons,
    var_vl~,
  )
  wb_mount(wb.host())
  wb
}

///|
fn bench_window(
  app : @macos_host.AppContext,
  icons : @macos_host.MacosIconPort,
  win : @macos_host.NativeWindow,
  width : Int32,
  height : Int32,
  var_vl~ : Bool = false,
) -> BenchWin raise {
  let (w_pt, h_pt, scale) = bench_metrics(win, width, height)
  {
    wb: bench_workbench(app, icons, w_pt, h_pt, var_vl~),
    win,
    w_pt,
    h_pt,
    scale,
  }
}

///|
fn[T : @engine.TextLayoutPort] BenchWin::frame(
  self : BenchWin,
  shaper : T,
  now_ns : UInt64,
  on_submit~ : () -> Unit = () => (),
) -> @engine.SubmitResult? {
  wb_submitted(
    wb_frame(
      self.wb.host(),
      shaper,
      now_ns,
      self.w_pt,
      self.h_pt,
      self.scale,
      submit=bytes => {
        on_submit()
        self.win.submit_packet(bytes)
      },
      submit_ext=(base, sidecar) => {
        on_submit()
        self.win.submit_packet_ext(base, sidecar)
      },
    ),
  )
}

///|
fn[T : @engine.TextLayoutPort] bench_offscreen(
  wb : Workbench,
  shaper : T,
  target : @macos_host.OffscreenTarget,
  now_ns : UInt64,
  w_pt : Float,
  h_pt : Float,
) -> @engine.SubmitResult? {
  wb_submitted(
    wb_offscreen_frame(wb.host(), shaper, target, now_ns, w_pt, h_pt, 2.0),
  )
}

///|
fn bench_pump(app : @macos_host.AppContext, wait_ms : Int32) -> Unit raise {
  let b = app.poll_dispatch(wait_ms~)
  if b.max_barrier_serial != 0UL {
    app.ack_barrier(b.max_barrier_serial)
  }
}

///|
/// A primary click `(dx, dy)` into the node keyed `key`; `false` when it is not laid out.
fn bench_click(
  wb : Workbench,
  key : UInt64,
  dx : Float,
  dy : Float,
  now_ns : UInt64,
) -> Bool {
  let scene = wb.driver().scene()
  let id = scene.find_unique_by_key(key)
  guard id.is_present() && scene.abs_rect(id) is Some(r) else { return false }
  let d = wb.driver()
  d.push_pointer(r.x + dx, r.y + dy, Down, now_ns~, seq_id=1U)
  d.push_pointer(r.x + dx, r.y + dy, Up, now_ns=now_ns + 1_000UL, seq_id=1U)
  true
}

///|
/// A key-down the platform interpreted as `interp`, quoting the live IME session.
fn bench_key(
  wb : Workbench,
  code : UInt32,
  seq : UInt64,
  chars : String,
  interp : @engine.KeyInterp,
) -> Unit {
  let d = wb.driver()
  d.push_host_key(Window, code, 0U, session=d.ime_session(), seq~, chars~, interps=[
    interp,
  ])
}

///|
fn bench_type(wb : Workbench, seq : UInt64, ch : String) -> Unit {
  bench_key(wb, 0U, seq, ch, InsertText(-1, 0, ch))
}

///|
fn bench_scroll(wb : Workbench, key : UInt64, y : Double) -> Unit {
  wb.work().scroll_to(wb.driver().root_scope(), key, y, _ => ()) |> ignore
}

///|
fn bench_needs_frame(wb : Workbench) -> Bool {
  let d = wb.driver()
  d.needs_frame() || d.ext_needs_frame()
}

///|
/// The editor's IME discard requests, the `discard_ime` a window host carried out.
fn bench_editor_discards(wb : Workbench) -> Int32 {
  wb.editor().buffer().discard_requests()
}

///|
/// W0: Cold startup (`posix_spawn` -> first Accepted frame `MTLDrawable.presentedTime > 0.0` on real NSWindow).
/// Fails with exit code 1 and `spawn_to_first_present_ms: null` if presentation does not occur.
fn run_bench_w0(entry_ns : UInt64, spawn_ns_opt : UInt64?) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let win = bench_open_window(app, b"NativeBit Bench W0", 1080, 700)
  win.show()
  let disp_hz = win.display_hz()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let bw = bench_window(app, icons, win, 1080, 700)
  let enc_t0 = @macos_host.host_now_ns()
  let mut accepted = false
  for _try = 0; _try < 8; _try = _try + 1 {
    if bw.frame(shaper, @macos_host.host_now_ns()) is Some(Accepted) {
      accepted = true
      break
    }
    bench_pump(app, 8)
  }
  let enc_t1 = @macos_host.host_now_ns()
  let mut submitted_frames : UInt64 = if accepted { 1UL } else { 0UL }
  let deadline = @macos_host.host_now_ns() + 3_000_000_000UL
  let mut tl = win.present_timestamps()
  while accepted &&
        tl.first_present_ns == 0UL &&
        @macos_host.host_now_ns() < deadline {
    bench_pump(app, 4)
    tl = win.present_timestamps()
    // On macOS, QuartzCore reports presentedTime == 0.0 for the initial 1-2 drawables
    // while WindowServer binds the brand-new CAMetalLayer's CAImageQueue. Re-submit the
    // rendered first frame until the first real hardware scanout (presentedTime > 0.0).
    if tl.first_present_ns == 0UL &&
      tl.skipped_count >= submitted_frames &&
      submitted_frames < 12UL {
      if bw.wb.ext().last_accepted() is Some((pkt, sidecar, _)) {
        let res = match sidecar {
          Some(sc_bytes) => win.submit_packet_ext(pkt, sc_bytes)
          None => win.submit_packet(pkt)
        }
        if res is Accepted {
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
    bw.wb.ext().release_icons()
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
  bw.wb.ext().release_icons()
  win.destroy()
  app.destroy()
}

///|
/// W1: 10s real-window idle (verifies 0 ticks / 0 submits while blocked in `poll_dispatch`).
fn run_bench_w1(idle_ms : UInt64) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let win = bench_open_window(app, b"NativeBit Bench W1 Idle", 1080, 700)
  win.show()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let bw = bench_window(app, icons, win, 1080, 700)
  for _try = 0; _try < 8; _try = _try + 1 {
    if bw.frame(shaper, @macos_host.host_now_ns()) is Some(Accepted) {
      break
    }
    bench_pump(app, 8)
  }
  win.set_frame_demand(false)
  let settle_until = @macos_host.host_now_ns() + 1_000_000_000UL
  while @macos_host.host_now_ns() < settle_until {
    bench_pump(app, 50)
  }
  let d = bw.wb.driver()
  let enc0 = d.staged_frames()
  let mut idle_ticks = 0
  let mut idle_submits = 0
  let t0 = @macos_host.host_now_ns()
  let end_ns = t0 + idle_ms * 1_000_000UL
  println("BENCH_IDLE_READY")
  @macos_host.host_flush_stdout()
  while @macos_host.host_now_ns() < end_ns {
    let rem_ms = ((end_ns - @macos_host.host_now_ns()) / 1_000_000UL).to_int()
    let wait = if rem_ms > 1 { rem_ms } else { 1 }
    bench_pump(app, wait)
    if bench_needs_frame(bw.wb) {
      idle_ticks = idle_ticks + 1
      bw.frame(shaper, @macos_host.host_now_ns(), on_submit=() => {
        idle_submits = idle_submits + 1
      })
      |> ignore
    }
  }
  let elapsed_ms = (@macos_host.host_now_ns() - t0).to_double() / 1_000_000.0
  let enc1 = d.staged_frames()
  println(
    "BENCH_JSON:{\"workload\":\"W1\",\"idle_ms\":\{bench_fmt2(elapsed_ms)},\"idle_ticks\":\{idle_ticks},\"idle_submits\":\{idle_submits},\"encodes_delta\":\{enc1 - enc0}}",
  )
  @macos_host.host_flush_stdout()
  bw.wb.ext().release_icons()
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
  let wb = bench_workbench(app, icons, 1080.0, 700.0)
  let mut sim_ns = 1_000_000_000UL
  for w = 0; w < 20; w = w + 1 {
    bench_scroll(wb, wb_vl_key, w.to_double() * 180.0)
    bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0) |> ignore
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
    bench_scroll(wb, wb_vl_key, sy)
    let res = bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0)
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
  wb.ext().release_icons()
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
  let wb = bench_workbench(app, icons, 1080.0, 700.0)
  let mut sim_ns = 1_000_000_000UL
  bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0) |> ignore
  let _ = target.wait_timing()
  sim_ns = sim_ns + 10_000_000UL
  if bench_click(wb, wb_editor_key, 20.0, 18.0, sim_ns) {
    bench_offscreen(wb, shaper, target, sim_ns + 1_000UL, 1080.0, 700.0)
    |> ignore
    let _ = target.wait_timing()
  }
  let (append, replace) = match
    (
      wb.work().stream(wb_stream_append_id),
      wb.work().stream(wb_stream_replace_id),
    ) {
    (Some(Append(a)), Some(Replace(r))) => (a, r)
    _ => fail("W3: the workbench streams are not bound")
  }
  let frames = 120
  let lat_ns : Array[UInt64] = []
  let gpu_ns : Array[UInt64] = []
  let mut seq_a = 1UL
  let mut seq_r = 1UL
  let mut accepted = 0
  for i = 0; i < frames; i = i + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let t0 = @macos_host.host_now_ns()
    // `post` is one-based: the gate sees `seq_a` and `seq_r`, as Elm's did.
    for _k = 0; _k < 8; _k = _k + 1 {
      append.post(0UL, seq_a + 1UL, "[log #\{seq_a}] token stream payload\n")
      |> ignore
      seq_a = seq_a + 1UL
    }
    for _r = 0; _r < 4; _r = _r + 1 {
      replace.post(0UL, seq_r + 1UL, "diag rev=\{seq_r}") |> ignore
      seq_r = seq_r + 1UL
    }
    let ch = if i % 2 == 0 { "a" } else { "b" }
    bench_type(wb, (i + 1).to_uint64(), ch)
    let res = bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0)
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
  let gstats = wb.work().stream_stats()
  let valid = accepted == frames && gpu_ns.length() == frames
  println(
    "BENCH_JSON:{\"workload\":\"W3\",\"valid\":\{valid},\"frames\":\{frames},\"accepted\":\{accepted},\"input_elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(lat_ns, 50) / 1000.0)},\"input_elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(lat_ns, 95) / 1000.0)},\"input_elapsed_p99_ms\":\{bench_fmt3(bench_percentile_us(lat_ns, 99) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"dropped_stale\":\{gstats.dropped_stale},\"dropped_dup\":\{gstats.dropped_dup},\"append_batches\":\{wb.append_batches()}}",
  )
  @macos_host.host_flush_stdout()
  wb.ext().release_icons()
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
  let win = bench_open_window(
    app, b"NativeBit Bench W4 Spring Pacing", 1080, 700,
  )
  win.show()
  let disp_hz = win.display_hz()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let bw = bench_window(app, icons, win, 1080, 700)
  // Initial warm frame & settle.
  for _try = 0; _try < 8; _try = _try + 1 {
    if bw.frame(shaper, @macos_host.host_now_ns()) is Some(Accepted) {
      break
    }
    bench_pump(app, 8)
  }
  let warm_until = @macos_host.host_now_ns() + 150_000_000UL
  while @macos_host.host_now_ns() < warm_until {
    bench_pump(app, 16)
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
    bench_pump(app, 8)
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
      bw.wb.run_command(@wb_app.wb_cmd_open_palette)
    } else if submitted_accepted % 24 == 12 {
      bw.wb
      .driver()
      .push_key(@signal.KeyInput::selector(@engine.sel_cancel_operation))
      |> ignore
    }
    let t0 = @macos_host.host_now_ns()
    let res = bw.frame(shaper, now_ns)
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
    bench_pump(app, 8)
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
  bw.wb.ext().release_icons()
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
  let wb = bench_workbench(app, icons, 2560.0, 1440.0)
  let mut sim_ns = 1_000_000_000UL
  bench_offscreen(wb, shaper, target, sim_ns, 2560.0, 1440.0) |> ignore
  let _ = target.wait_timing()
  sim_ns = sim_ns + 10_000_000UL
  if bench_click(wb, wb_search_key, 20.0, 12.0, sim_ns) {
    bench_offscreen(wb, shaper, target, sim_ns + 1_000UL, 2560.0, 1440.0)
    |> ignore
    let _ = target.wait_timing()
  }
  for w = 0; w < 15; w = w + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let ch = if w % 2 == 0 { "a" } else { "b" }
    bench_type(wb, (w + 1).to_uint64(), ch)
    bench_offscreen(wb, shaper, target, sim_ns, 2560.0, 1440.0) |> ignore
    let _ = target.wait_timing()
  }
  let search_len_before = wb.search_text().length()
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
    bench_type(wb, (i + 20).to_uint64(), ch)
    let res = bench_offscreen(wb, shaper, target, sim_ns, 2560.0, 1440.0)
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
  let search_len_delta = wb.search_text().length() - search_len_before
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
    wb.ext().release_icons()
    target.destroy()
    app.destroy()
    @env.exit(1)
  }
  println(
    "BENCH_JSON:{\"workload\":\"W5\",\"valid\":true,\"resolution\":\"5120x2880\",\"frames\":\{frames},\"accepted\":\{accepted},\"edit_chars_delta\":\{search_len_delta},\"gpu_samples\":\{gpu_ns.length()},\"gpu_p50_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 50) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"gpu_p99_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 99) / 1000.0)},\"commit_complete_p50_ms\":\{bench_fmt3(bench_percentile_us(wall_ns, 50) / 1000.0)},\"commit_complete_p95_ms\":\{bench_fmt3(bench_percentile_us(wall_ns, 95) / 1000.0)},\"frame_cpu_p50_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 50) / 1000.0)},\"frame_cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(thread_cpu_ns, 95) / 1000.0)},\"frame_elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(elapsed_ns, 50) / 1000.0)},\"frame_elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(elapsed_ns, 95) / 1000.0)},\"shape_calls\":\{sstats.shape_calls},\"shape_cpu_total_ms\":\{bench_fmt3(sstats.shape_total_ns.to_double() / 1_000_000.0)},\"shape_wall_total_ms\":\{bench_fmt3(shape_wall_ns.to_double() / 1_000_000.0)},\"shape_cpu_p95_ms\":\{bench_fmt3(bench_percentile_us(shape_cpu_per_frame_ns, 95) / 1000.0)},\"shape_cpu_pct\":\{bench_fmt2(shape_cpu_pct)},\"glyph_hits\":\{sstats.glyph_cache_hits},\"glyph_misses\":\{sstats.glyph_cache_misses}}",
  )
  @macos_host.host_flush_stdout()
  wb.ext().release_icons()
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
  let wb = bench_workbench(app, icons, 1080.0, 700.0)
  let mut sim_ns = 1_000_000_000UL
  bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0) |> ignore
  let _ = target.wait_timing()
  sim_ns = sim_ns + 10_000_000UL
  if bench_click(wb, wb_editor_key, 20.0, 18.0, sim_ns) {
    bench_offscreen(wb, shaper, target, sim_ns + 1_000UL, 1080.0, 700.0)
    |> ignore
    let _ = target.wait_timing()
  }
  let discards0 = bench_editor_discards(wb)
  sim_ns = sim_ns + 10_000_000UL
  bench_key(wb, 45U, 1UL, "z", SetMarkedText(-1, 0, 8, 0, "zhongwen", []))
  bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0) |> ignore
  let _ = target.wait_timing()
  let frames = 60
  let cpu_ns : Array[UInt64] = []
  let gpu_ns : Array[UInt64] = []
  let mut accepted = 0
  for i = 0; i < frames; i = i + 1 {
    sim_ns = sim_ns + 16_000_000UL
    let t0 = @macos_host.host_now_ns()
    bench_scroll(wb, wb_vl_key, (i + 1).to_double() * 120.0)
    let res = bench_offscreen(wb, shaper, target, sim_ns, 1080.0, 700.0)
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
  let discards = bench_editor_discards(wb) - discards0
  let marked = wb.editor().is_composing()
  let valid = accepted == frames &&
    gpu_ns.length() == frames &&
    discards == 0 &&
    marked
  println(
    "BENCH_JSON:{\"workload\":\"W6\",\"valid\":\{valid},\"frames\":\{frames},\"scroll_elapsed_p50_ms\":\{bench_fmt3(bench_percentile_us(cpu_ns, 50) / 1000.0)},\"scroll_elapsed_p95_ms\":\{bench_fmt3(bench_percentile_us(cpu_ns, 95) / 1000.0)},\"gpu_p95_ms\":\{bench_fmt3(bench_percentile_us(gpu_ns, 95) / 1000.0)},\"discard_ime\":\{discards},\"marked_preserved\":\{marked}}",
  )
  @macos_host.host_flush_stdout()
  wb.ext().release_icons()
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
  let win_a = bench_open_window(app, b"NativeBit W7 Peer A (Scroll)", 960, 640)
  let win_b = bench_open_window(
    app, b"NativeBit W7 Peer B (VarVL + Editor)", 840, 560,
  )
  let win_i = bench_open_window(
    app,
    b"NativeBit W7 Inspector",
    420,
    600,
    role=AuxiliaryNonactivating,
    domain_policy=NewIsolated,
    owner_window_id=win_a.window_id(),
  )
  win_a.show()
  win_b.show()
  win_i.show()
  let disp_hz = win_a.display_hz()

  let shaper = @macos_host.MacosTextShaper::new(app)
  let icons = @macos_host.MacosIconPort::new(app)
  let insp_shaper = @macos_host.MacosTextShaper::for_window(app, win_i)
  let a = bench_window(app, icons, win_a, 960, 640)
  let b = bench_window(app, icons, win_b, 840, 560, var_vl=true)
  let (wi_pt, hi_pt, sci) = bench_metrics(win_i, 420, 600)
  let inspect = @signal_inspector.SignalInspector::new(a.wb.ext())
  inspect.set_capture(true)
  let panel = InspectorPanel::load(platform="macos", width=wi_pt, height=hi_pt)
  wb_mount(panel.host())
  let insp_frame = (now_ns : UInt64) => {
    wb_frame(
      panel.host(),
      insp_shaper,
      now_ns,
      wi_pt,
      hi_pt,
      sci,
      submit=bytes => win_i.submit_packet(bytes),
      submit_ext=(base, sidecar) => win_i.submit_packet_ext(base, sidecar),
    )
    |> ignore
  }

  // Initial Accepted frames for all 3 real windows + focus Peer B editor.
  a.frame(shaper, @macos_host.host_now_ns()) |> ignore
  b.frame(shaper, @macos_host.host_now_ns()) |> ignore
  let t_click = @macos_host.host_now_ns()
  if bench_click(b.wb, wb_editor_key, 20.0, 18.0, t_click) {
    b.frame(shaper, t_click + 1_000UL) |> ignore
  }
  // Wait briefly for initial presentation settle.
  let settle_until = @macos_host.host_now_ns() + 150_000_000UL
  while @macos_host.host_now_ns() < settle_until {
    bench_pump(app, 16)
  }

  win_a.reset_present_timestamps()
  win_b.reset_present_timestamps()
  win_i.reset_present_timestamps()
  win_a.set_frame_demand(true)
  win_b.set_frame_demand(true)

  let target_frames = 72
  let mut steps = 0
  let mut last_tick = win_a.display_tick_serial()
  let frame_budget_ns : UInt64 = 1_000_000_000UL /
    (if disp_hz > 0 { disp_hz } else { 60 }).to_uint64()
  let mut next_fallback = @macos_host.host_now_ns()
  let deadline = @macos_host.host_now_ns() + 8_000_000_000UL
  let peer_b_inject_ns : Array[UInt64] = []
  let peer_b_edit_len_before = b.wb.editor_text().length()
  let discards0 = bench_editor_discards(b.wb)

  while steps < target_frames && @macos_host.host_now_ns() < deadline {
    bench_pump(app, 8)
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
    bench_scroll(a.wb, wb_vl_key, (steps + 1).to_double() * 260.0)
    a.frame(shaper, now_ns) |> ignore

    // Peer B: continuous typing with real event-inject timestamp for event->present latency!
    let ch = if steps % 2 == 0 { "x" } else { "y" }
    let inject_ns = @macos_host.host_now_ns()
    bench_type(b.wb, (steps + 1).to_uint64(), ch)
    if b.frame(shaper, inject_ns) is Some(Accepted) {
      peer_b_inject_ns.push(inject_ns)
    }

    // Inspector NSPanel (isolated domain): 10Hz snapshot update (every 6 ticks @ 60Hz)
    if steps % 6 == 0 {
      if inspect.snapshot() is Some(sn) {
        panel.show(Some(sn))
      }
      insp_frame(now_ns)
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
    bench_pump(app, 8)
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
  let edit_delta = b.wb.editor_text().length() - peer_b_edit_len_before
  let discards = bench_editor_discards(b.wb) - discards0
  let valid = iv_a.length() >= 20 &&
    iv_b.length() >= 20 &&
    e2p_ns.length() >= 20 &&
    edit_delta > 0 &&
    discards == 0
  println(
    "BENCH_JSON:{\"workload\":\"W7\",\"valid\":\{valid},\"display_hz\":\{disp_hz},\"steps\":\{steps},\"peer_a_presented\":\{tl_a.total_presented},\"peer_b_presented\":\{tl_b.total_presented},\"inspector_presented\":\{tl_i.total_presented},\"peer_a_skipped\":\{tl_a.skipped_count},\"peer_b_skipped\":\{tl_b.skipped_count},\"peer_a_interval_p50_ms\":\{bench_fmt3(bench_percentile_us(iv_a, 50) / 1000.0)},\"peer_a_interval_p95_ms\":\{bench_fmt3(bench_percentile_us(iv_a, 95) / 1000.0)},\"peer_b_interval_p95_ms\":\{bench_fmt3(bench_percentile_us(iv_b, 95) / 1000.0)},\"peer_b_input_to_present_p50_ms\":\{bench_fmt3(bench_percentile_us(e2p_ns, 50) / 1000.0)},\"peer_b_input_to_present_p95_ms\":\{bench_fmt3(bench_percentile_us(e2p_ns, 95) / 1000.0)},\"peer_b_input_to_present_mean_us\":\{bench_fmt2(bench_mean_us(e2p_ns))},\"peer_b_edit_chars_delta\":\{edit_delta},\"peer_b_discard_ime\":\{discards}}",
  )
  @macos_host.host_flush_stdout()
  b.wb.ext().release_icons()
  a.wb.ext().release_icons()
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
