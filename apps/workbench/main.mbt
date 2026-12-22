///|
/// macOS executable shell for `apps/workbench_app`: the main window, a second peer in the
/// shared resource domain and the Inspector panel in its own, on `run_signal_windows`. The app,
/// its view and the deterministic `--script` gates live in `apps/workbench_app`.
using @wb_app {
  type Workbench,
  type InspectorPanel,
  wb_menu_cmd_open_file,
  wb_menu_cmd_save_file,
  wb_menu_cmd_close_win,
  run_headless_script,
  utf8_bytes,
}

///|
/// The clear colour of the workbench's dark surface.
let wb_clear_dark : @nb.Color = @nb.Color::rgb(13, 17, 26)

///|
/// Mounts `host`'s bundle when that has not happened yet.
fn wb_mount(host : @runtime_abi.RuntimeHost) -> Unit raise {
  if host.state() is Loaded {
    let rc = host.mount()
    guard rc == 0 else { fail("workbench: mount failed with \{rc}") }
  }
}

///|
/// One frame of `host` at `now_ns`: the staged extended packet goes to `submit_ext` when the
/// frame has a sidecar, the base packet to `submit` otherwise.
fn[T : @engine.TextLayoutPort] wb_frame(
  host : @runtime_abi.RuntimeHost,
  shaper : T,
  now_ns : UInt64,
  width_pt : Float,
  height_pt : Float,
  scale : Float,
  submit~ : (FixedArray[Byte]) -> @engine.SubmitResult,
  submit_ext~ : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  clear_color~ : @nb.Color = wb_clear_dark,
) -> @runtime_abi.FlushOutcome {
  let d = host.driver()
  d.set_frame_time_ns(now_ns)
  host.flush_ext(
    shaper,
    submit=bytes => {
      match d.staged_ext_packet() {
        Some({ sidecar: Some(sidecar), base, .. }) => submit_ext(base, sidecar)
        _ => submit(bytes)
      }
    },
    viewport_w=width_pt,
    viewport_h=height_pt,
    scale~,
    clear_color~,
  )
}

///|
/// `wb_frame` into an offscreen target.
fn[T : @engine.TextLayoutPort] wb_offscreen_frame(
  host : @runtime_abi.RuntimeHost,
  shaper : T,
  target : @macos_host.OffscreenTarget,
  now_ns : UInt64,
  width_pt : Float,
  height_pt : Float,
  scale : Float,
  clear_color~ : @nb.Color = wb_clear_dark,
) -> @runtime_abi.FlushOutcome {
  wb_frame(
    host,
    shaper,
    now_ns,
    width_pt,
    height_pt,
    scale,
    submit=bytes => target.submit_packet(bytes),
    submit_ext=(base, sidecar) => target.submit_packet_ext(base, sidecar),
    clear_color~,
  )
}

///|
/// The submit result of a flush, `None` when nothing was sent.
fn wb_submitted(outcome : @runtime_abi.FlushOutcome) -> @engine.SubmitResult? {
  match outcome {
    Frame(_, r) => r
    Refused(_) => None
  }
}

///|
fn run_offscreen_snap(path : String) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let wb = Workbench::load(
    platform="macos",
    width=1080.0,
    height=700.0,
    host_caps=app.caps(),
    icon_port~,
  )
  wb_mount(wb.host())
  let res = wb_submitted(
    wb_offscreen_frame(
      wb.host(),
      shaper,
      target,
      @macos_host.host_now_ns(),
      1080.0,
      700.0,
      2.0,
    ),
  )
  target.save_png(utf8_bytes(path))
  println(
    "NativeBit workbench --snap: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} caps=\{app.caps()} submit=\{@debug.to_string(res)} png=\{path}",
  )
  wb.ext().release_icons()
  target.destroy()
  app.destroy()
}

///|
fn wb_tri_u8(v : Int32) -> Int32 {
  let m = v & 511
  if m < 256 {
    m
  } else {
    511 - m
  }
}

