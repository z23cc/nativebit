///|
#borrow(out6)
extern "C" fn nb_host_bench_domain_counts(
  domain_or_app_handle : Int64,
  out6 : FixedArray[Int32],
) -> Int32 = "nb_host_bench_domain_counts"

///|
#borrow(out7)
extern "C" fn nb_host_bench_process_counts(
  app_handle : Int64,
  out7 : FixedArray[Int32],
) = "nb_host_bench_process_counts"

///|
extern "C" fn nb_host_bench_enqueue_scroll(
  window_handle : Int64,
  dy_pt : Float,
) -> Int32 = "nb_host_bench_enqueue_scroll"

///|
extern "C" fn nb_host_bench_request_close(window_handle : Int64) -> Int32 = "nb_host_bench_request_close"

///|
/// Synthetic wheel events sent in one direction before the soak scroll reverses.
let run_bench_scroll_leg : Int32 = 120

///|
/// Opt-in soak instrumentation for the Signal window loop:
/// - `NATIVEBIT_TELEMETRY_MS`: print `NATIVEBIT_TELEMETRY {json}` at start, every interval and
///   after teardown.
/// - `NATIVEBIT_BENCH_SCROLL`: queue one wheel event of that many points per display interval.
/// - `NATIVEBIT_BENCH_STOP_ON_STALL=1`: end a scroll run on the first stalled sample.
/// - `NATIVEBIT_BENCH_CLOSE_MS`: press the window close button once after that many milliseconds.
///
/// Every deadline only bounds the loop's wait, so an idle window still blocks between them.
priv struct RunBench {
  telemetry_ns : UInt64
  scroll_pt : Float
  mut close_at_ns : UInt64
  mut last_progress : (Int32, Int32)?
  start_ns : UInt64
  mut next_sample_ns : UInt64
  mut next_scroll_ns : UInt64
  mut close_sent : Bool
  mut seq : Int32
  mut submits : Int32
  mut accepted : Int32
  mut scroll_events : Int32
  mut last_stats : (Int32, Int32, Int32)
  mut last_live_nodes : Int32
}

///|
fn run_bench_env_int(name : String) -> Int32 {
  guard @env.get_env_var(name) is Some(raw) else { return 0 }
  let value = @string.parse_int(raw) catch { _ => 0 }
  value.clamp(min=0, max=86_400_000)
}

///|
fn RunBench::from_env(now_ns : UInt64) -> RunBench {
  let telemetry_ms = run_bench_env_int("NATIVEBIT_TELEMETRY_MS")
  let close_ms = run_bench_env_int("NATIVEBIT_BENCH_CLOSE_MS")
  let telemetry_ns = telemetry_ms.to_uint64() * 1_000_000UL
  let scroll_pt = run_bench_env_int("NATIVEBIT_BENCH_SCROLL").clamp(
    min=0,
    max=2000,
  )
  {
    telemetry_ns,
    scroll_pt: Float::from_int(scroll_pt),
    last_progress: if scroll_pt > 0 &&
      run_bench_env_int("NATIVEBIT_BENCH_STOP_ON_STALL") == 1 {
      Some((0, 0))
    } else {
      None
    },
    close_at_ns: if close_ms > 0 {
      now_ns + close_ms.to_uint64() * 1_000_000UL
    } else {
      0UL
    },
    start_ns: now_ns,
    next_sample_ns: now_ns + telemetry_ns,
    next_scroll_ns: now_ns,
    close_sent: false,
    seq: 0,
    submits: 0,
    accepted: 0,
    scroll_events: 0,
    last_stats: (0, 0, 0),
    last_live_nodes: -1,
  }
}

///|
fn RunBench::on_submit(self : RunBench, result : @engine.SubmitResult) -> Unit {
  self.submits += 1
  if result is Accepted {
    self.accepted += 1
  }
}

///|
/// Earliest pending deadline, or 0 when nothing is armed.
fn RunBench::next_deadline_ns(self : RunBench) -> UInt64 {
  let mut due = 0UL
  let pick = fn(due : UInt64, t : UInt64) {
    if due == 0UL || t < due {
      t
    } else {
      due
    }
  }
  if self.telemetry_ns > 0UL {
    due = pick(due, self.next_sample_ns)
  }
  if self.scroll_pt > 0.0 {
    due = pick(due, self.next_scroll_ns)
  }
  if self.close_at_ns > 0UL && !self.close_sent {
    due = pick(due, self.close_at_ns)
  }
  due
}

///|
/// Bound `wait_ms` (-1 = infinite) by the next armed deadline, never below 1 ms.
fn RunBench::cap_wait_ms(
  self : RunBench,
  now_ns : UInt64,
  wait_ms : Int32,
) -> Int32 {
  let due = self.next_deadline_ns()
  if due == 0UL {
    return wait_ms
  }
  let until = if due > now_ns {
    ((due - now_ns + 999_999UL) / 1_000_000UL)
    .to_int()
    .clamp(min=1, max=86_400_000)
  } else {
    1
  }
  if wait_ms < 0 || until < wait_ms {
    until
  } else {
    wait_ms
  }
}

