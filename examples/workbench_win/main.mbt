///|
/// Windows executable shell for `examples/workbench_app` (`docs/phase4-spec.md` §2.1).
/// All pure state, view, update, and deterministic `--script` gates live in the 4-target
/// package `z23cc/nativebit/examples/workbench_app`; this shell only wires the Win32 host.
using @wb_app {
  type WorkbenchState,
  wb_editor_key,
  workbench_persist_hooks,
  workbench_app,
  compute_safe_drag_rects,
  is_peer2_toggle_key,
  is_inspector_toggle_key,
  utf8_bytes,
  run_headless_script,
  wb_stream_replace_id,
  wb_stream_append_id,
}

///|
struct WorkbenchHostAdapter {
  win : @win_host.NativeWindow
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn sync_ime_model(
  self,
  active,
  session_id,
  confirmed_seq,
  text,
  sel_start,
  sel_len,
  marked_start,
  marked_len,
) {
  self.win.sync_ime_model(
    active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn discard_ime(
  self,
  session_id,
) {
  self.win.discard_ime(session_id)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn set_cursor(
  self,
  cursor,
) {
  self.win.set_cursor(cursor)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
struct WorkbenchSystemClipboard {}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn get_text(_self) {
  @win_host.clipboard_get_text()
}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn set_text(
  _self,
  text,
) {
  @win_host.clipboard_set_text(text)
}

///|
fn configure_runtime(
  rt : @element.Runtime[WorkbenchState, @wb_app.WorkbenchMsg],
  app : @win_host.AppContext,
) -> Unit {
  rt.set_host_caps(app.caps())
  rt.set_shell_caps(app.shell_caps())
  rt.set_primary_mod(app.primary_mod())
  rt.set_double_click_interval_ns(@win_host.double_click_interval_ns())
}

///|
fn run_offscreen_snap(path : String) -> Unit raise {
  let app = @win_host.AppContext::new()
  let shaper = @win_host.WinTextShaper::new(app)
  let icon_port = @win_host.WinIconPort::new(app)
  let target = @win_host.OffscreenTarget::new(app, 2160, 1400)
  let host = @element.NoopHostOutbound::new()
  let clip = @element.NoopClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  configure_runtime(rt, app)
  let res = rt.frame_with_host_ext(
    [],
    @win_host.host_now_ns(),
    shaper,
    icon_port,
    host,
    clip,
    fn(base, sc) { target.submit_packet_ext(base, sc) },
  )
  target.save_png(utf8_bytes(path))
  println(
    "NativeBit workbench_win --snap: d3d11=\{app.d3d11_available()} warp=\{app.is_warp()} caps=\{app.caps()} submit=\{@debug.to_string(res)} png=\{path}",
  )
  rt.release_icons(icon_port)
  target.destroy()
  app.destroy()
}

///|
/// Drain one dispatch batch through `step_window` and acknowledge its barrier outside any OS
/// callback stack. Returns the submit result of the frame (if one was rendered).
fn ci_pump_step(
  app : @win_host.AppContext,
  win : @win_host.NativeWindow,
  rt : @element.Runtime[WorkbenchState, @wb_app.WorkbenchMsg],
  shaper : @win_host.WinTextShaper,
  icons : @win_host.WinIconPort,
  host : WorkbenchHostAdapter,
  clip : @element.MemoryClipboard,
) -> (Int32, @engine.SubmitResult?) raise {
  let batch = app.poll_dispatch(wait_ms=0)
  let demand = @element.step_window(
    rt,
    win.window_id(),
    batch,
    @win_host.host_now_ns(),
    shaper,
    icons,
    host,
    clip,
    fn(_) { () },
    fn(base, sc) { win.submit_packet_ext(base, sc) },
  )
  if demand.max_ack_serial != 0UL {
    app.ack_barrier(demand.max_ack_serial)
  }
  (batch.items.length(), demand.submitted)
}

///|
/// `--ci-smoke`: WARP offscreen logical window renders the real workbench_app twice, then drives
/// Ctrl+C (primary-mod copy) vs Win+C (must NOT copy) through the real Win32 key encoder + ledger.
fn run_ci_smoke() -> Result[String, String] {
  let app = @win_host.AppContext::new_warp() catch {
    e => return Err("AppContext::new_warp failed: \{@debug.to_string(e)}")
  }
  let result = ci_smoke_body(app)
  app.destroy()
  result
}

///|
fn ci_smoke_body(app : @win_host.AppContext) -> Result[String, String] {
  if app.primary_mod() != @engine.mod_ctrl {
    return Err("primary_mod must be mod_ctrl on Windows")
  }
  let win = app.test_create_logical_window(1080, 700, 1.0) catch {
    e => return Err("logical window failed: \{@debug.to_string(e)}")
  }
  let wid = win.window_id()
  let shaper = @win_host.WinTextShaper::for_window(app, win)
  let icons = @win_host.WinIconPort::for_window(app, win)
  let host = { win, }
  let clip = @element.MemoryClipboard::new()
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(
      w_px=1080,
      h_px=700,
      scale=1.0,
      primary_mod=app.primary_mod(),
    ),
    1080.0,
    700.0,
    1.0,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  configure_runtime(rt, app)
  let submit = fn(base, sc) { win.submit_packet_ext(base, sc) }
  let outcome = try {
    // Frame 1: initial layout of the real workbench.
    let f1 = rt.frame_with_host_ext(
      [],
      @win_host.host_now_ns(),
      shaper,
      icons,
      host,
      clip,
      submit,
    )
    guard f1 is Some(Accepted) else {
      return Err("frame 1 not accepted: \{@debug.to_string(f1)}")
    }
    // Frame 2: double-click the editor's first word ("NativeBit") to focus + select it.
    let ed_id = rt.scene().find_unique_by_key(wb_editor_key)
    guard rt.scene().abs_rect(ed_id) is Some(r) else {
      return Err("missing editor rect")
    }
    let ex = r.x + 24.0
    let ey = r.y + 18.0
    let t0 = @win_host.host_now_ns()
    let f2 = rt.frame_with_host_ext(
      [
        Pointer(wid, t0, 1U, Down, Primary, 0U, ex, ey),
        Pointer(wid, t0 + 10_000UL, 1U, Up, Primary, 0U, ex, ey),
        Pointer(wid, t0 + 100_000UL, 2U, Down, Primary, 0U, ex, ey),
        Pointer(wid, t0 + 110_000UL, 2U, Up, Primary, 0U, ex, ey),
      ],
      t0 + 110_000UL,
      shaper,
      icons,
      host,
      clip,
      submit,
    )
    guard f2 is Some(Accepted) else {
      return Err("frame 2 not accepted: \{@debug.to_string(f2)}")
    }
    let selected = rt.state().editor.edit.edit.selected_text()
    if selected.length() == 0 {
      return Err("editor double-click selected nothing")
    }
    // Window focus arrives through the real ledger as a 64-bit focus barrier.
    let barrier = app.test_enqueue_focus_barrier(0U, wid)
    if barrier == 0UL {
      return Err("focus barrier not armed")
    }
    let _ = ci_pump_step(app, win, rt, shaper, icons, host, clip)
    // Win+C (mod_meta) must not hit the primary-mod copy path.
    let vk_c : UInt32 = 0x43U
    if !app.test_enqueue_key(wid, vk_c, false, @engine.mod_meta, 0, "") ||
      !app.test_enqueue_key(wid, vk_c, false, @engine.mod_meta, 1, "") {
      return Err("Win+C injection failed")
    }
    let (n_meta, _) = ci_pump_step(app, win, rt, shaper, icons, host, clip)
    if n_meta == 0 {
      return Err("Win+C produced no dispatch items")
    }
    if clip.text != "" {
      return Err("Win+C must not copy (clipboard='\{clip.text}')")
    }
    // Ctrl+C (primary mod on Windows) copies the selection.
    if !app.test_enqueue_key(wid, vk_c, false, @engine.mod_ctrl, 0, "") ||
      !app.test_enqueue_key(wid, vk_c, false, @engine.mod_ctrl, 1, "") {
      return Err("Ctrl+C injection failed")
    }
    let (n_ctrl, _) = ci_pump_step(app, win, rt, shaper, icons, host, clip)
    if n_ctrl == 0 {
      return Err("Ctrl+C produced no dispatch items")
    }
    if clip.text != selected {
      return Err("Ctrl+C must copy '\{selected}' (clipboard='\{clip.text}')")
    }
    Ok(
      "WIN_WORKBENCH_CI_SMOKE_PASS warp=\{app.is_warp()} frames=2 copied=\{selected}",
    )
  } catch {
    e => Err("ci-smoke raised: \{@debug.to_string(e)}")
  }
  rt.release_icons(icons)
  win.destroy()
  outcome
}

///|
/// Sandwich-read `(consistent, metrics_gen, w_px, h_px, scale, titlebar_h, safe_left)`.
fn read_window_metrics_snapshot(
  win : @win_host.NativeWindow,
) -> (Bool, UInt32, Int32, Int32, Float, Float, Float) {
  for _i = 0; _i < 3; _i = _i + 1 {
    let g0 = win.metrics_gen()
    let (w_px, h_px, sc) = win.metrics()
    let (tb_h, safe_l) = win.titlebar_insets()
    let g1 = win.metrics_gen()
    if g0 == g1 {
      return (
        true,
        g0,
        w_px,
        h_px,
        if sc > 0.0 {
          sc
        } else {
          1.0
        },
        tb_h,
        safe_l,
      )
    }
  }
  let g = win.metrics_gen()
  let (w_px, h_px, sc) = win.metrics()
  let (tb_h, safe_l) = win.titlebar_insets()
  (false, g, w_px, h_px, if sc > 0.0 { sc } else { 1.0 }, tb_h, safe_l)
}

///|
/// Drop events the single-window Windows shell does not support (peer/inspector toggles) and
/// detect `CloseRequested` for the main window.
fn filter_batch(
  batch : @element.DispatchBatch,
  wid : UInt32,
) -> (@element.DispatchBatch, Bool) {
  let mut close = false
  let items : Array[@element.DispatchItem] = []
  for item in batch.items {
    match item {
      Events(w, evs) => {
        let kept : Array[@engine.HostEvent] = []
        for ev in evs {
          if w == wid && ev is Signal(_, _, CloseRequested) {
            close = true
          } else if !is_peer2_toggle_key(ev) && !is_inspector_toggle_key(ev) {
            kept.push(ev)
          }
        }
        if !kept.is_empty() {
          items.push(Events(w, kept))
        }
      }
      other => items.push(other)
    }
  }
  ({ items, max_barrier_serial: batch.max_barrier_serial, }, close)
}

///|
fn run_live_window() -> Unit raise {
  let app = @win_host.AppContext::new()
  let win = @win_host.NativeWindow::new(
    app,
    utf8_bytes("NativeBit Workbench"),
    1080,
    700,
  )
  win.set_unified_titlebar(true)
  win.show()
  let wid = win.window_id()
  let shaper = @win_host.WinTextShaper::for_window(app, win)
  let icons = @win_host.WinIconPort::for_window(app, win)
  let host = { win, }
  let clip = WorkbenchSystemClipboard::{ }
  let ax_sync = @win_host.WindowAxSync::new()
  let (_, _, w_px0, h_px0, sc0, tb0, sl0) = read_window_metrics_snapshot(win)
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(
      w_px=w_px0,
      h_px=h_px0,
      scale=sc0,
      titlebar_h=tb0,
      safe_left=sl0,
      primary_mod=app.primary_mod(),
      unified_titlebar=true,
    ),
    Float::from_int(w_px0) / sc0,
    Float::from_int(h_px0) / sc0,
    sc0,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  configure_runtime(rt, app)
  rt.open_replace_stream(wb_stream_replace_id)
  rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
  rt.set_persist_hooks(workbench_persist_hooks())
  let mut last_dark = rt.state().dark
  rt.set_clear_color(rt.state().theme().bg_surface)
  let mut last_drag : (UInt32, Array[@nb.Rect])? = None
  let mut pending_render = true
  let mut quit = false
  let mut wait_ms = 0
  while !quit && !rt.state().should_close {
    let raw = app.poll_dispatch(wait_ms~)
    let (batch, close) = filter_batch(raw, wid)
    if close {
      quit = true
    }
    let (consistent, frame_gen, w_px, h_px, sc, tb_h, safe_l) = read_window_metrics_snapshot(
      win,
    )
    let st = rt.state()
    if st.w_px != w_px ||
      st.h_px != h_px ||
      st.scale != sc ||
      st.titlebar_h != tb_h ||
      st.safe_left != safe_l {
      let _ = rt.set_viewport(
        Float::from_int(w_px) / sc,
        Float::from_int(h_px) / sc,
        sc,
      )
      rt.dispatch_msg(SetWinMetrics(w_px, h_px, sc, tb_h, safe_l))
      pending_render = true
    }
    let mut quit_token = 0UL
    let demand = @element.step_window(
      rt,
      wid,
      batch,
      @win_host.host_now_ns(),
      shaper,
      icons,
      host,
      clip,
      fn(cmd) {
        match cmd {
          AppQuitRequested(tok) => quit_token = tok
          DialogCompleted(req_id, res) => {
            let desc = match res {
              Selected(paths) =>
                "dialog#\{req_id} selected (\{paths.length()}): " +
                (if paths.is_empty() { "" } else { paths[0] })
              Cancelled => "dialog#\{req_id} cancelled"
              Failed(msg) => "dialog#\{req_id} failed: \{msg}"
            }
            rt.dispatch_msg(DialogStatusUpdated(desc))
          }
          _ => ()
        }
      },
      fn(base, sc) { win.submit_packet_ext(base, sc) },
      render_due=!rt.is_occluded(),
    )
    if demand.max_ack_serial != 0UL {
      app.ack_barrier(demand.max_ack_serial)
    }
    if quit_token != 0UL {
      let _ = app.confirm_quit(quit_token)
      quit = true
    }
    if pending_render && demand.submitted is None && !rt.is_occluded() {
      let _ = rt.frame_with_host_ext(
        [],
        @win_host.host_now_ns(),
        shaper,
        icons,
        host,
        clip,
        fn(base, sc) { win.submit_packet_ext(base, sc) },
      )
    }
    pending_render = false
    if rt.state().dark != last_dark {
      last_dark = rt.state().dark
      rt.set_clear_color(rt.state().theme().bg_surface)
      pending_render = true
    }
    if consistent {
      let rects = compute_safe_drag_rects(rt.scene(), rt.state())
      let should_pub = match last_drag {
        Some((g, r)) => g != frame_gen || r != rects
        None => true
      }
      if should_pub {
        last_drag = Some((frame_gen, rects))
        win.set_drag_rects(frame_gen, rects)
      }
    }
    let now_ns = @win_host.host_now_ns()
    if ax_sync.sync(win, rt, now_ns) {
      pending_render = true
    }
    let tick = pending_render || (demand.needs_frame && !rt.is_occluded())
    win.set_frame_demand(tick)
    wait_ms = ax_sync.next_wait_ms(now_ns, if tick { 0 } else { 1000 })
  }
  win.set_frame_demand(false)
  rt.release_icons(icons)
  win.destroy()
  app.destroy()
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
      @win_host.host_flush_stdout()
    }
    Ok(CiSmoke) =>
      match run_ci_smoke() {
        Ok(line) => {
          println(line)
          @win_host.host_flush_stdout()
        }
        Err(msg) => {
          println("workbench_win --ci-smoke FAILED: \{msg}")
          @win_host.host_flush_stdout()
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
