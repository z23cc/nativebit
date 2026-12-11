///|
enum DemoMsg {
  SelectCard(Int32)
  ToggleTheme
  ScrollSettled(Float)
  EditSingle(@engine.TextEditState)
  SubmitSingle(String)
  EditMulti(@engine.TextEditState)
  Quit
}

///|
struct DemoState {
  selected : Int32
  clicks : Int32
  dark : Bool
  settled_y : Float
  should_close : Bool
  item_count : Int32
  show_ime_panel : Bool
  single_input : @engine.TextEditState
  multi_input : @engine.TextEditState
  last_submitted : String
}

///|
fn DemoState::initial(
  item_count~ : Int32 = 40,
  show_ime_panel~ : Bool = false,
) -> DemoState {
  {
    selected: 0,
    clicks: 0,
    dark: true,
    settled_y: 0.0,
    should_close: false,
    item_count,
    show_ime_panel,
    single_input: @engine.TextEditState::new(
      text="试试中文拼音输入 🚀",
    ),
    multi_input: @engine.TextEditState::new(
      text="NativeBit 多行编辑器\n支持中文 IME、选区拖拽、Cmd+C/V 与 Tab 切焦",
    ),
    last_submitted: "",
  }
}

///|
fn demo_update(state : DemoState, msg : DemoMsg) -> DemoState {
  match msg {
    SelectCard(idx) => { ..state, selected: idx, clicks: state.clicks + 1, }
    ToggleTheme => { ..state, dark: !state.dark, clicks: state.clicks + 1, }
    ScrollSettled(sy) => { ..state, settled_y: sy, }
    EditSingle(es) => { ..state, single_input: es, }
    SubmitSingle(txt) => { ..state, last_submitted: txt, }
    EditMulti(es) => { ..state, multi_input: es, }
    Quit => { ..state, should_close: true, }
  }
}

///|
fn demo_on_host(sig : @engine.HostSignal) -> DemoMsg? {
  match sig {
    CloseRequested => Some(Quit)
    _ => None
  }
}

///|
fn demo_badge_color(i : Int32) -> @nb.Color {
  match i % 4 {
    0 => @nb.Color::rgb(59, 130, 246)
    1 => @nb.Color::rgb(16, 185, 129)
    2 => @nb.Color::rgb(168, 85, 247)
    _ => @nb.Color::rgb(245, 158, 11)
  }
}

///|
fn demo_card_emoji(i : Int32) -> String {
  match i % 4 {
    0 => "🚀"
    1 => "⚡️"
    2 => "🎨"
    _ => "✨"
  }
}

