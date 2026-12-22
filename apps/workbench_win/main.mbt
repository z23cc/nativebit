///|
/// Windows executable shell for `apps/workbench_app` (`docs/phase4-spec.md` §2.1).
/// All pure state, view, update, and deterministic `--script` gates live in the 4-target
/// package `z23cc/nativebit_apps/workbench_app`; this shell only wires the Win32 Signal host.
using @wb_app {type Workbench, wb_editor_key, utf8_bytes, run_headless_script}

///|
let wb_clear_dark : @nb.Color = @nb.Color::rgb(13, 17, 26)

///|
/// A workbench for a Win32 window of `width` × `height` points: Ctrl is the primary modifier,
/// the streams run on the host clock and double clicks use the system interval.
fn win_workbench(
  width : Float,
  height : Float,
  host_caps~ : UInt32 = 0U,
  icon_port? : &@engine.IconPort,
  titlebar_h~ : Float = 32.0,
  safe_left~ : Float = 78.0,
) -> Workbench raise {
  let wb = Workbench::load(
    platform="windows",
    width~,
    height~,
    titlebar_h~,
    safe_left~,
    primary_mod=@engine.mod_ctrl,
    host_caps~,
    icon_port?,
    stream_clock=@win.host_now_ns,
  )
  wb.driver().set_double_click_interval_ns(@win.double_click_interval_ns())
  wb
}

///|
/// Mounts `wb`'s bundle when that has not happened yet.
fn win_mount(wb : Workbench) -> Unit raise {
  let host = wb.host()
  if host.state() is Loaded {
    let rc = host.mount()
    guard rc == 0 else { fail("workbench_win: mount failed with \{rc}") }
  }
}

///|
/// One frame of `wb` at `now_ns`: the staged extended packet goes to `submit_ext` with its
/// sidecar, an empty one when the frame has none.
fn[T : @engine.TextLayoutPort] win_frame(
  wb : Workbench,
  shaper : T,
  now_ns : UInt64,
  width_pt : Float,
  height_pt : Float,
  scale : Float,
  submit_ext : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  clear_color~ : @nb.Color = wb_clear_dark,
) -> @engine.SubmitResult? {
  let d = wb.driver()
  d.set_frame_time_ns(now_ns)
  let outcome = wb
    .host()
    .flush_ext(
      shaper,
      submit=bytes => {
        match d.staged_ext_packet() {
          Some({ sidecar: Some(sidecar), base, .. }) =>
            submit_ext(base, sidecar)
          _ => submit_ext(bytes, [])
        }
      },
      viewport_w=width_pt,
      viewport_h=height_pt,
      scale~,
      clear_color~,
    )
  match outcome {
    Frame(_, r) => r
    Refused(_) => None
  }
}

///|
fn run_offscreen_snap(path : String) -> Unit raise {
  let app = @win.AppContext::new()
  let shaper = @win.WinTextShaper::new(app)
  let icon_port = @win.WinIconPort::new(app)
  let target = @win.OffscreenTarget::new(app, 2160, 1400)
  let wb = win_workbench(1080.0, 700.0, host_caps=app.caps(), icon_port~)
  win_mount(wb)
  let res = win_frame(wb, shaper, @win.host_now_ns(), 1080.0, 700.0, 2.0, (
    base,
    sc,
  ) => target.submit_packet_ext(base, sc))
  target.save_png(utf8_bytes(path))
  println(
    "NativeBit workbench_win --snap: d3d11=\{app.d3d11_available()} warp=\{app.is_warp()} caps=\{app.caps()} submit=\{@debug.to_string(res)} png=\{path}",
  )
  wb.driver().scene().release_all_shapes(shaper)
  wb.ext().release_icons()
  target.destroy()
  app.destroy()
}