///|
/// Render an animated straight-alpha BGRA8 plasma + moving glowing orb into `buf` (size >= w*h*4).
/// Outer 6px border is fully transparent with hidden RGB=(255,0,0,0) so `Stretch` visibly proves
/// premultiplied-linear filtering has zero edge bleed!
fn wb_render_surface_plasma_bgra(
  buf : FixedArray[Byte],
  w : Int32,
  h : Int32,
  tick : Int32,
) -> Unit {
  if w <= 0 || h <= 0 || buf.length() < w * h * 4 {
    return
  }
  let cx = w / 2 + (wb_tri_u8(tick * 3) - 128) * w / 360
  let cy = h / 2 + (wb_tri_u8(tick * 5 + 90) - 128) * h / 360
  let rad2 : Int32 = 34 * 34
  let halo2 : Int32 = 54 * 54
  let t2 = tick * 2
  let t3 = tick * 3
  for y = 0; y < h; y = y + 1 {
    let dy = y - cy
    let dy2 = dy * dy
    let row_off = y * w * 4
    let y_edge = y < 6 || y >= h - 6
    for x = 0; x < w; x = x + 1 {
      let off = row_off + x * 4
      if y_edge || x < 6 || x >= w - 6 {
        // Transparent margin with deliberate hidden red RGB to visually verify zero straight-alpha bleed!
        buf[off + 0] = b'\x00'
        buf[off + 1] = b'\x00'
        buf[off + 2] = b'\xFF'
        buf[off + 3] = b'\x00'
        continue
      }
      let dx = x - cx
      let d2 = dx * dx + dy2
      let mut r = wb_tri_u8(x * 2 + y + t3)
      let mut g = wb_tri_u8(x + y * 3 - t2 + 170)
      let mut b = wb_tri_u8(x * 3 - y * 2 + t2 + 340)
      let mut a : Int32 = 235
      if d2 < rad2 {
        // Warm glowing core orb
        r = 255
        g = 240 - d2 * 80 / rad2
        b = 120 + d2 * 100 / rad2
        a = 255
      } else if d2 < halo2 {
        let blend = (halo2 - d2) * 160 / (halo2 - rad2)
        r = (r + blend).clamp(min=0, max=255)
        g = (g + blend / 2).clamp(min=0, max=255)
        b = (b + blend).clamp(min=0, max=255)
        a = 245
      }
      // Subtle grid lines every 32px so 1:1 vs Stretch sharpness is unmistakable
      if (x & 31) == 0 || (y & 31) == 0 {
        r = (r + 48).clamp(min=0, max=255)
        g = (g + 48).clamp(min=0, max=255)
        b = (b + 48).clamp(min=0, max=255)
      }
      buf[off + 0] = b.to_byte()
      buf[off + 1] = g.to_byte()
      buf[off + 2] = r.to_byte()
      buf[off + 3] = a.to_byte()
    }
  }
}

///|
fn wb_cycle_priv_color(tick : Int32) -> @nb.Color {
  let r = 40 + wb_tri_u8(tick * 2) * 180 / 255
  let g = 40 + wb_tri_u8(tick * 2 + 170) * 180 / 255
  let b = 60 + wb_tri_u8(tick * 2 + 340) * 190 / 255
  @nb.Color::rgb(r, g, b)
}

///|
/// The Inspector panel's Inspector snapshot push, at most every 100 ms and only when the main
/// window's token moved: an unchanged token copies nothing.
priv struct LiveInspector {
  id : UInt32
  panel : InspectorPanel
  trace : @signal.InputTrace
  mut revision : UInt64
  mut last_push_ns : UInt64
  mut last_token : (UInt32, Bool)?
  mut pending : Bool
}

///|
/// One window's sync state the host keeps between steps.
priv struct WindowSync {
  mut accepted : Int32
  mut drag : (UInt32, Array[@nb.Rect])?
  mut menu_key : (Bool, Bool, Bool, Bool, Bool, Bool)?
  mut menu_rev : UInt64
  mut bar : (Float, Float)
  mut peer2_gen : Int32
  mut inspector_gen : Int32
}

///|
fn WindowSync::new() -> WindowSync {
  {
    accepted: -1,
    drag: None,
    menu_key: None,
    menu_rev: 1UL,
    bar: (-1.0, -1.0),
    peer2_gen: 0,
    inspector_gen: 0,
  }
}