///|
fn demo_view(state : DemoState) -> @element.Element[DemoMsg] {
  let bg_root = if state.dark {
    @nb.Color::rgb(15, 23, 42)
  } else {
    @nb.Color::rgb(241, 245, 249)
  }
  let bg_header = if state.dark {
    @nb.Color::rgba(30, 41, 59, 235)
  } else {
    @nb.Color::rgba(255, 255, 255, 245)
  }
  let bg_card = if state.dark {
    @nb.Color::rgba(30, 41, 59, 215)
  } else {
    @nb.Color::rgba(255, 255, 255, 240)
  }
  let bg_selected = if state.dark {
    @nb.Color::rgba(37, 99, 235, 230)
  } else {
    @nb.Color::rgba(219, 234, 254, 255)
  }
  let border_c = if state.dark {
    @nb.Color::rgba(148, 163, 184, 55)
  } else {
    @nb.Color::rgba(148, 163, 184, 95)
  }
  let border_sel = if state.dark {
    @nb.Color::rgba(147, 197, 253, 180)
  } else {
    @nb.Color::rgba(59, 130, 246, 200)
  }
  let title_c = if state.dark {
    @nb.Color::rgb(241, 245, 249)
  } else {
    @nb.Color::rgb(15, 23, 42)
  }
  let sub_c = if state.dark {
    @nb.Color::rgb(148, 163, 184)
  } else {
    @nb.Color::rgb(71, 85, 105)
  }
  let shadow_c = if state.dark {
    @nb.Color::rgba(0, 0, 0, 140)
  } else {
    @nb.Color::rgba(15, 23, 42, 42)
  }
  let btn_bg = if state.dark {
    @nb.Color::rgb(59, 130, 246)
  } else {
    @nb.Color::rgb(15, 23, 42)
  }
  let btn_hover = if state.dark {
    @nb.Color::rgb(96, 165, 250)
  } else {
    @nb.Color::rgb(30, 41, 59)
  }
  let btn_active = if state.dark {
    @nb.Color::rgb(37, 99, 235)
  } else {
    @nb.Color::rgb(51, 65, 85)
  }
  let card_hover = if state.dark {
    @nb.Color::rgba(51, 65, 85, 235)
  } else {
    @nb.Color::rgba(226, 232, 240, 250)
  }
  let card_active = if state.dark {
    @nb.Color::rgba(71, 85, 105, 245)
  } else {
    @nb.Color::rgba(203, 213, 225, 255)
  }
  let card_disabled = if state.dark {
    @nb.Color::rgba(30, 41, 59, 130)
  } else {
    @nb.Color::rgba(226, 232, 240, 160)
  }
  let focus_ring = @nb.Color::rgb(56, 189, 248)

  let header = @element.div()
    .key_str("demo-header")
    .row()
    .w(Pct(100.0))
    .h_pt(78.0)
    .flex_shrink(0.0)
    .padding(16.0)
    .gap(16.0)
    .radius(14.0)
    .align_items(Center)
    .justify_content(SpaceBetween)
    .bg(bg_header)
    .border(1.0, border_c)
    .shadow(shadow_c, 12.0, offset_y_pt=6.0)
    .child(
      @element.div()
      .flex_grow(1.0)
      .gap(4.0)
      .child(
        @element.text(
          if state.show_ime_panel {
            "NativeBit P2.2 原生自绘 🚀 Metal + CoreText + 中文 IME"
          } else {
            "NativeBit M1.2 原生自绘 🚀 Metal + CoreText"
          },
          size_pt=20.0,
          color=title_c,
        ),
      )
      .child(
        @element.text(
          if state.last_submitted.length() > 0 {
            "Selected #\{state.selected + 1} · Submitted: \"\{state.last_submitted}\" · Scroll: \{state.settled_y.to_int()}pt"
          } else {
            "Selected #\{state.selected + 1} · Clicks: \{state.clicks} · Scroll: \{state.settled_y.to_int()}pt · Tab 切换焦点环"
          },
          size_pt=12.5,
          color=sub_c,
        ),
      ),
    )
    .child(
      @element.div()
      .key_str("theme-toggle")
      .w_pt(138.0)
      .h_pt(38.0)
      .flex_shrink(0.0)
      .radius(10.0)
      .align_items(Center)
      .justify_content(Center)
      .bg(btn_bg)
      .shadow(shadow_c, 6.0, offset_y_pt=3.0)
      .focusable()
      .active_bg(btn_active)
      .hover_bg(btn_hover)
      .focus_outline(2.0, focus_ring, offset_pt=2.0)
      .on_click(ToggleTheme)
      .child(
        @element.text(
          if state.dark {
            "☀️ 切换浅色"
          } else {
            "🌙 切换深色"
          },
          size_pt=13.5,
          color=@nb.Color::rgb(255, 255, 255),
        ),
      ),
    )

  let cards : Array[@element.Element[DemoMsg]] = []
  for i = 0; i < state.item_count; i = i + 1 {
    let is_sel = i == state.selected
    let is_disabled = i == 2
    let emoji = demo_card_emoji(i)
    let card_title_c = if is_sel && state.dark {
      @nb.Color::rgb(255, 255, 255)
    } else {
      title_c
    }
    let card_sub_c = if is_sel && state.dark {
      @nb.Color::rgb(219, 234, 254)
    } else {
      sub_c
    }
    let card = @element.div()
      .key((i + 1).to_uint64())
      .row()
      .w(Pct(100.0))
      .h_pt(64.0)
      .flex_shrink(0.0)
      .padding(12.0)
      .gap(14.0)
      .radius(12.0)
      .align_items(Center)
      .bg(if is_sel { bg_selected } else { bg_card })
      .border(1.0, if is_sel { border_sel } else { border_c })
      .shadow(shadow_c, 8.0, offset_y_pt=4.0)
      .focusable()
      .disabled(enabled=is_disabled)
      .state(
        @engine.StateMask::disabled(),
        @element.patch().bg(card_disabled).opacity(0.55),
      )
      .active_bg(if is_sel { bg_selected } else { card_active })
      .hover_bg(if is_sel { bg_selected } else { card_hover })
      .focus_outline(2.0, focus_ring, offset_pt=2.0)
      .on_click(SelectCard(i))
      .child(
        @element.div()
        .w_pt(38.0)
        .h_pt(38.0)
        .flex_shrink(0.0)
        .radius(19.0)
        .align_items(Center)
        .justify_content(Center)
        .bg(demo_badge_color(i))
        .child(
          @element.text(
            emoji,
            size_pt=18.0,
            color=@nb.Color::rgb(255, 255, 255),
          ),
        ),
      )
      .child(
        @element.div()
        .flex_grow(1.0)
        .gap(3.0)
        .child(
          @element.text(
            if is_disabled {
              "Card #\{i + 1} · Disabled 禁用门控（无 Hover/Active/Tab/Click）"
            } else if is_sel {
              "Card #\{i + 1} · 已选中 ✓ — NativeBit 零依赖原生渲染"
            } else {
              "Card #\{i + 1} — NativeBit 64B Quad + CoreText 中英混排"
            },
            size_pt=14.5,
            color=card_title_c,
          ),
        )
        .child(
          @element.text(
            "PaintPatch 瞬时 Hover/Active · Tab 非布局焦点环 · 滚轮停止触发 on_scroll_settled",
            size_pt=12.0,
            color=card_sub_c,
          ),
        ),
      )
    cards.push(card)
  }

  let list = @element.div()
    .key_str("card-list")
    .w(Pct(100.0))
    .flex_grow(1.0)
    .padding(4.0)
    .gap(10.0)
    .overflow(Clip)
    .on_scroll_settled(fn(_sx, sy) { ScrollSettled(sy) })
    .children(cards)

  let root = @element.div()
    .key_str("demo-root")
    .w(Pct(100.0))
    .h(Pct(100.0))
    .padding(20.0)
    .gap(16.0)
    .bg(bg_root)
    .child(header)

  if state.show_ime_panel {
    let input_bg = if state.dark {
      @nb.Color::rgba(15, 23, 42, 235)
    } else {
      @nb.Color::rgba(248, 250, 252, 255)
    }
    let ti_overlay : @engine.TextOverlayStyle = if state.dark {
      @engine.TextOverlayStyle::default()
    } else {
      {
        ..@engine.TextOverlayStyle::default(),
        selection_bg: @nb.Color::rgba(59, 130, 246, 80),
        underline_unselected: @nb.Color::rgba(71, 85, 105, 200),
        underline_selected: @nb.Color::rgb(37, 99, 235),
        caret_color: @nb.Color::rgb(15, 23, 42),
      }
    }
    let ime_panel = @element.div()
      .key_str("ime-panel")
      .row()
      .w(Pct(100.0))
      .h_pt(118.0)
      .flex_shrink(0.0)
      .padding(14.0)
      .gap(14.0)
      .radius(14.0)
      .bg(bg_header)
      .border(1.0, border_c)
      .shadow(shadow_c, 10.0, offset_y_pt=5.0)
      .child(
        @element.div()
        .flex_grow(1.0)
        .h(Pct(100.0))
        .gap(8.0)
        .child(
          @element.text(
            "单行输入 · 中文 IME / Return 提交 / Cmd+A/C/X/V",
            size_pt=12.0,
            color=sub_c,
          ),
        )
        .child(
          @element.text_input(
            state.single_input,
            fn(es) { EditSingle(es) },
            size_pt=14.5,
            color=title_c,
            multiline=false,
            overlay_style=ti_overlay,
            on_submit=fn(txt) { SubmitSingle(txt) },
          )
          .key_str("demo-single-input")
          .w(Pct(100.0))
          .h_pt(40.0)
          .padding(10.0)
          .radius(9.0)
          .bg(input_bg)
          .border(1.0, border_c)
          .focus_outline(2.0, focus_ring, offset_pt=2.0),
        )
        .child(
          @element.text(
            if state.last_submitted.length() > 0 {
              "最近提交：\{state.last_submitted}"
            } else {
              "点击输入框或按 Tab 聚焦，切换简体拼音即可实机测试候选取词"
            },
            size_pt=11.5,
            color=sub_c,
          ),
        ),
      )
      .child(
        @element.div()
        .flex_grow(1.0)
        .h(Pct(100.0))
        .gap(8.0)
        .child(
          @element.text(
            "多行编辑 · 自动换行 / 拖拽选区 / Option+方向键按词跳转",
            size_pt=12.0,
            color=sub_c,
          ),
        )
        .child(
          @element.text_input(
            state.multi_input,
            fn(es) { EditMulti(es) },
            size_pt=13.5,
            color=title_c,
            multiline=true,
            overlay_style=ti_overlay,
          )
          .key_str("demo-multi-input")
          .w(Pct(100.0))
          .flex_grow(1.0)
          .padding(8.0)
          .radius(9.0)
          .bg(input_bg)
          .border(1.0, border_c)
          .focus_outline(2.0, focus_ring, offset_pt=2.0),
        ),
      )
    root.child(ime_panel).child(list)
  } else {
    root.child(list)
  }
}

