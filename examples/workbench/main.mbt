///|
/// macOS executable shell for `examples/workbench_app` (`docs/phase4-spec.md` §2.1).
/// All pure state, view, update, and 13 deterministic `--script` gates live in the
/// 4-target package `z23cc/nativebit/examples/workbench_app`.
using @wb_app {
  type WorkbenchMsg,
  type WorkbenchState,
  wb_vl_key,
  wb_var_vl_key,
  wb_search_key,
  wb_editor_key,
  wb_stream_replace_id,
  wb_stream_append_id,
  wb_row_h_pt,
  wb_cmd_undo,
  wb_cmd_redo,
  wb_menu_cmd_undo,
  wb_menu_cmd_cut,
  wb_menu_cmd_copy,
  wb_menu_cmd_paste,
  wb_menu_cmd_select_all,
  wb_menu_cmd_redo,
  wb_menu_cmd_open_file,
  wb_menu_cmd_save_file,
  wb_menu_cmd_close_win,
  wb_menu_cmd_toggle_peer2,
  wb_native_menu_bar,
  wb_context_menu_snapshot,
  wb_is_editor_focused,
  wb_can_undo_focused,
  wb_can_redo_focused,
  workbench_persist_hooks,
  workbench_app,
  compute_safe_drag_rects,
  wb_event_window_id,
  is_peer2_toggle_key,
  is_inspector_toggle_key,
  utf8_bytes,
  run_headless_script,
  rec_last_ime_session,
}

///|
struct WorkbenchHostAdapter {
  win : @macos_host.NativeWindow
  mut model_syncs : Int32
  mut geom_syncs : Int32
  mut discards : Int32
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
  self.model_syncs = self.model_syncs + 1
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
  self.geom_syncs = self.geom_syncs + 1
  self.win.sync_ime_geometry(session_id, caret_utf16, rect, invalidate_coords~)
}

///|
impl @element.HostOutboundPort for WorkbenchHostAdapter with fn discard_ime(
  self,
  session_id,
) {
  self.discards = self.discards + 1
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
  @macos_host.clipboard_get_text()
}

///|
impl @element.ClipboardPort for WorkbenchSystemClipboard with fn set_text(
  _self,
  text,
) {
  @macos_host.clipboard_set_text(text)
}

///|
fn run_offscreen_snap(path : String) -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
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
  rt.set_host_caps(app.caps())
  let res = rt.frame_with_host_ext(
    [],
    @macos_host.host_now_ns(),
    shaper,
    icon_port,
    host,
    clip,
    fn(base, sc) { target.submit_packet_ext(base, sc) },
  )
  target.save_png(utf8_bytes(path))
  println(
    "NativeBit workbench --snap: arc=\{@macos_host.host_arc_enabled()} metal=\{app.metal_available()} caps=\{app.caps()} submit=\{@debug.to_string(res)} png=\{path}",
  )
  rt.release_icons(icon_port)
  target.destroy()
  app.destroy()
}