///|
/// The live demo surfaces: a shared plasma the main window and the second peer show, and a
/// private GPU-filled one, animated every 16 ms while a window plays them.
priv struct DemoSurfaces {
  mut shared : @engine.SurfaceRef
  mut private : @engine.SurfaceRef
  mut inited : Bool
  mut w : Int32
  mut h : Int32
  mut buf : FixedArray[Byte]
  mut tick : Int32
  mut next_ns : UInt64
  mut resize_gen : Int32
  mut destroy_gen : Int32
  mut recreate_gen : Int32
}

///|
priv struct Live {
  main : Workbench
  inspect : @signal_inspector.SignalInspector
  mut surface_port : @macos_host.MacosSurfacePort?
  mut main_id : UInt32
  main_sync : WindowSync
  mut peer2 : (UInt32, Workbench, WindowSync)?
  mut inspector : LiveInspector?
  mut close_main : Bool
  mut close_peer2 : Bool
  surfaces : DemoSurfaces
}

///|
fn Live::new() -> Live raise {
  let main = Workbench::load(
    platform="macos",
    stream_clock=@macos_host.host_now_ns,
  )
  main
  .driver()
  .set_double_click_interval_ns(@macos_host.double_click_interval_ns())
  {
    main,
    inspect: @signal_inspector.SignalInspector::new(main.ext()),
    surface_port: None,
    main_id: 0U,
    main_sync: WindowSync::new(),
    peer2: None,
    inspector: None,
    close_main: false,
    close_peer2: false,
    surfaces: {
      shared: @engine.SurfaceRef::invalid(),
      private: @engine.SurfaceRef::invalid(),
      inited: false,
      w: 320,
      h: 180,
      buf: FixedArray::make(320 * 180 * 4, b'\x00'),
      tick: 0,
      next_ns: 0UL,
      resize_gen: 0,
      destroy_gen: 0,
      recreate_gen: 0,
    },
  }
}

///|
/// The workbench whose host `host` is, the main window's or the second peer's.
fn Live::workbench_of(
  self : Live,
  host : @runtime_abi.RuntimeHost,
) -> Workbench? {
  if physical_equal(host, self.main.host()) {
    return Some(self.main)
  }
  match self.peer2 {
    Some((_, wb, _)) if physical_equal(host, wb.host()) => Some(wb)
    _ => None
  }
}

///|
/// Attaches a native window's ports before it shows: the extended capabilities, its icon port,
/// and for the main window the fused titlebar.
fn Live::on_window(
  self : Live,
  ctx : @macos_host.AppContext,
  win : @macos_host.NativeWindow,
  req : @signal_desktop.WindowRequest,
) -> Unit {
  if self.surface_port is None {
    self.surface_port = Some(@macos_host.MacosSurfacePort::new(ctx))
  }
  guard self.workbench_of(req.host) is Some(wb) else { return }
  wb.ext().set_reduced_motion(@macos_host.prefers_reduced_motion())
  wb.ext().set_host_caps(ctx.caps())
  wb.ext().set_icon_port(Some(@macos_host.MacosIconPort::for_window(ctx, win)))
  if physical_equal(wb, self.main) {
    win.set_unified_titlebar(true)
    let (h, left) = win.titlebar_insets()
    wb.set_titlebar(h, left)
    self.main_sync.bar = (h, left)
  }
}

///|
/// After each step of a workbench window: publish the titlebar drag rectangles for the
/// `metrics_gen` the accepted frame was laid out at, and the menu bar when its checks moved.
fn Live::after_step(
  self : Live,
  wb : Workbench,
  sync : WindowSync,
  sig : @signal_host.SignalHost,
  drag : Bool,
) -> Unit {
  guard wb.mounted() else { return }
  let accepted = sig.stat(0)
  if drag && accepted != sync.accepted {
    sync.accepted = accepted
    let gen = sig.accepted_metrics_gen()
    let rects = wb.drag_rects()
    let publish = match sync.drag {
      Some((g, r)) => g != gen || r != rects
      None => true
    }
    if publish {
      sync.drag = Some((gen, rects))
      sig.set_drag_rects(gen, rects)
    }
  }
  let peer2_open = self.peer2 is Some(_)
  let key = (
    wb.dark(),
    wb.can_undo(),
    wb.can_redo(),
    wb.var_vl_mode(),
    wb.surface_demo_mode(),
    peer2_open,
  )
  if sync.menu_key != Some(key) {
    sync.menu_key = Some(key)
    sync.menu_rev = sync.menu_rev + 1UL
    let bytes = @menu_codec.encode_menu_snapshot(
      wb.menu_bar(sync.menu_rev, peer2_open~),
    ) catch {
      _ => return
    }
    sig.set_menu(bytes, sync.menu_rev) |> ignore
  }
}