///|
fn demo_app() -> @element.App[DemoState, DemoMsg] {
  { update: demo_update, view: demo_view, on_host: demo_on_host, }
}

///|
fn has_snap_flag() -> Bool {
  let args = @env.args()
  for i = 1; i < args.length(); i = i + 1 {
    if args[i] == "--snap" {
      return true
    }
  }
  false
}

///|
fn run_offscreen_snap() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 1640, 1280)
  let rt = @element.Runtime::new(
    demo_app(),
    DemoState::initial(),
    820.0,
    640.0,
    2.0,
    clear_color=@nb.Color::rgb(15, 23, 42),
  )
  let res = rt.frame([], @macos_host.host_now_ns(), shaper, fn(pkt) {
    target.submit_packet(pkt)
  })
  target.save_png(b"/tmp/nativebit_m1_1_demo.png")
  println(
    "NativeBit M1.1 snap: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} uma=\{app.gpu_is_uma()} submit=\{@debug.to_string(res)} png=/tmp/nativebit_m1_1_demo.png",
  )
  target.destroy()
  app.destroy()
}

///|

///|
struct MacosWindowHostAdapter {
  win : @macos_host.NativeWindow
  mut model_syncs : Int32
  mut geom_syncs : Int32
  mut discards : Int32
}

///|
impl @element.HostOutboundPort for MacosWindowHostAdapter with fn sync_ime_model(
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
  self.model_syncs = self.model_syncs + 1
  self.win.sync_ime_model(
    active, session_id, confirmed_seq, text, sel_start, sel_len, marked_start, marked_len,
  )
}