///|
/// The `--ci-smoke` window port: the real Win32 window with an in-memory clipboard, so the
/// smoke reads exactly what a copy wrote.
priv struct SmokePort {
  inner : @win_signal.SignalWinWindow
  mut clip : String
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn submit(self, bytes) {
  @signal_host.SignalWindowPort::submit(self.inner, bytes)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn sync_ime_model(
  self,
  active,
  session,
  seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  @signal_host.SignalWindowPort::sync_ime_model(
    self.inner,
    active,
    session,
    seq,
    text,
    sel_start,
    sel_len,
    marked_start,
    marked_len,
  )
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn sync_ime_geometry(
  self,
  session,
  caret,
  rect,
) {
  @signal_host.SignalWindowPort::sync_ime_geometry(
    self.inner,
    session,
    caret,
    rect,
  )
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn discard_ime(
  self,
  session,
) {
  @signal_host.SignalWindowPort::discard_ime(self.inner, session)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn write_clipboard(
  self,
  text,
) {
  self.clip = text
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn request_copy(
  self,
  text,
  done,
) {
  self.clip = text
  done(Done)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn read_clipboard(self) {
  self.clip
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn ax_active(self) {
  @signal_host.SignalWindowPort::ax_active(self.inner)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn ax_expire(self, now_ns) {
  @signal_host.SignalWindowPort::ax_expire(self.inner, now_ns)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn publish_ax(
  self,
  bytes,
  rev,
) {
  @signal_host.SignalWindowPort::publish_ax(self.inner, bytes, rev)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn now_ns(self) {
  @signal_host.SignalWindowPort::now_ns(self.inner)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn window_id(self) {
  @signal_host.SignalWindowPort::window_id(self.inner)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn supports_ext(self) {
  @signal_host.SignalWindowPort::supports_ext(self.inner)
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn submit_ext(
  self,
  base,
  sidecar,
  caps,
  gen,
) {
  @signal_host.SignalWindowPort::submit_ext(
    self.inner,
    base,
    sidecar,
    caps,
    gen,
  )
}

///|
impl @signal_host.SignalWindowPort for SmokePort with fn metrics_gen(self) {
  @signal_host.SignalWindowPort::metrics_gen(self.inner)
}

///|
/// Drain one dispatch batch into `sig`, acknowledge its barrier outside any OS callback stack
/// and step a frame. Returns the number of dispatch items.
fn ci_pump_step(
  app : @win.AppContext,
  sig : @signal_host.SignalHost,
  shaper : @win.WinTextShaper,
) -> Int32 raise {
  let batch = app.poll_dispatch(wait_ms=0)
  app.ack_barrier(sig.process(batch))
  sig.step_report(shaper) |> ignore
  batch.items.length()
}

///|
/// `--ci-smoke`: WARP offscreen logical window renders the real workbench_app twice, then drives
/// Ctrl+C (primary-mod copy) vs Win+C (must NOT copy) through the real Win32 key encoder + ledger.
fn run_ci_smoke() -> Result[String, String] {
  let app = @win.AppContext::new_warp() catch {
    e => return Err("AppContext::new_warp failed: \{@debug.to_string(e)}")
  }
  let result = ci_smoke_body(app)
  app.destroy()
  result
}

///|
fn ci_smoke_body(app : @win.AppContext) -> Result[String, String] {
  if app.primary_mod() != @engine.mod_ctrl {
    return Err("primary_mod must be mod_ctrl on Windows")
  }
  let win = app.test_create_logical_window(1080, 700, 1.0) catch {
    e => return Err("logical window failed: \{@debug.to_string(e)}")
  }
  let wid = win.window_id()
  let shaper = @win.WinTextShaper::for_window(app, win)
  let icons = @win.WinIconPort::for_window(app, win)
  let wb = win_workbench(1080.0, 700.0, host_caps=app.caps(), icon_port=icons) catch {
    e => {
      win.destroy()
      return Err("workbench load failed: \{@debug.to_string(e)}")
    }
  }
  let port = { inner: @win_signal.SignalWinWindow::new(win), clip: "", }
  let sig = @signal_host.SignalHost::new(
    wb.host(),
    port,
    width_pt=1080.0,
    height_pt=700.0,
  )
  let outcome = try {
    guard sig.enable_extended_packets() else {
      return Err("extended packets refused")
    }
    // Frame 1: initial layout of the real workbench.
    let f1 = sig.step_report(shaper).submitted
    guard f1 is Some(Accepted) else {
      return Err("frame 1 not accepted: \{@debug.to_string(f1)}")
    }
    // Frame 2: double-click the editor's first word ("NativeBit") to focus + select it.
    let d = wb.driver()
    let ed_id = d.scene().find_unique_by_key(wb_editor_key)
    guard d.scene().abs_rect(ed_id) is Some(r) else {
      return Err("missing editor rect")
    }
    let ex = r.x + 24.0
    let ey = r.y + 18.0
    let t0 = @win.host_now_ns()
    d.push_pointer(ex, ey, Down, now_ns=t0, seq_id=1U)
    d.push_pointer(ex, ey, Up, now_ns=t0 + 10_000UL, seq_id=1U)
    d.push_pointer(ex, ey, Down, now_ns=t0 + 100_000UL, seq_id=2U)
    d.push_pointer(ex, ey, Up, now_ns=t0 + 110_000UL, seq_id=2U)
    let f2 = sig.step_report(shaper).submitted
    guard f2 is Some(Accepted) else {
      return Err("frame 2 not accepted: \{@debug.to_string(f2)}")
    }
    let selected = wb.editor().buffer().selected_text()
    if selected.length() == 0 {
      return Err("editor double-click selected nothing")
    }
    // Window focus arrives through the real ledger as a 64-bit focus barrier.
    let barrier = app.test_enqueue_focus_barrier(0U, wid)
    if barrier == 0UL {
      return Err("focus barrier not armed")
    }
    ci_pump_step(app, sig, shaper) |> ignore
    // Win+C (mod_meta) must not hit the primary-mod copy path.
    let vk_c : UInt32 = 0x43U
    if !app.test_enqueue_key(wid, vk_c, false, @engine.mod_meta, 0, "") ||
      !app.test_enqueue_key(wid, vk_c, false, @engine.mod_meta, 1, "") {
      return Err("Win+C injection failed")
    }
    let n_meta = ci_pump_step(app, sig, shaper)
    if n_meta == 0 {
      return Err("Win+C produced no dispatch items")
    }
    if port.clip != "" {
      return Err("Win+C must not copy (clipboard='\{port.clip}')")
    }
    // Ctrl+C (primary mod on Windows) copies the selection.
    if !app.test_enqueue_key(wid, vk_c, false, @engine.mod_ctrl, 0, "") ||
      !app.test_enqueue_key(wid, vk_c, false, @engine.mod_ctrl, 1, "") {
      return Err("Ctrl+C injection failed")
    }
    let n_ctrl = ci_pump_step(app, sig, shaper)
    if n_ctrl == 0 {
      return Err("Ctrl+C produced no dispatch items")
    }
    if port.clip != selected {
      return Err("Ctrl+C must copy '\{selected}' (clipboard='\{port.clip}')")
    }
    Ok(
      "WIN_WORKBENCH_CI_SMOKE_PASS warp=\{app.is_warp()} frames=2 copied=\{selected}",
    )
  } catch {
    e => Err("ci-smoke raised: \{@debug.to_string(e)}")
  }
  sig.shutdown() |> ignore
  wb.driver().scene().release_all_shapes(shaper)
  wb.ext().release_icons()
  win.destroy()
  outcome
}

///|
/// The live window's sync state: the titlebar drag rectangles published for an accepted frame's
/// `metrics_gen`, and the titlebar insets the workbench was last told.
priv struct WinLive {
  main : Workbench
  mut main_id : UInt32
  mut accepted : Int32
  mut drag : (UInt32, Array[@nb.Rect])?
  mut bar : (Float, Float)
}

///|
/// Attaches the native window's ports before it shows: the extended capabilities, its icon port
/// and the fused titlebar.
fn WinLive::on_window(
  self : WinLive,
  ctx : @win.AppContext,
  win : @win.NativeWindow,
) -> Unit {
  let wb = self.main
  wb.ext().set_reduced_motion(@win.prefers_reduced_motion())
  wb.ext().set_host_caps(ctx.caps())
  wb.ext().set_icon_port(Some(@win.WinIconPort::for_window(ctx, win)))
  win.set_unified_titlebar(true)
  let (h, left) = win.titlebar_insets()
  wb.set_titlebar(h, left)
  self.bar = (h, left)
}

///|
/// After each step: publish the titlebar drag rectangles for the `metrics_gen` the accepted
/// frame was laid out at.
fn WinLive::after_step(self : WinLive, sig : @signal_host.SignalHost) -> Unit {
  let wb = self.main
  guard wb.mounted() else { return }
  let accepted = sig.stat(0)
  guard accepted != self.accepted else { return }
  self.accepted = accepted
  let gen = sig.accepted_metrics_gen()
  let rects = wb.drag_rects()
  let publish = match self.drag {
    Some((g, r)) => g != gen || r != rects
    None => true
  }
  if publish {
    self.drag = Some((gen, rects))
    sig.set_drag_rects(gen, rects)
  }
}

///|
/// After each turn: the titlebar insets, which move with the DPI and the maximized state.
fn WinLive::on_turn(
  self : WinLive,
  m : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  self.main.ext().set_reduced_motion(@win.prefers_reduced_motion())
  // A window that refused a packet it cannot be made to take stops rendering
  // (`WorkbenchExt::render_aborted`): the run ends with that error.
  if self.main.ext().render_aborted() {
    fail(
      "workbench_win: the main window aborted rendering (a packet it cannot take)",
    )
  }
  guard m.host(self.main_id) is Some(sig) else { return }
  let bar = sig.titlebar_insets()
  if bar != self.bar {
    self.bar = bar
    self.main.set_titlebar(bar.0, bar.1)
  }
}

///|
/// The single-window shell: the Peer 2 and Inspector toggles of the macOS host open nothing here.
fn run_live_window() -> Unit raise {
  let live : WinLive = {
    main: win_workbench(1080.0, 700.0),
    main_id: 0U,
    accepted: -1,
    drag: None,
    bar: (-1.0, -1.0),
  }
  @win_signal.run_signal_windows(
    m => {
      live.main_id = m.open(
        () => live.main.host(),
        title="NativeBit Workbench",
        width=1080,
        height=700,
        primary=true,
        extended_packets=true,
        after_step=sig => live.after_step(sig),
        on_closing=() => live.main.ext().release_icons(),
      )
    },
    on_turn=m => live.on_turn(m),
    on_window=(ctx, win, _) => live.on_window(ctx, win),
  )
}

///|
enum CliMode {
  LiveWindow
  OffscreenSnap(String)
  HeadlessScript(String)
  CiSmoke
  Bench(String, Int32)
  BenchSmoke
}

///|
fn parse_cli_args(args : Array[String]) -> Result[CliMode, String] {
  match args {
    [_, "--bench-live", name] if name is ("W0" | "W1" | "W2" | "W5") =>
      return Ok(Bench(name, 10000))
    [_, "--bench-live", "W1", "--idle-ms", ms] => {
      let idle_ms = @string.parse_int(ms) catch {
        _ => return Err("invalid --idle-ms integer")
      }
      guard idle_ms > 0 else { return Err("--idle-ms must be positive") }
      return Ok(Bench("W1", idle_ms))
    }
    [_, "--bench-smoke"] => return Ok(BenchSmoke)
    _ => ()
  }
  let mut snap_path : String? = None
  let mut script_name : String? = None
  let mut ci_smoke = false
  let mut i = 1
  while i < args.length() {
    let a = args[i]
    if a == "--snap" {
      if snap_path is Some(_) {
        return Err("duplicate --snap flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        snap_path = Some(args[i + 1])
        i = i + 2
      } else {
        snap_path = Some("nativebit_workbench.png")
        i = i + 1
      }
    } else if a == "--script" {
      if script_name is Some(_) {
        return Err("duplicate --script flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        script_name = Some(args[i + 1])
        i = i + 2
      } else {
        return Err("--script requires a script name (e.g. builtin)")
      }
    } else if a == "--ci-smoke" {
      ci_smoke = true
      i = i + 1
    } else {
      return Err("unknown argument: \{a}")
    }
  }
  let mut mode_count = 0
  if snap_path is Some(_) {
    mode_count = mode_count + 1
  }
  if script_name is Some(_) {
    mode_count = mode_count + 1
  }
  if ci_smoke {
    mode_count = mode_count + 1
  }
  if mode_count > 1 {
    return Err("--snap, --script, and --ci-smoke are mutually exclusive")
  }
  match (snap_path, script_name, ci_smoke) {
    (Some(p), _, _) => Ok(OffscreenSnap(p))
    (_, Some(n), _) => Ok(HeadlessScript(n))
    (_, _, true) => Ok(CiSmoke)
    (None, None, false) => Ok(LiveWindow)
  }
}

///|
fn main {
  match parse_cli_args(@env.args()) {
    Err(msg) => {
      println("workbench_win CLI error: \{msg}")
      @env.exit(1)
    }
    Ok(HeadlessScript(name)) =>
      match run_headless_script(name) {
        Ok(summary) => println(summary)
        Err(msg) => {
          println("workbench_win --script error: \{msg}")
          @env.exit(1)
        }
      }
    Ok(Bench(name, idle_ms)) =>
      run_windows_bench(name, smoke=false, idle_ms~) catch {
        err => {
          println("workbench_win \{name} failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(BenchSmoke) => {
      for name in ["W1", "W2", "W5"] {
        run_windows_bench(name, smoke=true) catch {
          err => {
            println(
              "workbench_win --bench-smoke \{name} failed: \{@debug.to_string(err)}",
            )
            @env.exit(1)
          }
        }
      }
      println("WIN_BENCH_SMOKE_PASS")
      @win.host_flush_stdout()
    }
    Ok(CiSmoke) =>
      match run_ci_smoke() {
        Ok(line) => {
          println(line)
          @win.host_flush_stdout()
        }
        Err(msg) => {
          println("workbench_win --ci-smoke FAILED: \{msg}")
          @win.host_flush_stdout()
          @env.exit(1)
        }
      }
    Ok(OffscreenSnap(path)) =>
      run_offscreen_snap(path) catch {
        err => {
          println("workbench_win --snap failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(LiveWindow) =>
      run_live_window() catch {
        err => {
          println("workbench_win failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
  }
}