///|
/// Sandwich-read `(consistent, metrics_gen, w_px, h_px, scale, titlebar_h, safe_left)`.
fn read_window_metrics_snapshot(
  win : @macos_host.NativeWindow,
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
priv struct LiveInspectorState {
  win : @macos_host.NativeWindow
  win_id : UInt32
  shaper : @macos_host.MacosTextShaper
  icon_port : @macos_host.MacosIconPort
  rt : @element.Runtime[@base.InspectorPanelModel, @base.InspectorPanelEvent]
  snap_ref : Ref[@engine.InspectorSnapshot?]
  theme_dark_ref : Ref[Bool]
  dim_ref : Ref[(Float, Float)]
  mut last_push_ns : UInt64
  mut last_pushed_snap : @engine.InspectorSnapshot?
  mut last_pushed_token : (UInt32, Bool)?
  mut pending_snap_push : Bool
  mut next_push_due_ns : UInt64
  ax_sync : @macos_host.WindowAxSync
}

///|
/// Second live `Peer` window hosting variable-height stream + live `SurfaceQuad` Metal canvas
/// under the single foreground `AppContext` coordinator (`docs/phase3-spec.md` §4.3.1).
priv struct LiveSecondPeerState {
  win : @macos_host.NativeWindow
  win_id : UInt32
  rt : @element.Runtime[WorkbenchState, WorkbenchMsg]
  host_adapter : WorkbenchHostAdapter
  ax_sync : @macos_host.WindowAxSync
}

///|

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
fn run_live_window() -> Unit raise {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let win = @macos_host.NativeWindow::new(
    app, b"NativeBit Phase 2 Workbench", 1080, 700,
  )
  let main_win_id = win.window_id()
  win.set_unified_titlebar(true)
  win.show()
  let host_adapter : WorkbenchHostAdapter = {
    win,
    model_syncs: 0,
    geom_syncs: 0,
    discards: 0,
  }
  let clip_adapter = WorkbenchSystemClipboard::{ }
  let (_, _, init_w_px, init_h_px, init_sc, init_tb_h, init_safe_l) = read_window_metrics_snapshot(
    win,
  )
  let rt = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(
      w_px=init_w_px,
      h_px=init_h_px,
      scale=init_sc,
      titlebar_h=init_tb_h,
      safe_left=init_safe_l,
      unified_titlebar=true,
    ),
    Float::from_int(init_w_px) / init_sc,
    Float::from_int(init_h_px) / init_sc,
    init_sc,
    clear_color=@nb.Color::rgb(13, 17, 26),
  )
  rt.set_host_caps(app.caps())
  rt.open_replace_stream(wb_stream_replace_id)
  rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
  rt.set_persist_hooks(workbench_persist_hooks())

  let mut inspector : LiveInspectorState? = None
  let mut peer2 : LiveSecondPeerState? = None
  let insp_noop_host = @element.NoopHostOutbound::new()
  let insp_noop_clip = @element.NoopClipboard::new()

  let close_peer2 = fn() -> Unit {
    match peer2 {
      Some(p2) => {
        p2.win.set_frame_demand(false)
        p2.rt.dispose(shaper, icon_port)
        p2.win.destroy()
        peer2 = None
      }
      None => ()
    }
  }

  let close_inspector = fn() -> Unit {
    match inspector {
      Some(insp) => {
        rt.set_inspector_capture(false)
        insp.win.set_frame_demand(false)
        insp.rt.dispose(insp.shaper, insp.icon_port)
        insp.win.destroy()
        inspector = None
      }
      None => ()
    }
  }

  let open_inspector = fn() -> Unit raise {
    if inspector is Some(_) {
      return
    }
    let pwin = @macos_host.NativeWindow::new_inspector_panel(
      app, b"NativeBit Inspector", 420, 620,
    )
    pwin.show()
    let p_shaper = @macos_host.MacosTextShaper::for_window(app, pwin)
    let p_icon_port = @macos_host.MacosIconPort::for_window(app, pwin)
    let (pw_px, ph_px, p_sc0) = pwin.metrics()
    let p_sc : Float = if p_sc0 > 0.0 { p_sc0 } else { 1.0 }
    let pw_pt : Float = if pw_px > 0 {
      Float::from_int(pw_px) / p_sc
    } else {
      420.0
    }
    let ph_pt : Float = if ph_px > 0 {
      Float::from_int(ph_px) / p_sc
    } else {
      620.0
    }
    rt.set_inspector_capture(true)
    let init_snap = rt.capture_inspector_snapshot()
    let snap_ref : Ref[@engine.InspectorSnapshot?] = { val: init_snap, }
    let theme_dark_ref : Ref[Bool] = { val: rt.state().dark, }
    let dim_ref : Ref[(Float, Float)] = { val: (pw_pt, ph_pt), }
    let p_app : @element.App[
      @base.InspectorPanelModel,
      @base.InspectorPanelEvent,
    ] = {
      update: fn(m, ev) { @base.inspector_panel_update(m, ev, snap_ref.val) },
      view: fn(m) {
        let th = if theme_dark_ref.val {
          @base.Theme::dark()
        } else {
          @base.Theme::light()
        }
        let (w_pt, h_pt) = dim_ref.val
        @base.inspector_panel_view(
          m,
          snap_ref.val,
          fn(ev) { ev },
          th,
          width_pt=w_pt,
          height_pt=h_pt,
        )
      },
      on_host: fn(_) { None },
    }
    let p_rt = @element.Runtime::new(
      p_app,
      @base.InspectorPanelModel::new(),
      pw_pt,
      ph_pt,
      p_sc,
      clear_color=rt.state().theme().bg_surface,
    )
    p_rt.set_host_caps(app.caps())
    inspector = Some({
      win: pwin,
      win_id: pwin.window_id(),
      shaper: p_shaper,
      icon_port: p_icon_port,
      rt: p_rt,
      snap_ref,
      theme_dark_ref,
      dim_ref,
      last_push_ns: @macos_host.host_now_ns(),
      last_pushed_snap: init_snap,
      last_pushed_token: Some(rt.inspector_snapshot_token()),
      pending_snap_push: false,
      next_push_due_ns: 0UL,
      ax_sync: @macos_host.WindowAxSync::new(),
    })
  }

  let mut last_published_drag : (UInt32, Array[@nb.Rect])? = None
  let mut last_dark = true
  let mut menu_synced_dark = true
  let mut menu_synced_undo = false
  let mut menu_synced_redo = false
  let mut menu_synced_var_vl = false
  let mut menu_synced_surface_demo = false
  let mut menu_synced_peer2_open = false
  let mut menu_rev : UInt64 = 1UL
  let mut ctx_menu_rev : UInt64 = 1000UL
  let mut deferred_dialog_kind : @element.FileDialogKind? = None
  rt.set_double_click_interval_ns(@macos_host.double_click_interval_ns())
  let _ = win.set_menu(
    wb_native_menu_bar(
      menu_rev,
      menu_synced_dark,
      can_undo=menu_synced_undo,
      can_redo=menu_synced_redo,
      var_vl_mode=menu_synced_var_vl,
      surface_demo_mode=menu_synced_surface_demo,
    ),
  )
  let mut last_jump_gen = 0
  let mut last_var_jump_gen = 0
  let mut last_cancel_gen = 0
  let mut last_epoch_gen = 0
  let mut sim_epoch = 1UL
  let mut sim_replace_seq = 0UL
  let mut sim_append_seq = 0UL
  let mut next_emit_ns = 0UL

  let sync_insets_before_frame = fn(
    w_px : Int32,
    h_px : Int32,
    sc : Float,
    tb_h : Float,
    safe_l : Float,
  ) -> Unit {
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
    }
  }

  let apply_metrics_on_need_full = fn() -> UInt32 {
    let (_, g, w_px, h_px, sc, tb_h, safe_l) = read_window_metrics_snapshot(win)
    rt.apply_need_full_metrics(
      Float::from_int(w_px) / sc,
      Float::from_int(h_px) / sc,
      sc,
    )
    rt.dispatch_msg(SetWinMetrics(w_px, h_px, sc, tb_h, safe_l))
    g
  }

  let render_step = fn(evs : Array[@engine.HostEvent]) -> Unit raise {
    let mut step_evs = evs
    let mut retries = 0
    while !rt.state().should_close {
      let now_ns = @macos_host.host_now_ns()
      // Time-driven background stream simulator (paused when streams_on==false or window occluded)
      if rt.state().streams_on && !rt.is_occluded() {
        let interval_ns : UInt64 = 16_000_000UL
        if next_emit_ns == 0UL {
          next_emit_ns = now_ns
        }
        if now_ns >= next_emit_ns {
          let elapsed = now_ns - next_emit_ns
          let raw_batches = elapsed / interval_ns + 1UL
          let batches = if raw_batches > 4UL { 4UL } else { raw_batches }
          next_emit_ns = now_ns + interval_ns
          for _b = 0UL; _b < batches; _b = _b + 1UL {
            // Burst 50 Replace ticks per batch (49 stale dropped by StreamGate!)
            for _r = 0; _r < 50; _r = _r + 1 {
              sim_replace_seq = sim_replace_seq + 1UL
              let _ = rt.post_stream_replace(
                wb_stream_replace_id,
                sim_epoch,
                sim_replace_seq,
                ReplaceDiag("e\{sim_epoch} seq=\{sim_replace_seq}"),
              )
            }
            // Append 4 tokens per batch
            for _a = 0; _a < 4; _a = _a + 1 {
              let _ = rt.post_stream_append(
                wb_stream_append_id,
                sim_epoch,
                sim_append_seq,
                "[\{sim_epoch}:\{sim_append_seq}] ",
              )
              sim_append_seq = sim_append_seq + 1UL
            }
          }
        }
      } else {
        next_emit_ns = 0UL
      }

      // Sandwich-read metrics_gen + insets BEFORE frame_with_host so drag_rects carry the exact pre-layout gen
      let (
        snap_consistent,
        frame_gen,
        cur_w_px,
        cur_h_px,
        cur_sc,
        cur_tb_h,
        cur_safe_l,
      ) = read_window_metrics_snapshot(win)
      sync_insets_before_frame(cur_w_px, cur_h_px, cur_sc, cur_tb_h, cur_safe_l)

      let res = rt.frame_with_host_ext(
        step_evs,
        now_ns,
        shaper,
        icon_port,
        host_adapter,
        clip_adapter,
        fn(base, sc) { win.submit_packet_ext(base, sc) },
      )
      step_evs = []

      // Process pure State-side jump / cancel / epoch / theme clear_color updates cleanly after frame
      let st_after = rt.state()
      if st_after.dark != last_dark {
        last_dark = st_after.dark
        rt.set_clear_color(st_after.theme().bg_surface)
      }
      if st_after.jump_req_gen != last_jump_gen {
        last_jump_gen = st_after.jump_req_gen
        rt.request_scroll(
          wb_vl_key,
          0.0,
          st_after.jump_req_row.to_double() * wb_row_h_pt,
        )
      }
      if st_after.var_vl_jump_gen != last_var_jump_gen {
        last_var_jump_gen = st_after.var_vl_jump_gen
        rt.request_scroll(wb_var_vl_key, 0.0, st_after.var_vl_jump_y)
      }
      if st_after.cancel_req_gen != last_cancel_gen {
        last_cancel_gen = st_after.cancel_req_gen
        rt.cancel_stream(wb_stream_append_id, sim_epoch)
        rt.cancel_stream(wb_stream_replace_id, sim_epoch)
        sim_epoch = sim_epoch + 1UL
        sim_replace_seq = 0UL
        sim_append_seq = 0UL
      }
      if st_after.new_epoch_req_gen != last_epoch_gen {
        last_epoch_gen = st_after.new_epoch_req_gen
        sim_epoch = sim_epoch + 1UL
        sim_replace_seq = 0UL
        sim_append_seq = 0UL
      }

      match res {
        Some(Accepted) => {
          // Publish versioned drag_rects STRICTLY after Accepted using pre-frame `frame_gen`
          // (skip publish if sandwich read observed an in-flight metricsGen transition).
          if snap_consistent {
            let rects = compute_safe_drag_rects(rt.scene(), rt.state())
            let should_pub = match last_published_drag {
              Some((pg, pr)) => pg != frame_gen || pr != rects
              None => true
            }
            if should_pub {
              last_published_drag = Some((frame_gen, rects))
              win.set_drag_rects(frame_gen, rects)
            }
          }
          break
        }
        Some(NeedFull) => {
          let _ = apply_metrics_on_need_full()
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

  let render_inspector_step = fn(
    insp_evs : Array[@engine.HostEvent],
  ) -> Unit raise {
    match inspector {
      None => ()
      Some(insp) => {
        let now_ns = @macos_host.host_now_ns()
        // Account for visibility signals arriving in this batch before the occlusion guard.
        let mut will_be_occluded = insp.rt.is_occluded()
        for ev in insp_evs {
          match ev {
            Signal(_, _, WindowOccluded) => will_be_occluded = true
            Signal(_, _, WindowExposed) => will_be_occluded = false
            _ => ()
          }
        }
        // Sync theme and <= 10Hz Eq-deduped Accepted snapshot using an O(1) token check so we
        // never deep-copy snapshot arrays before the throttle window expires.
        if !will_be_occluded {
          let mut need_refresh = false
          if insp.theme_dark_ref.val != rt.state().dark {
            insp.theme_dark_ref.val = rt.state().dark
            insp.rt.set_clear_color(rt.state().theme().bg_surface)
            need_refresh = true
          }
          let throttle_ns : UInt64 = 100_000_000UL
          let cur_tok = rt.inspector_snapshot_token()
          let tok_changed = match insp.last_pushed_token {
            Some(prev) => prev != cur_tok
            None => true
          }
          if tok_changed {
            if insp.last_push_ns == 0UL ||
              now_ns >= insp.last_push_ns + throttle_ns {
              let cur_snap = rt.capture_inspector_snapshot()
              insp.last_pushed_token = Some(cur_tok)
              insp.pending_snap_push = false
              insp.next_push_due_ns = 0UL
              if cur_snap != insp.last_pushed_snap {
                insp.last_pushed_snap = cur_snap
                insp.snap_ref.val = cur_snap
                insp.last_push_ns = now_ns
                need_refresh = true
              }
            } else {
              insp.pending_snap_push = true
              insp.next_push_due_ns = insp.last_push_ns + throttle_ns
            }
          } else {
            insp.pending_snap_push = false
            insp.next_push_due_ns = 0UL
          }
          if need_refresh {
            insp.rt.dispatch_msg(SelectTab(insp.rt.state().active_tab))
          }
        }
        // Sync Inspector viewport metrics before frame.
        let (pw_px, ph_px, p_sc0) = insp.win.metrics()
        let p_sc : Float = if p_sc0 > 0.0 { p_sc0 } else { 1.0 }
        if pw_px > 0 && ph_px > 0 {
          let pw_pt = Float::from_int(pw_px) / p_sc
          let ph_pt = Float::from_int(ph_px) / p_sc
          let (old_w, old_h) = insp.dim_ref.val
          if old_w != pw_pt || old_h != ph_pt {
            insp.dim_ref.val = (pw_pt, ph_pt)
            let _ = insp.rt.set_viewport(pw_pt, ph_pt, p_sc)
            insp.rt.dispatch_msg(SelectTab(insp.rt.state().active_tab))
          }
        }
        let mut step_evs = insp_evs
        let mut retries = 0
        while retries <= 2 {
          let r = insp.rt.frame_with_host_ext(
            step_evs,
            @macos_host.host_now_ns(),
            insp.shaper,
            insp.icon_port,
            insp_noop_host,
            insp_noop_clip,
            fn(base, sc) { insp.win.submit_packet_ext(base, sc) },
          )
          step_evs = []
          match r {
            Some(NeedFull) => {
              let (nw, nh, nsc0) = insp.win.metrics()
              let nsc : Float = if nsc0 > 0.0 { nsc0 } else { 1.0 }
              if nw > 0 && nh > 0 {
                let nw_pt = Float::from_int(nw) / nsc
                let nh_pt = Float::from_int(nh) / nsc
                insp.dim_ref.val = (nw_pt, nh_pt)
                insp.rt.apply_need_full_metrics(nw_pt, nh_pt, nsc)
                insp.rt.dispatch_msg(SelectTab(insp.rt.state().active_tab))
              }
              retries = retries + 1
            }
            Some(NeedReshape) => retries = retries + 1
            _ => break
          }
        }
      }
    }
  }

  let mut pending_quit_token : UInt64 = 0UL
  let mut quit_requested = false
  let mut deferred_toggle_inspector = false
  let mut deferred_close_inspector = false
  let mut deferred_toggle_peer2 = false
  let mut deferred_close_peer2 = false
  let mut main_last_display_tick : UInt64 = 0UL
  let mut main_next_due_ns : UInt64 = 0UL
  let mut peer2_last_display_tick : UInt64 = 0UL
  let mut peer2_next_due_ns : UInt64 = 0UL
  let mut insp_last_display_tick : UInt64 = 0UL
  let mut insp_next_due_ns : UInt64 = 0UL

  let render_peer2_step = fn(p2_evs : Array[@engine.HostEvent]) -> Unit raise {
    match peer2 {
      None => ()
      Some(p2) => {
        let (pw_px, ph_px, p_sc0) = p2.win.metrics()
        let p_sc : Float = if p_sc0 > 0.0 { p_sc0 } else { 1.0 }
        if pw_px > 0 && ph_px > 0 {
          let pw_pt = Float::from_int(pw_px) / p_sc
          let ph_pt = Float::from_int(ph_px) / p_sc
          let st2 = p2.rt.state()
          if st2.w_px != pw_px || st2.h_px != ph_px || st2.scale != p_sc {
            p2.rt.dispatch_msg(SetViewportOnly(pw_px, ph_px, p_sc))
            let _ = p2.rt.set_viewport(pw_pt, ph_pt, p_sc)
          }
        }
        let mut step_evs = p2_evs
        let mut retries = 0
        while retries <= 2 {
          let res = p2.rt.frame_with_host_ext(
            step_evs,
            @macos_host.host_now_ns(),
            shaper,
            icon_port,
            p2.host_adapter,
            clip_adapter,
            fn(base, sidecar) { p2.win.submit_packet_ext(base, sidecar) },
          )
          step_evs = []
          match res {
            Some(Accepted) => break
            Some(NeedFull) | Some(NeedReshape) | Some(NeedIconRefresh) =>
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
    }
  }

  // Ingest one ordered DispatchBatch strictly in arrival order (zero rendering inside!).
  // When `defer_window_ops` is true (live-resize trampoline), Inspector/Peer2 open/close is deferred
  // to the outer loop so no window is ever created or destroyed while g_nb_in_live_resize_tick == YES.
  let process_batch_events = fn(
    batch : @element.DispatchBatch,
    defer_window_ops : Bool,
  ) -> (Bool, Bool, Bool) {
    let now_ns = @macos_host.host_now_ns()
    let mut main_had_input = false
    let mut peer2_had_input = false
    let mut insp_had_input = false
    for item in batch.items {
      match item {
        Command(AppQuitRequested(tok)) => {
          pending_quit_token = tok
          quit_requested = true
        }
        Command(MenuCommand(cw_id, _rev, item_id)) =>
          if item_id == wb_menu_cmd_toggle_peer2 {
            deferred_toggle_peer2 = !deferred_toggle_peer2
            main_had_input = true
          } else if peer2 is Some(p2) && cw_id == p2.win_id {
            peer2_had_input = true
            if item_id == wb_menu_cmd_close_win {
              deferred_close_peer2 = true
            } else if item_id == wb_menu_cmd_undo {
              if wb_is_editor_focused(p2.rt) {
                p2.rt.dispatch_msg(RunCommand(wb_cmd_undo))
              }
            } else if item_id == wb_menu_cmd_redo {
              if wb_is_editor_focused(p2.rt) {
                p2.rt.dispatch_msg(RunCommand(wb_cmd_redo))
              }
            } else if item_id == wb_menu_cmd_cut {
              let _ = p2.rt.apply_standard_edit(
                Cut,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id == wb_menu_cmd_copy {
              let _ = p2.rt.apply_standard_edit(
                Copy,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id == wb_menu_cmd_paste {
              let _ = p2.rt.apply_standard_edit(
                Paste,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id == wb_menu_cmd_select_all {
              let _ = p2.rt.apply_standard_edit(
                SelectAll,
                p2.host_adapter,
                clip_adapter,
              )
            } else if item_id >= 100U && item_id < 200U {
              p2.rt.dispatch_msg(RunCommand(item_id))
            }
          } else if cw_id == main_win_id || cw_id == 0U {
            main_had_input = true
            if item_id == wb_menu_cmd_close_win {
              rt.dispatch_msg(Quit)
            } else if item_id == wb_menu_cmd_open_file {
              deferred_dialog_kind = Some(OpenOne)
            } else if item_id == wb_menu_cmd_save_file {
              deferred_dialog_kind = Some(Save)
            } else if item_id == wb_menu_cmd_undo {
              if wb_is_editor_focused(rt) {
                rt.dispatch_msg(RunCommand(wb_cmd_undo))
              }
            } else if item_id == wb_menu_cmd_redo {
              if wb_is_editor_focused(rt) {
                rt.dispatch_msg(RunCommand(wb_cmd_redo))
              }
            } else if item_id == wb_menu_cmd_cut {
              let _ = rt.apply_standard_edit(Cut, host_adapter, clip_adapter)
            } else if item_id == wb_menu_cmd_copy {
              let _ = rt.apply_standard_edit(Copy, host_adapter, clip_adapter)
            } else if item_id == wb_menu_cmd_paste {
              let _ = rt.apply_standard_edit(Paste, host_adapter, clip_adapter)
            } else if item_id == wb_menu_cmd_select_all {
              let _ = rt.apply_standard_edit(
                SelectAll,
                host_adapter,
                clip_adapter,
              )
            } else if item_id >= 100U && item_id < 200U {
              rt.dispatch_msg(RunCommand(item_id))
            }
          }
        Command(DialogCompleted(req_id, res)) => {
          main_had_input = true
          let desc = match res {
            Selected(paths) =>
              "dialog#\{req_id} selected (\{paths.length()}): " +
              (if paths.is_empty() { "" } else { paths[0] })
            Cancelled => "dialog#\{req_id} cancelled"
            Failed(msg) => "dialog#\{req_id} failed: \{msg}"
          }
          rt.dispatch_msg(DialogStatusUpdated(desc))
        }
        Command(_) => ()
        AxAction(wid, ax_act) =>
          if wid == main_win_id {
            if rt.apply_ax_action_with_host(ax_act, host_adapter) {
              main_had_input = true
            }
          } else if peer2 is Some(p2) && wid == p2.win_id {
            if p2.rt.apply_ax_action_with_host(ax_act, p2.host_adapter) {
              peer2_had_input = true
            }
          } else {
            match inspector {
              Some(insp) if wid == insp.win_id =>
                if insp.rt.apply_ax_action_with_host(
                    ax_act,
                    @element.NoopHostOutbound::new(),
                  ) {
                  insp_had_input = true
                }
              _ => ()
            }
          }
        Events(wid, evs) => {
          let filtered : Array[@engine.HostEvent] = []
          for ev in evs {
            if is_inspector_toggle_key(ev) {
              deferred_toggle_inspector = !deferred_toggle_inspector
              continue
            }
            if is_peer2_toggle_key(ev) {
              deferred_toggle_peer2 = !deferred_toggle_peer2
              continue
            }
            let ev_wid = if wid != 0U { wid } else { wb_event_window_id(ev) }
            if ev_wid == main_win_id {
              filtered.push(ev)
            } else if peer2 is Some(p2) && ev_wid == p2.win_id {
              if ev is Signal(_, _, CloseRequested) {
                deferred_close_peer2 = true
              } else {
                filtered.push(ev)
              }
            } else {
              match inspector {
                Some(insp) if ev_wid == insp.win_id =>
                  if ev is Signal(_, _, CloseRequested) {
                    deferred_close_inspector = true
                  } else {
                    filtered.push(ev)
                  }
                _ => ()
              }
            }
          }
          if !filtered.is_empty() {
            let target_wid = if wid != 0U {
              wid
            } else {
              wb_event_window_id(filtered[0])
            }
            if target_wid == main_win_id {
              main_had_input = true
              rt.process_events_with_host(
                filtered, now_ns, shaper, host_adapter, clip_adapter,
              )
            } else if peer2 is Some(p2) && target_wid == p2.win_id {
              peer2_had_input = true
              p2.rt.process_events_with_host(
                filtered,
                now_ns,
                shaper,
                p2.host_adapter,
                clip_adapter,
              )
            } else {
              match inspector {
                Some(insp) if target_wid == insp.win_id => {
                  insp_had_input = true
                  insp.rt.process_events_with_host(
                    filtered,
                    now_ns,
                    insp.shaper,
                    insp_noop_host,
                    insp_noop_clip,
                  )
                }
                _ => ()
              }
            }
          }
        }
      }
    }
    if batch.max_barrier_serial != 0UL {
      app.ack_barrier(batch.max_barrier_serial)
    }
    if !defer_window_ops && deferred_close_inspector {
      deferred_close_inspector = false
      close_inspector()
    }
    if !defer_window_ops && deferred_close_peer2 {
      deferred_close_peer2 = false
      close_peer2()
    }
    (main_had_input, peer2_had_input, insp_had_input)
  }

  let on_live_resize = fn() -> Unit {
    try {
      while true {
        let batch = app.poll_dispatch(wait_ms=0)
        let empty = batch.items.is_empty()
        let _ = process_batch_events(batch, true)
        if empty {
          break
        }
      }
      // Always attempt one resize frame even on an empty ledger so an 8ms Retry timer tick
      // re-presents the pending frame instead of clearing liveResizeDirty!
      if !quit_requested && !rt.state().should_close {
        let sp = @macos_host.MacosSurfacePort::new(app)
        let _ = rt.poll_surfaces(sp)
        render_step([])
        if peer2 is Some(p2) {
          let _ = p2.rt.poll_surfaces(sp)
          render_peer2_step([])
        }
      }
    } catch {
      err => println("workbench live resize error: \{@debug.to_string(err)}")
    }
  }

  let mut main_pending_render = false
  let mut peer2_pending_render = false
  let mut insp_pending_render = false
  let surface_port = @macos_host.MacosSurfacePort::new(app)
  let mut demo_surf_shared = @engine.SurfaceRef::invalid()
  let mut demo_surf_priv = @engine.SurfaceRef::invalid()
  let mut demo_surf_inited = false
  let mut demo_surf_w : Int32 = 320
  let mut demo_surf_h : Int32 = 180
  let mut demo_surf_buf : FixedArray[Byte] = FixedArray::make(
    320 * 180 * 4,
    b'\x00',
  )
  let mut demo_surf_tick : Int32 = 0
  let mut demo_surf_next_ns : UInt64 = 0UL
  let mut last_surf_resize_gen : Int32 = 0
  let mut last_surf_destroy_gen : Int32 = 0
  let mut last_surf_recreate_gen : Int32 = 0
  let main_ax = @macos_host.WindowAxSync::new()
  let sync_ax_for_all = fn(now_ns : UInt64) -> Unit {
    if main_ax.sync(win, rt, now_ns) {
      main_pending_render = true
    }
    match peer2 {
      Some(p2) =>
        if p2.ax_sync.sync(p2.win, p2.rt, now_ns) {
          peer2_pending_render = true
        }
      None => ()
    }
    match inspector {
      Some(insp) =>
        if insp.ax_sync.sync(insp.win, insp.rt, now_ns) {
          insp_pending_render = true
        }
      None => ()
    }
  }
  let ensure_demo_surfaces = fn(force_recreate : Bool) -> Unit {
    if !force_recreate && demo_surf_inited {
      return
    }
    if demo_surf_shared.is_valid() {
      surface_port.release(demo_surf_shared)
    }
    if demo_surf_priv.is_valid() {
      surface_port.release(demo_surf_priv)
    }
    let st = rt.state()
    demo_surf_w = st.surface_shared_w_px
    demo_surf_h = st.surface_shared_h_px
    if demo_surf_buf.length() < demo_surf_w * demo_surf_h * 4 {
      demo_surf_buf = FixedArray::make(demo_surf_w * demo_surf_h * 4, b'\x00')
    }
    demo_surf_shared = surface_port.create(
      demo_surf_w,
      demo_surf_h,
      storage=Shared,
    )
    demo_surf_priv = surface_port.create(240, 120, storage=Private)
    demo_surf_inited = true
    wb_render_surface_plasma_bgra(
      demo_surf_buf, demo_surf_w, demo_surf_h, demo_surf_tick,
    )
    let _ = surface_port.upload_bgra8(
      demo_surf_shared,
      demo_surf_buf,
      demo_surf_w,
      demo_surf_h,
      demo_surf_w * 4,
    )
    let _ = surface_port.gpu_fill_rgba(
      demo_surf_priv,
      wb_cycle_priv_color(demo_surf_tick),
    )
    rt.dispatch_msg(SetSurfaceRefs(demo_surf_shared, demo_surf_priv))
    if peer2 is Some(p2) {
      p2.rt.dispatch_msg(SetSurfaceRefs(demo_surf_shared, demo_surf_priv))
      peer2_pending_render = true
    }
    main_pending_render = true
  }
  let open_peer2 = fn() -> Unit raise {
    if peer2 is Some(_) {
      return
    }
    ensure_demo_surfaces(false)
    let p2win = @macos_host.NativeWindow::open(app, {
      title_utf8: b"NativeBit Peer 2 · VarVL + SurfaceQuad",
      width_pt: 860,
      height_pt: 560,
      role: Peer,
      domain_policy: MainShared,
      owner_window_id: 0U,
    })
    p2win.show()
    let (w2_px0, h2_px0, sc2_0) = p2win.metrics()
    let sc2 : Float = if sc2_0 > 0.0 { sc2_0 } else { 1.0 }
    let w2_px = if w2_px0 > 0 { w2_px0 } else { 860 }
    let h2_px = if h2_px0 > 0 { h2_px0 } else { 560 }
    let p2_rt = @element.Runtime::new(
      workbench_app(),
      {
        ..WorkbenchState::initial(w_px=w2_px, h_px=h2_px, scale=sc2),
        dark: rt.state().dark,
        var_vl_mode: true,
        surface_demo_mode: true,
        surface_shared_ref: demo_surf_shared,
        surface_priv_ref: demo_surf_priv,
      },
      Float::from_int(w2_px) / sc2,
      Float::from_int(h2_px) / sc2,
      sc2,
      clear_color=rt.state().theme().bg_surface,
    )
    p2_rt.set_host_caps(app.caps())
    p2_rt.set_double_click_interval_ns(@macos_host.double_click_interval_ns())
    peer2 = Some({
      win: p2win,
      win_id: p2win.window_id(),
      rt: p2_rt,
      host_adapter: { win: p2win, model_syncs: 0, geom_syncs: 0, discards: 0, },
      ax_sync: @macos_host.WindowAxSync::new(),
    })
  }
  let poll_all_surfaces = fn() -> Unit {
    if rt.poll_surfaces(surface_port) {
      main_pending_render = true
    }
    match peer2 {
      Some(p2) =>
        if p2.rt.poll_surfaces(surface_port) {
          peer2_pending_render = true
        }
      None => ()
    }
    match inspector {
      Some(insp) =>
        if insp.rt.poll_surfaces(surface_port) {
          insp_pending_render = true
        }
      None => ()
    }
  }
  render_step([])
  while !quit_requested && !rt.state().should_close {
    poll_all_surfaces()
    let now_pre = @macos_host.host_now_ns()
    sync_ax_for_all(now_pre)
    let main_fps = win.max_fps()
    let main_frame_ns : UInt64 = 1_000_000_000UL /
      (if main_fps > 0 { main_fps } else { 60 }).to_uint64()
    let main_tick = main_pending_render || rt.needs_tick()
    win.set_frame_demand(main_tick)

    let mut min_wait_ms : Int32 = -1
    if main_tick {
      let rem_ms = if now_pre >= main_next_due_ns {
        ((main_frame_ns + 999_999UL) / 1_000_000UL)
        .to_int()
        .clamp(min=4, max=33)
      } else {
        ((main_next_due_ns - now_pre + 999_999UL) / 1_000_000UL)
        .to_int()
        .clamp(min=1, max=33)
      }
      min_wait_ms = rem_ms
    } else if (
        rt.state().streams_on ||
        (rt.state().surface_demo_mode && rt.state().surface_demo_playing)
      ) &&
      !rt.is_occluded() {
      min_wait_ms = 16
    }
    // P3.5: bounded wake for trailing-edge AX push, failure backoff, or 30s inactivity check.
    min_wait_ms = main_ax.next_wait_ms(now_pre, min_wait_ms)

    match peer2 {
      Some(p2) => {
        let p2_tick = peer2_pending_render || p2.rt.needs_tick()
        p2.win.set_frame_demand(p2_tick)
        if p2_tick {
          let p2fps = p2.win.max_fps()
          let p2frame_ns : UInt64 = 1_000_000_000UL /
            (if p2fps > 0 { p2fps } else { 60 }).to_uint64()
          let p2rem = if now_pre >= peer2_next_due_ns {
            ((p2frame_ns + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=4, max=33)
          } else {
            ((peer2_next_due_ns - now_pre + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=1, max=33)
          }
          if min_wait_ms < 0 || p2rem < min_wait_ms {
            min_wait_ms = p2rem
          }
        } else if p2.rt.state().surface_demo_playing && !p2.rt.is_occluded() {
          if min_wait_ms < 0 || 16 < min_wait_ms {
            min_wait_ms = 16
          }
        }
        min_wait_ms = p2.ax_sync.next_wait_ms(now_pre, min_wait_ms)
      }
      None => ()
    }

    match inspector {
      Some(insp) => {
        let insp_tick = insp_pending_render || insp.rt.needs_tick()
        insp.win.set_frame_demand(insp_tick)
        if insp_tick {
          let ifps = insp.win.max_fps()
          let iframe_ns : UInt64 = 1_000_000_000UL /
            (if ifps > 0 { ifps } else { 60 }).to_uint64()
          let irem = if now_pre >= insp_next_due_ns {
            ((iframe_ns + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=4, max=33)
          } else {
            ((insp_next_due_ns - now_pre + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=1, max=33)
          }
          if min_wait_ms < 0 || irem < min_wait_ms {
            min_wait_ms = irem
          }
        }
        if insp.pending_snap_push && !insp.rt.is_occluded() {
          let rem_ms = if now_pre >= insp.next_push_due_ns {
            1
          } else {
            ((insp.next_push_due_ns - now_pre + 999_999UL) / 1_000_000UL)
            .to_int()
            .clamp(min=1, max=100)
          }
          if min_wait_ms < 0 || rem_ms < min_wait_ms {
            min_wait_ms = rem_ms
          }
        }
        min_wait_ms = insp.ax_sync.next_wait_ms(now_pre, min_wait_ms)
      }
      None => ()
    }

    let batch = app.poll_dispatch(wait_ms=min_wait_ms, on_live_resize~)
    let (main_had_input, peer2_had_input, insp_had_input) = process_batch_events(
      batch, false,
    )
    if main_had_input {
      main_pending_render = true
    }
    if peer2_had_input {
      peer2_pending_render = true
    }
    if insp_had_input {
      insp_pending_render = true
    }
    if deferred_toggle_peer2 {
      deferred_toggle_peer2 = false
      if peer2 is Some(_) {
        close_peer2()
        peer2_pending_render = false
      } else {
        open_peer2()
        peer2_last_display_tick = 0UL
        peer2_next_due_ns = 0UL
        peer2_pending_render = true
      }
    }
    if deferred_toggle_inspector {
      deferred_toggle_inspector = false
      if inspector is Some(_) {
        close_inspector()
        insp_pending_render = false
      } else {
        open_inspector()
        insp_last_display_tick = 0UL
        insp_next_due_ns = 0UL
        insp_pending_render = true
      }
    }
    if quit_requested || rt.state().should_close {
      break
    }
    // Outer safe-point P3.2 host operations (never inside liveResize trampoline or AppKit callback):
    // 1. Keep native NSMenu bar checked/enabled states in sync via revision-deduped set_menu
    //    (tracked independently of render_step's last_dark so liveResize toggles never go stale).
    let cur_can_undo = wb_can_undo_focused(rt)
    let cur_can_redo = wb_can_redo_focused(rt)
    let cur_var_vl = rt.state().var_vl_mode
    let cur_surface_demo = rt.state().surface_demo_mode
    let cur_peer2_open = peer2 is Some(_)
    if rt.state().dark != menu_synced_dark ||
      cur_can_undo != menu_synced_undo ||
      cur_can_redo != menu_synced_redo ||
      cur_var_vl != menu_synced_var_vl ||
      cur_surface_demo != menu_synced_surface_demo ||
      cur_peer2_open != menu_synced_peer2_open {
      menu_synced_dark = rt.state().dark
      menu_synced_undo = cur_can_undo
      menu_synced_redo = cur_can_redo
      menu_synced_var_vl = cur_var_vl
      menu_synced_surface_demo = cur_surface_demo
      menu_synced_peer2_open = cur_peer2_open
      menu_rev = menu_rev + 1UL
      let _ = win.set_menu(
        wb_native_menu_bar(
          menu_rev,
          menu_synced_dark,
          can_undo=menu_synced_undo,
          can_redo=menu_synced_redo,
          var_vl_mode=menu_synced_var_vl,
          surface_demo_mode=menu_synced_surface_demo,
          peer2_open=menu_synced_peer2_open,
        ),
      )
    }
    // 1b. Live Metal SurfaceQuad demo lifecycle (active when either Peer 1 or Peer 2 shows surfaces).
    let surface_active_any = rt.state().surface_demo_mode ||
      (match peer2 {
        Some(p2) => p2.rt.state().surface_demo_mode
        None => false
      })
    if surface_active_any {
      ensure_demo_surfaces(false)
      let st_sf = rt.state()
      if st_sf.surface_recreate_req_gen != last_surf_recreate_gen {
        last_surf_recreate_gen = st_sf.surface_recreate_req_gen
        ensure_demo_surfaces(true)
      }
      if st_sf.surface_destroy_req_gen != last_surf_destroy_gen {
        last_surf_destroy_gen = st_sf.surface_destroy_req_gen
        // Intentionally destroy native surfaces WITHOUT clearing WorkbenchState refs
        // so Metal immediately demonstrates graceful placeholder fallback (Accepted, 0 crash).
        if demo_surf_shared.is_valid() {
          surface_port.release(demo_surf_shared)
        }
        if demo_surf_priv.is_valid() {
          surface_port.release(demo_surf_priv)
        }
      }
      if st_sf.surface_resize_req_gen != last_surf_resize_gen {
        last_surf_resize_gen = st_sf.surface_resize_req_gen
        demo_surf_w = st_sf.surface_shared_w_px
        demo_surf_h = st_sf.surface_shared_h_px
        if demo_surf_buf.length() < demo_surf_w * demo_surf_h * 4 {
          demo_surf_buf = FixedArray::make(
            demo_surf_w * demo_surf_h * 4,
            b'\x00',
          )
        }
        if surface_port.resize(demo_surf_shared, demo_surf_w, demo_surf_h) {
          wb_render_surface_plasma_bgra(
            demo_surf_buf, demo_surf_w, demo_surf_h, demo_surf_tick,
          )
          let _ = surface_port.upload_bgra8(
            demo_surf_shared,
            demo_surf_buf,
            demo_surf_w,
            demo_surf_h,
            demo_surf_w * 4,
          )
        }
      }
      let now_sf = @macos_host.host_now_ns()
      let peer2_playing = match peer2 {
        Some(p2) => p2.rt.state().surface_demo_playing && !p2.rt.is_occluded()
        None => false
      }
      if ((st_sf.surface_demo_playing && !rt.is_occluded()) || peer2_playing) &&
        now_sf >= demo_surf_next_ns {
        demo_surf_next_ns = now_sf + 16_000_000UL
        demo_surf_tick = demo_surf_tick + 1
        if surface_port.is_alive(demo_surf_shared) {
          wb_render_surface_plasma_bgra(
            demo_surf_buf, demo_surf_w, demo_surf_h, demo_surf_tick,
          )
          let _ = surface_port.upload_bgra8(
            demo_surf_shared,
            demo_surf_buf,
            demo_surf_w,
            demo_surf_h,
            demo_surf_w * 4,
          )
        }
        if surface_port.is_alive(demo_surf_priv) {
          let _ = surface_port.gpu_fill_rgba(
            demo_surf_priv,
            wb_cycle_priv_color(demo_surf_tick),
          )
        }
      }
    }
    // 2. Open deferred non-blocking NSOpenPanel / NSSavePanel sheet.
    match deferred_dialog_kind {
      Some(dkind) => {
        deferred_dialog_kind = None
        let dspec = match dkind {
          Save =>
            @element.FileDialogSpec::new(
              title="Save NativeBit Note",
              default_name="nativebit-note.txt",
            )
          _ =>
            @element.FileDialogSpec::new(title="Open File in NativeBit", allowed_extensions=[
              "mbt", "md", "txt",
            ])
        }
        let _ = app.begin_file_dialog(win, dkind, dspec) catch { _ => 0UL }
      }
      None => ()
    }
    // 3. Present synchronous context menu AFTER cancelling active pointer capture in MoonBit first!
    match rt.state().pending_ctx_menu {
      Some((cx, cy, trigger_seq)) => {
        rt.dispatch_msg(ClearContextMenuRequest)
        let _ = rt.cancel_pointer_capture()
        ctx_menu_rev = ctx_menu_rev + 1UL
        let _ = win.popup_context_menu(
          wb_context_menu_snapshot(ctx_menu_rev, rt.state().dark),
          cx,
          cy,
          trigger_seq,
        )
        main_pending_render = true
      }
      None => ()
    }

    // Per-screen display pacing: input is dispatched & acked immediately above, while rendering
    // coalesces strictly to each window's own per-screen vblank tick (or fallback deadline).
    poll_all_surfaces()
    let now_post = @macos_host.host_now_ns()
    let main_cur_tick = win.display_tick_serial()
    let main_vblank_due = if main_cur_tick > 0UL {
      main_cur_tick != main_last_display_tick
    } else {
      now_post >= main_next_due_ns
    }
    let main_stream_due = rt.state().streams_on &&
      !rt.is_occluded() &&
      now_post >= main_next_due_ns
    if main_stream_due {
      main_pending_render = true
    }
    if (main_pending_render || rt.needs_tick()) && main_vblank_due {
      if main_cur_tick > 0UL {
        main_last_display_tick = main_cur_tick
      }
      main_next_due_ns = now_post + main_frame_ns
      main_pending_render = false
      render_step([])
    }
    sync_ax_for_all(@macos_host.host_now_ns())

    if !rt.state().should_close {
      match peer2 {
        Some(p2) => {
          let p2fps = p2.win.max_fps()
          let p2frame_ns : UInt64 = 1_000_000_000UL /
            (if p2fps > 0 { p2fps } else { 60 }).to_uint64()
          let p2_cur_tick = p2.win.display_tick_serial()
          let p2_vblank_due = if p2_cur_tick > 0UL {
            p2_cur_tick != peer2_last_display_tick
          } else {
            now_post >= peer2_next_due_ns
          }
          if (peer2_pending_render || p2.rt.needs_tick()) && p2_vblank_due {
            if p2_cur_tick > 0UL {
              peer2_last_display_tick = p2_cur_tick
            }
            peer2_next_due_ns = now_post + p2frame_ns
            peer2_pending_render = false
            render_peer2_step([])
          }
          if p2.ax_sync.sync(p2.win, p2.rt, @macos_host.host_now_ns()) {
            peer2_pending_render = true
          }
        }
        None => ()
      }
      match inspector {
        Some(insp) => {
          let ifps = insp.win.max_fps()
          let iframe_ns : UInt64 = 1_000_000_000UL /
            (if ifps > 0 { ifps } else { 60 }).to_uint64()
          let icur_tick = insp.win.display_tick_serial()
          let ivblank_due = if icur_tick > 0UL {
            icur_tick != insp_last_display_tick
          } else {
            now_post >= insp_next_due_ns
          }
          let snap_due = insp.pending_snap_push &&
            now_post >= insp.next_push_due_ns
          let tok_changed = insp.last_pushed_token !=
            Some(rt.inspector_snapshot_token())
          if snap_due || tok_changed {
            insp_pending_render = true
          }
          if (insp_pending_render || insp.rt.needs_tick()) && ivblank_due {
            if icur_tick > 0UL {
              insp_last_display_tick = icur_tick
            }
            insp_next_due_ns = now_post + iframe_ns
            insp_pending_render = false
            render_inspector_step([])
          }
          if insp.ax_sync.sync(insp.win, insp.rt, @macos_host.host_now_ns()) {
            insp_pending_render = true
          }
        }
        None => ()
      }
    }
  }

  close_peer2()
  close_inspector()
  if demo_surf_shared.is_valid() {
    surface_port.release(demo_surf_shared)
  }
  if demo_surf_priv.is_valid() {
    surface_port.release(demo_surf_priv)
  }
  win.set_frame_demand(false)
  rt.dispose(shaper, icon_port)
  win.destroy()
  if pending_quit_token != 0UL {
    let _ = app.confirm_quit(pending_quit_token)
  }
  app.destroy()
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