///|
/// Fire due scroll and close drivers before the next poll so they land in that batch.
fn RunBench::drive(
  self : RunBench,
  win : NativeWindow,
  now_ns : UInt64,
  frame_ns : UInt64,
) -> Unit {
  if self.scroll_pt > 0.0 && now_ns >= self.next_scroll_ns {
    let leg = self.scroll_events / run_bench_scroll_leg
    let dy = if leg % 2 == 0 { self.scroll_pt } else { -self.scroll_pt }
    if nb_host_bench_enqueue_scroll(win.handle, dy) != 0 {
      self.scroll_events += 1
    }
    let step = if frame_ns > 0UL { frame_ns } else { 16_666_667UL }
    self.next_scroll_ns = now_ns + step
  }
  if self.close_at_ns > 0UL && !self.close_sent && now_ns >= self.close_at_ns {
    self.close_sent = true
    let _ = nb_host_bench_request_close(win.handle)
  }
}

///|
fn RunBench::emit(
  self : RunBench,
  phase : String,
  now_ns : UInt64,
  ctx : AppContext?,
  win : NativeWindow?,
  live_nodes : Int32,
  stats : (Int32, Int32, Int32),
  occluded? : Bool,
) -> Unit {
  let domain = FixedArray::make(6, -1)
  let mut gpu_samples = 0UL
  let mut gpu_total_ns = 0UL
  let mut presents = 0UL
  let mut window_id = 0U
  let mut display_hz = 0
  if win is Some(w) && w.handle != 0L {
    window_id = w.id
    display_hz = w.display_hz()
    let h = nb_host_window_resource_domain(w.handle)
    if nb_host_bench_domain_counts(h, domain) == 0 {
      domain.fill(-1)
    }
    let gpu = w.gpu_stats()
    gpu_samples = gpu.sample_count
    gpu_total_ns = gpu.total_gpu_ns
    presents = gpu.present_count
  }
  let process = FixedArray::make(7, 0)
  let app_handle = match ctx {
    Some(c) => c.handle
    None => 0L
  }
  nb_host_bench_process_counts(app_handle, process)
  let display_links = match ctx {
    Some(c) => c.active_display_links()
    None => 0
  }
  let visibility = match occluded {
    Some(value) => "\"occluded\":\{value},"
    None => ""
  }
  let (views, layouts, encodes) = stats
  let t_ms = (now_ns - self.start_ns) / 1_000_000UL
  println(
    "NATIVEBIT_TELEMETRY {\"v\":1,\"phase\":\"\{phase}\",\"seq\":\{self.seq},\"t_ms\":\{t_ms}," +
    visibility +
    "\"window_id\":\{window_id},\"display_hz\":\{display_hz},\"live_nodes\":\{live_nodes},\"views\":\{views}," +
    "\"layouts\":\{layouts},\"encodes\":\{encodes},\"submits\":\{self.submits}," +
    "\"accepted\":\{self.accepted},\"in_flight\":\{process[1]}," +
    "\"atlas_pages_mono\":\{domain[0]},\"atlas_pages_color\":\{domain[1]}," +
    "\"glyph_cache\":\{domain[2]},\"text_shapes\":\{domain[3]},\"icons\":\{domain[4]}," +
    "\"atlas_evictions\":\{domain[5]},\"gpu_samples\":\{gpu_samples}," +
    "\"gpu_total_ns\":\{gpu_total_ns},\"presents\":\{presents}," +
    "\"display_links\":\{display_links},\"app_windows\":\{process[0]}," +
    "\"live_apps\":\{process[2]},\"live_windows\":\{process[3]}," +
    "\"live_domains\":\{process[4]},\"live_nswindows\":\{process[5]}," +
    "\"live_views\":\{process[6]},\"scroll_events\":\{self.scroll_events}}",
  )
  host_flush_stdout()
  self.seq += 1
  self.last_stats = stats
  self.last_live_nodes = live_nodes
}

///|
/// Record the first frame as the baseline. Only a full interval can fail.
fn RunBench::check_progress(
  self : RunBench,
  phase : String,
  now_ns : UInt64,
) -> Unit {
  guard self.last_progress is Some((events, frames)) else { return }
  if phase == "sample" &&
    (self.scroll_events <= events || self.accepted <= frames) {
    self.close_at_ns = now_ns
  }
  self.last_progress = Some((self.scroll_events, self.accepted))
}

///|
fn RunBench::emit_signal(
  self : RunBench,
  phase : String,
  ctx : AppContext,
  win : NativeWindow,
  host : @runtime_abi.RuntimeHost,
) -> Unit {
  if self.telemetry_ns > 0UL {
    let driver = host.driver()
    let scene = driver.scene()
    let now = host_now_ns()
    self.check_progress(phase, now)
    // Signal runs effects instead of whole-view renders. Retries reuse the staged packet.
    self.emit(
      phase,
      now,
      Some(ctx),
      Some(win),
      scene.live_node_count(),
      (
        driver.graph().total_effect_runs(),
        scene.layout_count(),
        driver.staged_frames(),
      ),
      occluded=driver.is_occluded(),
    )
  }
}

///|
/// Final record after every host resource is released: only process-wide live counts are read.
fn RunBench::emit_exit(self : RunBench) -> Unit {
  if self.telemetry_ns > 0UL {
    self.emit(
      "exit",
      host_now_ns(),
      None,
      None,
      self.last_live_nodes,
      self.last_stats,
    )
  }
}

///|
fn RunBench::sample_due(self : RunBench, now_ns : UInt64) -> Bool {
  if self.telemetry_ns == 0UL || now_ns < self.next_sample_ns {
    return false
  }
  // Skip missed intervals instead of bursting after a long stall.
  while self.next_sample_ns <= now_ns {
    self.next_sample_ns += self.telemetry_ns
  }
  true
}