///|
/// A file dialog on `wb`'s window, its result shown in the status line.
fn Live::begin_dialog(
  wb : Workbench,
  window_id : UInt32,
  kind : @host.FileDialogKind,
) -> Unit {
  let spec = match kind {
    Save =>
      @host.FileDialogSpec::new(
        title="Save NativeBit Note",
        default_name="nativebit-note.txt",
      )
    _ =>
      @host.FileDialogSpec::new(title="Open File in NativeBit", allowed_extensions=[
        "mbt", "md", "txt",
      ])
  }
  let d = wb.driver()
  let req_id = Ref(0UL)
  match
    d.begin_file_dialog(d.root_scope(), window_id, kind, spec, res => {
      let desc = match res {
        Selected(paths) =>
          "dialog#\{req_id.val} selected (\{paths.length()}): " +
          (if paths.is_empty() { "" } else { paths[0] })
        Cancelled => "dialog#\{req_id.val} cancelled"
        Failed(msg) => "dialog#\{req_id.val} failed: \{msg}"
      }
      wb.show_status(desc)
    }) {
    Ok(id) => req_id.val = id
    Err(msg) => wb.show_status("dialog failed: \{msg}")
  }
}

///|
/// The main window's menu commands: files, close, then the workbench's own.
fn Live::main_menu(self : Live, item : UInt32) -> Unit {
  if item == wb_menu_cmd_close_win {
    self.close_main = true
  } else if item == wb_menu_cmd_open_file {
    Live::begin_dialog(self.main, self.main_id, OpenOne)
  } else if item == wb_menu_cmd_save_file {
    Live::begin_dialog(self.main, self.main_id, Save)
  } else {
    self.main.menu_command(item) |> ignore
  }
}

///|
fn Live::peer2_menu(self : Live, wb : Workbench, item : UInt32) -> Unit {
  if item == wb_menu_cmd_close_win {
    self.close_peer2 = true
  } else {
    wb.menu_command(item) |> ignore
  }
}

///|
fn Live::open_main(
  self : Live,
  m : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  let id = m.open(
    () => self.main.host(),
    title="NativeBit Phase 2 Workbench",
    width=1080,
    height=700,
    primary=true,
    extended_packets=true,
    on_menu_command=(_, item) => self.main_menu(item),
    after_step=sig => self.after_step(self.main, self.main_sync, sig, true),
    on_closing=() => self.main.ext().release_icons(),
  )
  self.main_id = id
  let work = self.main.work()
  let root = self.main.driver().root_scope()
  // Keeps the window turning while the demo plays or an Inspector push waits for its slot.
  work.on_frame(
    root,
    () => self.main.surface_demo_mode() && self.main.surface_playing(),
    () => (),
  )
  |> ignore
  work.on_frame(root, () => self.inspector is Some(insp) && insp.pending, () => {
    ()
  })
  |> ignore
}

///|
fn Live::open_peer2(
  self : Live,
  m : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  guard self.peer2 is None else { return }
  self.ensure_surfaces(false)
  let wb = Workbench::load(
    platform="macos",
    width=860.0,
    height=560.0,
    var_vl=true,
    surface_demo=true,
    surface=self.surfaces.shared,
    dark=self.main.dark(),
    stream_clock=@macos_host.host_now_ns,
  )
  wb
  .driver()
  .set_double_click_interval_ns(@macos_host.double_click_interval_ns())
  let sync = WindowSync::new()
  let opened = Ref(0U)
  self.peer2 = Some((0U, wb, sync))
  errdefer {
    self.peer2 = None
  }
  let id = m.open(
    () => wb.host(),
    title="NativeBit Peer 2 · VarVL + SurfaceQuad",
    width=860,
    height=560,
    extended_packets=true,
    on_menu_command=(_, item) => self.peer2_menu(wb, item),
    after_step=sig => self.after_step(wb, sync, sig, false),
    on_closing=() => wb.ext().release_icons(),
    on_close_done=() => {
      if self.peer2 is Some((pid, _, _)) && pid == opened.val {
        self.peer2 = None
      }
    },
  )
  opened.val = id
  self.peer2 = Some((id, wb, sync))
  wb.set_surface_refs(self.surfaces.shared, self.surfaces.private)
  wb
  .work()
  .on_frame(
    wb.driver().root_scope(),
    () => wb.surface_demo_mode() && wb.surface_playing(),
    () => (),
  )
  |> ignore
}