///|
impl @element.HostOutboundPort for MacosWindowHostAdapter with fn sync_ime_geometry(
  self,
  session_id,
  caret_utf16,
  rect,
  invalidate_coords,
) {
  self.geom_syncs = self.geom_syncs + 1
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @element.HostOutboundPort for MacosWindowHostAdapter with fn discard_ime(
  self,
  session_id,
) {
  self.discards = self.discards + 1
  self.win.discard_ime(session_id)
}

///|
impl @element.HostOutboundPort for MacosWindowHostAdapter with fn set_cursor(
  self,
  cursor,
) {
  let native_c : @macos_host.CursorKind = match cursor {
    Arrow => Arrow
    IBeam => IBeam
    PointingHand => PointingHand
  }
  self.win.set_cursor(native_c)
}

///|
impl @element.HostOutboundPort for MacosWindowHostAdapter with fn set_drag_rects(
  self,
  metrics_gen,
  rects,
) {
  self.win.set_drag_rects(metrics_gen, rects)
}

///|
struct MacosSystemClipboardAdapter {}

///|
impl @element.ClipboardPort for MacosSystemClipboardAdapter with fn get_text(
  _self,
) {
  @macos_host.clipboard_get_text()
}

///|
impl @element.ClipboardPort for MacosSystemClipboardAdapter with fn set_text(
  _self,
  text,
) {
  @macos_host.clipboard_set_text(text)
}

///|
fn run_live_window() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let win = @macos_host.NativeWindow::new(
    app, b"NativeBit P2.2 \xe2\x80\x94 Metal + CoreText + IME Demo", 860, 720,
  )
  win.show()
  let host_adapter : MacosWindowHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip_adapter = MacosSystemClipboardAdapter::{ }
  let (init_w_px, init_h_px, init_scale) = win.metrics()
  let safe_scale : Float = if init_scale > 0.0 { init_scale } else { 1.0 }
  let rt = @element.Runtime::new(
    demo_app(),
    DemoState::initial(show_ime_panel=true),
    Float::from_int(init_w_px) / safe_scale,
    Float::from_int(init_h_px) / safe_scale,
    safe_scale,
    clear_color=@nb.Color::rgb(15, 23, 42),
  )

  let render_step = fn(evs : Array[@engine.HostEvent]) -> Unit raise {
    let mut step_evs = evs
    let mut retries = 0
    while !rt.state().should_close {
      let now_ns = @macos_host.host_now_ns()
      let res = rt.frame_with_host(
        step_evs,
        now_ns,
        shaper,
        host_adapter,
        clip_adapter,
        fn(pkt) { win.submit_packet(pkt) },
      )
      step_evs = []
      match res {
        Some(NeedFull) => {
          let (w_px, h_px, sc) = win.metrics()
          let s : Float = if sc > 0.0 { sc } else { 1.0 }
          rt.apply_need_full_metrics(
            Float::from_int(w_px) / s,
            Float::from_int(h_px) / s,
            s,
          )
          if retries < 2 {
            retries = retries + 1
            continue
          }
          break
        }
        Some(NeedReshape) =>
          if retries < 2 {
            retries = retries + 1
            continue
          } else {
            break
          }
        Some(UnsupportedFeature) => break
        Some(NeedIconRefresh) =>
          if retries < 2 {
            retries = retries + 1
            continue
          } else {
            break
          }
        _ => break
      }
    }
  }

  let mut pending_quit_token : UInt64 = 0UL
  let mut quit_requested = false
  let mut last_display_tick : UInt64 = 0UL
  let mut next_frame_due_ns : UInt64 = 0UL

  let process_batch_events = fn(batch : @macos_host.DispatchBatch) -> Bool {
    let now_ns = @macos_host.host_now_ns()
    let mut had_input = false
    for item in batch.items {
      match item {
        Events(_, evs) => {
          had_input = true
          rt.process_events_with_host(
            evs, now_ns, shaper, host_adapter, clip_adapter,
          )
        }
        Command(AppQuitRequested(tok)) => {
          pending_quit_token = tok
          quit_requested = true
        }
        Command(_) => ()
        AxAction(_, ax_act) =>
          if rt.apply_ax_action_with_host(ax_act, host_adapter) {
            had_input = true
          }
      }
    }
    if batch.max_barrier_serial != 0UL {
      app.ack_barrier(batch.max_barrier_serial)
    }
    had_input
  }

  let on_live_resize = fn() -> Unit {
    try {
      while true {
        let batch = app.poll_dispatch(wait_ms=0)
        let empty = batch.items.is_empty()
        let _ = process_batch_events(batch)
        if empty {
          break
        }
      }
      // Always attempt one resize frame even on an empty ledger so an 8ms Retry timer tick
      // re-presents the pending frame instead of clearing liveResizeDirty!
      if !quit_requested && !rt.state().should_close {
        let _ = rt.poll_surfaces(@macos_host.MacosSurfacePort::new(app))
        render_step([])
      }
    } catch {
      err => println("live resize frame error: \{@debug.to_string(err)}")
    }
  }

  // Initial paint before entering idle-sleeping event loop
  let mut pending_render = false
  let surface_port = @macos_host.MacosSurfacePort::new(app)
  let demo_ax = @macos_host.WindowAxSync::new()
  render_step([])
  while !quit_requested && !rt.state().should_close {
    if rt.poll_surfaces(surface_port) {
      pending_render = true
    }
    let now_pre = @macos_host.host_now_ns()
    if demo_ax.sync(win, rt, now_pre) {
      pending_render = true
    }
    let want_tick = pending_render || rt.needs_tick()
    win.set_frame_demand(want_tick)
    let fps = win.max_fps()
    let frame_ns : UInt64 = 1_000_000_000UL /
      (if fps > 0 { fps } else { 60 }).to_uint64()
    let raw_wait_ms : Int32 = if want_tick {
      if now_pre >= next_frame_due_ns {
        ((frame_ns + 999_999UL) / 1_000_000UL).to_int().clamp(min=4, max=33)
      } else {
        ((next_frame_due_ns - now_pre + 999_999UL) / 1_000_000UL)
        .to_int()
        .clamp(min=1, max=33)
      }
    } else {
      -1
    }
    let wait_ms = demo_ax.next_wait_ms(now_pre, raw_wait_ms)
    let batch = app.poll_dispatch(wait_ms~, on_live_resize~)
    if process_batch_events(batch) {
      pending_render = true
    }
    if quit_requested || rt.state().should_close {
      break
    }
    // Coalesce render demand strictly to this window's per-screen vblank / fallback deadline
    // (multiple input batches between vblanks process & ack immediately without double-submitting).
    if rt.poll_surfaces(surface_port) {
      pending_render = true
    }
    let now_ns = @macos_host.host_now_ns()
    let cur_tick = win.display_tick_serial()
    let vblank_due = if cur_tick > 0UL {
      cur_tick != last_display_tick
    } else {
      now_ns >= next_frame_due_ns
    }
    if (pending_render || rt.needs_tick()) && vblank_due {
      if cur_tick > 0UL {
        last_display_tick = cur_tick
      }
      next_frame_due_ns = now_ns + frame_ns
      pending_render = false
      render_step([])
    }
    if demo_ax.sync(win, rt, @macos_host.host_now_ns()) {
      pending_render = true
    }
  }

  win.set_frame_demand(false)
  let icon_port = @macos_host.MacosIconPort::new(app)
  rt.dispose(shaper, icon_port)
  win.destroy()
  if pending_quit_token != 0UL {
    let _ = app.confirm_quit(pending_quit_token)
  }
  app.destroy()
}

///|
fn main {
  try {
    if has_snap_flag() {
      run_offscreen_snap()
    } else {
      run_live_window()
    }
  } catch {
    err => {
      println("demo failed: \{@debug.to_string(err)}")
      abort("demo execution failed")
    }
  }
}