///|
fn Live::open_inspector(
  self : Live,
  m : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  guard self.inspector is None else { return }
  self.inspect.set_capture(true)
  errdefer self.inspect.set_capture(false)
  let trace = @signal.InputTrace::new(self.main.driver())
  guard trace.attach() else { fail("Input tracing is already active") }
  errdefer trace.detach()
  let snapshot = self.inspect.snapshot()
  let panel = InspectorPanel::load(
    platform="macos",
    width=420.0,
    height=620.0,
    dark=self.main.dark(),
    snapshot~,
    source=self.inspect,
  )
  let opened = Ref(0U)
  let id = m.open(
    () => panel.host(),
    title="NativeBit Inspector",
    width=420,
    height=620,
    role=AuxPanel(self.main_id),
    domain=Isolated,
    on_close_done=() => {
      if self.inspector is Some(insp) && insp.id == opened.val {
        self.inspector = None
        trace.detach()
        self.inspect.set_capture(false)
      }
    },
  )
  opened.val = id
  self.inspector = Some({
    id,
    panel,
    trace,
    revision: trace.revision(),
    last_push_ns: @macos_host.host_now_ns(),
    last_token: Some(self.inspect.token()),
    pending: false,
  })
}

///|
/// The Inspector follows the main window's theme and gets its newest snapshot at most every
/// 100 ms, the token checked first so an unchanged window copies nothing.
fn Live::sync_inspector(self : Live, now_ns : UInt64) -> Unit {
  guard self.inspector is Some(insp) else { return }
  insp.panel.set_dark(self.main.dark())
  let token = self.inspect.token()
  let revision = insp.trace.revision()
  if insp.last_token == Some(token) && insp.revision == revision {
    insp.pending = false
    return
  }
  let throttle_ns : UInt64 = 100_000_000UL
  if insp.last_push_ns != 0UL && now_ns < insp.last_push_ns + throttle_ns {
    insp.pending = true
    return
  }
  if insp.last_token != Some(token) {
    insp.last_token = Some(token)
    insp.panel.show(self.inspect.snapshot())
  }
  if revision != insp.revision {
    insp.revision = revision
    insp.panel.show_trace(insp.trace.events())
  }
  insp.pending = false
  insp.last_push_ns = now_ns
}

///|
/// Creates the demo surfaces once, or again with `force`, at the main window's requested size.
fn Live::ensure_surfaces(self : Live, force : Bool) -> Unit {
  guard self.surface_port is Some(port) else { return }
  let s = self.surfaces
  if !force && s.inited {
    return
  }
  if s.shared.is_valid() {
    port.release(s.shared)
  }
  if s.private.is_valid() {
    port.release(s.private)
  }
  let ((w, h), _, _, _) = self.main.surface_requests()
  s.w = w
  s.h = h
  if s.buf.length() < w * h * 4 {
    s.buf = FixedArray::make(w * h * 4, b'\x00')
  }
  s.shared = port.create(w, h, storage=Shared)
  s.private = port.create(240, 120, storage=Private)
  s.inited = true
  wb_render_surface_plasma_bgra(s.buf, s.w, s.h, s.tick)
  port.upload_bgra8(s.shared, s.buf, s.w, s.h, s.w * 4) |> ignore
  port.gpu_fill_rgba(s.private, wb_cycle_priv_color(s.tick)) |> ignore
  self.main.set_surface_refs(s.shared, s.private)
  if self.peer2 is Some((_, wb, _)) {
    wb.set_surface_refs(s.shared, s.private)
  }
}

///|
/// The demo surfaces' lifecycle while a window shows them: the main window's recreate, destroy
/// and resize requests, and a new plasma and colour every 16 ms while one plays. A destroy
/// keeps the windows' refs, so they draw their placeholder.
fn Live::drive_surfaces(self : Live, now_ns : UInt64) -> Unit {
  guard self.surface_port is Some(port) else { return }
  let peer2 = match self.peer2 {
    Some((_, wb, _)) => Some(wb)
    None => None
  }
  let active = self.main.surface_demo_mode() ||
    (peer2 is Some(wb) && wb.surface_demo_mode())
  if active {
    self.ensure_surfaces(false)
    let s = self.surfaces
    let ((w, h), resize, destroy, recreate) = self.main.surface_requests()
    if recreate != s.recreate_gen {
      s.recreate_gen = recreate
      self.ensure_surfaces(true)
    }
    if destroy != s.destroy_gen {
      s.destroy_gen = destroy
      if s.shared.is_valid() {
        port.release(s.shared)
      }
      if s.private.is_valid() {
        port.release(s.private)
      }
    }
    if resize != s.resize_gen {
      s.resize_gen = resize
      s.w = w
      s.h = h
      if s.buf.length() < w * h * 4 {
        s.buf = FixedArray::make(w * h * 4, b'\x00')
      }
      if port.resize(s.shared, w, h) {
        wb_render_surface_plasma_bgra(s.buf, s.w, s.h, s.tick)
        port.upload_bgra8(s.shared, s.buf, s.w, s.h, s.w * 4) |> ignore
      }
    }
    let playing = (wb : Workbench) => {
      wb.surface_playing() && !wb.driver().is_occluded()
    }
    if (playing(self.main) || (peer2 is Some(wb) && playing(wb))) &&
      now_ns >= s.next_ns {
      s.next_ns = now_ns + 16_000_000UL
      s.tick = s.tick + 1
      if port.is_alive(s.shared) {
        wb_render_surface_plasma_bgra(s.buf, s.w, s.h, s.tick)
        port.upload_bgra8(s.shared, s.buf, s.w, s.h, s.w * 4) |> ignore
      }
      if port.is_alive(s.private) {
        port.gpu_fill_rgba(s.private, wb_cycle_priv_color(s.tick)) |> ignore
      }
    }
  }
  self.main.ext().poll_surfaces(port) |> ignore
  if peer2 is Some(wb) {
    wb.ext().poll_surfaces(port) |> ignore
  }
}

///|
/// After each turn: the window requests of both workbenches (Peer 2, the Inspector, close), the
/// main window's titlebar, the demo surfaces and the Inspector's snapshot.
fn Live::on_turn(
  self : Live,
  m : @signal_desktop.SignalWindowManager,
) -> Unit raise {
  let reduced = @macos_host.prefers_reduced_motion()
  self.main.ext().set_reduced_motion(reduced)
  if self.peer2 is Some((_, peer, _)) {
    peer.ext().set_reduced_motion(reduced)
  }
  // A window that refused a packet it cannot be made to take stops rendering
  // (`WorkbenchExt::render_aborted`): the main window ends the run with that
  // error, Peer 2 is closed alone.
  if self.main.ext().render_aborted() {
    fail(
      "workbench: the main window aborted rendering (a packet it cannot take)",
    )
  }
  if self.peer2 is Some((id, wb, _)) && wb.ext().render_aborted() {
    if m.close(id) {
      println("workbench: Peer 2 aborted rendering and was closed")
    }
  }
  if self.close_main {
    self.close_main = false
    m.close(self.main_id) |> ignore
    return
  }
  let mut toggle_peer2 = false
  let mut toggle_inspector = false
  let watch = (wb : Workbench, sync : WindowSync) => {
    if wb.mounted() {
      let p = wb.peer2_requests()
      if p != sync.peer2_gen {
        sync.peer2_gen = p
        toggle_peer2 = !toggle_peer2
      }
      let i = wb.inspector_requests()
      if i != sync.inspector_gen {
        sync.inspector_gen = i
        toggle_inspector = !toggle_inspector
      }
    }
  }
  watch(self.main, self.main_sync)
  if self.peer2 is Some((_, wb, sync)) {
    watch(wb, sync)
  }
  if self.close_peer2 {
    self.close_peer2 = false
    if self.peer2 is Some((id, _, _)) {
      m.close(id) |> ignore
    }
  }
  if toggle_peer2 {
    match self.peer2 {
      Some((id, _, _)) => m.close(id) |> ignore
      None => self.open_peer2(m)
    }
  }
  if toggle_inspector {
    match self.inspector {
      Some(insp) => m.close(insp.id) |> ignore
      None => self.open_inspector(m)
    }
  }
  if m.host(self.main_id) is Some(sig) {
    let bar = sig.titlebar_insets()
    if bar != self.main_sync.bar {
      self.main_sync.bar = bar
      self.main.set_titlebar(bar.0, bar.1)
    }
  }
  let now_ns = @macos_host.host_now_ns()
  self.drive_surfaces(now_ns)
  self.sync_inspector(now_ns)
}

///|
/// Releases the demo surfaces once every window closed.
fn Live::finish(self : Live) -> Unit {
  guard self.surface_port is Some(port) else { return }
  if self.surfaces.shared.is_valid() {
    port.release(self.surfaces.shared)
  }
  if self.surfaces.private.is_valid() {
    port.release(self.surfaces.private)
  }
}

///|
fn run_live_window() -> Unit raise {
  let live = Live::new()
  @macos_host.run_signal_windows(
    m => live.open_main(m),
    on_turn=m => live.on_turn(m),
    on_window=(ctx, win, req) => live.on_window(ctx, win, req),
  )
  live.finish()
}

///|
enum CliMode {
  LiveWindow
  OffscreenSnap(String)
  HeadlessScript(String)
  LiveBench(String, UInt64?, UInt64)
}

///|
fn parse_cli_args(args : Array[String]) -> Result[CliMode, String] {
  let mut snap_path : String? = None
  let mut script_name : String? = None
  let mut bench_workload : String? = None
  let mut spawn_ns : UInt64? = None
  let mut idle_ms : UInt64 = 10_000UL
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
        snap_path = Some("/tmp/nativebit_workbench.png")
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
    } else if a == "--bench-live" {
      if bench_workload is Some(_) {
        return Err("duplicate --bench-live flag")
      }
      if i + 1 < args.length() && !args[i + 1].has_prefix("--") {
        bench_workload = Some(args[i + 1])
        i = i + 2
      } else {
        return Err("--bench-live requires a workload (W0..W7)")
      }
    } else if a == "--spawn-ns" {
      if i + 1 < args.length() {
        match bench_parse_u64(args[i + 1]) {
          Some(v) => {
            spawn_ns = Some(v)
            i = i + 2
          }
          None => return Err("invalid --spawn-ns integer")
        }
      } else {
        return Err("--spawn-ns requires an integer value")
      }
    } else if a == "--idle-ms" {
      if i + 1 < args.length() {
        match bench_parse_u64(args[i + 1]) {
          Some(v) => {
            idle_ms = v
            i = i + 2
          }
          None => return Err("invalid --idle-ms integer")
        }
      } else {
        return Err("--idle-ms requires an integer value")
      }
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
  if bench_workload is Some(_) {
    mode_count = mode_count + 1
  }
  if mode_count > 1 {
    return Err("--snap, --script, and --bench-live are mutually exclusive")
  }
  match (snap_path, script_name, bench_workload) {
    (Some(p), _, _) => Ok(OffscreenSnap(p))
    (_, Some(n), _) => Ok(HeadlessScript(n))
    (_, _, Some(w)) => Ok(LiveBench(w, spawn_ns, idle_ms))
    (None, None, None) => Ok(LiveWindow)
  }
}

///|
fn main {
  let entry_ns = @macos_host.host_now_ns()
  match parse_cli_args(@env.args()) {
    Err(msg) => {
      println("workbench CLI error: \{msg}")
      @env.exit(1)
    }
    Ok(HeadlessScript(name)) =>
      match run_headless_script(name) {
        Ok(summary) => println(summary)
        Err(msg) => {
          println("workbench --script error: \{msg}")
          @env.exit(1)
        }
      }
    Ok(OffscreenSnap(path)) =>
      run_offscreen_snap(path) catch {
        err => {
          println("workbench --snap failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(LiveBench(workload, spawn_ns, idle_ms)) =>
      run_live_bench(workload, entry_ns, spawn_ns, idle_ms) catch {
        err => {
          println("workbench --bench-live failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
    Ok(LiveWindow) =>
      run_live_window() catch {
        err => {
          println("workbench failed: \{@debug.to_string(err)}")
          @env.exit(1)
        }
      }
  }
}
