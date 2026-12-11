///|
using @wb_app {
  wb_menu_anchor_key,
  wb_menu_root_id,
  wb_menu_nav_id,
  wb_parse_i32_simple,
  wb_bytes_eq,
}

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

  // All 8 built-in deterministic scripts (P2.4 x4 + P2.9b x4) pass byte-identical double-run + hard invariants
  assert_true(run_headless_script("builtin") is Ok(_))
  assert_true(run_headless_script("ime-scroll-retry") is Ok(_))
  assert_true(run_headless_script("vl-100k") is Ok(_))
  assert_true(run_headless_script("stream-flood") is Ok(_))
  assert_true(run_headless_script("focus-keymap") is Ok(_))
  assert_true(run_headless_script("nested-menu") is Ok(_))
  assert_true(run_headless_script("cmd-palette-ime") is Ok(_))
  assert_true(run_headless_script("theme-hotswap") is Ok(_))
  assert_true(run_headless_script("spring-motion") is Ok(_))
  assert_true(run_headless_script("inspector-ext") is Ok(_))
}

///|
test "Phase 2 P2.9b workbench Metal render with open Command Palette & Nested Menu, 100x zero-layout Theme swap, and PersistSlice" {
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
  rt.set_persist_hooks(workbench_persist_hooks())
  let submit_gpu = fn(pkt : FixedArray[Byte]) -> @engine.SubmitResult {
    let r = target.submit_packet(pkt)
    if r is Accepted {
      let _ = target.read_pixel(0, 0)
    }
    r
  }
  assert_eq(
    rt.frame_with_host([], 1000UL, shaper, host, clip, submit_gpu),
    Some(Accepted),
  )

  // 1. Open nested submenu via Cmd+M -> Down -> Right on real Metal/CoreText and verify audit #5 & viewport bounds
  assert_eq(
    rt.frame_with_host(
      [
        Key(
          1U,
          2000UL,
          46U,
          @engine.mod_meta,
          Down,
          false,
          false,
          0U,
          0UL,
          "m",
          [],
        ),
      ],
      2000UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_eq(rt.state().menu.levels.length(), 1)
  assert_eq(
    rt.frame_with_host(
      [
        Key(1U, 3000UL, 125U, 0U, Down, false, false, 0U, 0UL, "", []),
        Key(1U, 3001UL, 124U, 0U, Down, false, false, 0U, 0UL, "", []),
      ],
      3001UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_eq(rt.state().menu.levels.length(), 2)
  // Native titlebar drag rects MUST be suppressed while menu is open (prevents hijacking OutsideClick)
  assert_eq(compute_safe_drag_rects(rt.scene(), rt.state()).length(), 0)
  // Both menu panels must sit strictly inside viewport (0..1080, 0..700) — submenu flips left near right edge!
  let root_menu_id = rt.scene().find_by_key(wb_menu_root_id)
  let sub_menu_id = rt.scene().find_by_key(wb_menu_nav_id)
  match (rt.scene().abs_rect(root_menu_id), rt.scene().abs_rect(sub_menu_id)) {
    (Some(rr), Some(sr)) => {
      assert_true(rr.x >= 0.0 && rr.x + rr.w <= 1080.0 + 0.5)
      assert_true(rr.y >= 0.0 && rr.y + rr.h <= 700.0 + 0.5)
      assert_true(sr.x >= 0.0 && sr.x + sr.w <= 1080.0 + 0.5)
      assert_true(sr.y >= 0.0 && sr.y + sr.h <= 700.0 + 0.5)
    }
    _ => assert_true(false)
  }
  let audit_menu = rt.audit_last_accepted()
  assert_eq(audit_menu.stale, false)
  assert_eq(audit_menu.hard_count(), 0)

  // 2. Open modal Command Palette via Cmd+K (closes menu), verify modal inert_floor > 0,
  //    continuous Chinese IME composition (0 discards during composition), and audit #5 Pass
  assert_eq(
    rt.frame_with_host(
      [
        Key(
          1U,
          4000UL,
          40U,
          @engine.mod_meta,
          Down,
          false,
          false,
          0U,
          0UL,
          "k",
          [],
        ),
      ],
      4000UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_true(rt.state().palette.open)
  assert_false(rt.state().menu.is_open())
  assert_true(rt.scene().inert_floor() > 0)
  // Native titlebar drag rects MUST be suppressed while modal Command Palette is open
  assert_eq(compute_safe_drag_rects(rt.scene(), rt.state()).length(), 0)
  // Modal trap MUST block main_root global shortcuts (Cmd+M must NOT open menu behind modal!)
  let _ = rt.frame_with_host(
    [
      Key(1U, 4100UL, 46U, @engine.mod_meta, Down, false, false, 0U, 0UL, "m", []),
    ],
    4100UL,
    shaper,
    host,
    clip,
    submit_gpu,
  )
  assert_false(rt.state().menu.is_open())
  // Chinese IME composition inside palette must produce 0 discard_ime while composing
  let discards_before_comp = host.discard_ime_count
  let pal_sess = rt.ime_session_id()
  assert_eq(
    rt.frame_with_host(
      [
        Key(1U, 4200UL, 37U, 0U, Down, false, false, pal_sess, 1UL, "l", [
          SetMarkedText(-1, 0, 0, 7, "liebiao", [
            { start: 0U, len: 7U, style: 1U, },
          ]),
        ]),
      ],
      4200UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_eq(host.discard_ime_count, discards_before_comp)
  assert_eq(rt.state().palette.query.committed_text(), "")
  assert_eq(
    rt.frame_with_host(
      [
        Key(
          1U,
          4300UL,
          @engine.key_code_synthetic_ime,
          0U,
          Down,
          true,
          true,
          pal_sess,
          2UL,
          "",
          [InsertText(-1, 0, "列表")],
        ),
      ],
      4300UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_eq(host.discard_ime_count, discards_before_comp)
  assert_eq(rt.state().palette.query.committed_text(), "列表")
  let audit_pal = rt.audit_last_accepted()
  assert_eq(audit_pal.stale, false)
  assert_eq(audit_pal.overlay_status, Pass)
  assert_eq(audit_pal.hard_count(), 0)

  // Close Command Palette via Esc
  assert_eq(
    rt.frame_with_host(
      [Key(1U, 5000UL, 53U, 0U, Down, false, false, 0U, 0UL, "", [])],
      5000UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_false(rt.state().palette.open)
  // Closing all overlays restores safe drag rects
  assert_eq(compute_safe_drag_rects(rt.scene(), rt.state()).length(), 1)
  // Verify roving toolbar actually moves focus to wb-btn-palette on Right arrow
  assert_eq(
    rt.frame_with_host(
      [Key(1U, 5100UL, 48U, 0U, Down, false, false, 0U, 0UL, "", [])],
      5100UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_eq(rt.scene().focused_id(), rt.scene().find_by_key(wb_menu_anchor_key))
  assert_eq(
    rt.frame_with_host(
      [Key(1U, 5200UL, 124U, 0U, Down, false, false, 0U, 0UL, "", [])],
      5200UL,
      shaper,
      host,
      clip,
      submit_gpu,
    ),
    Some(Accepted),
  )
  assert_eq(
    rt.scene().focused_id(),
    rt.scene().find_by_key(@element.hash_key_str("wb-btn-palette")),
  )

  // 3. 100 consecutive Theme hot-swaps: 0 layout_runs delta and 0 StyleTable live_count growth
  let (_, layout_before, _) = rt.stats()
  let style_before = rt.scene().style_table_live_count()
  for i = 0; i < 100; i = i + 1 {
    let want_dark = i % 2 == 1
    assert_eq(
      rt.frame_with_host(
        [Signal(1U, 6000UL + i.to_uint64(), AppearanceChanged(want_dark))],
        6000UL + i.to_uint64(),
        shaper,
        host,
        clip,
        fn(_) { Accepted },
      ),
      Some(Accepted),
    )
  }
  let (_, layout_after, _) = rt.stats()
  assert_eq(layout_after - layout_before, 0)
  assert_eq(rt.scene().style_table_live_count(), style_before)

  // 4. PersistSlice export & restore preserves Light theme, active_row, focused_key, and 100k VL anchor,
  //    and rejects overflowing Int32 payloads cleanly without wrapping.
  assert_eq(wb_parse_i32_simple("4294967296"), None)
  assert_eq(wb_parse_i32_simple("-2147483649"), None)
  assert_eq(wb_parse_i32_simple("2147483647"), Some(2147483647))
  assert_eq(wb_parse_i32_simple("-2147483648"), Some(-2147483648))
  rt.dispatch_msg(SetDark(false))
  rt.dispatch_msg(JumpToRow(50_000))
  rt.request_scroll(wb_vl_key, 0.0, 1_000_000.5)
  assert_eq(
    rt.frame_with_host([], 7000UL, shaper, host, clip, submit_gpu),
    Some(Accepted),
  )
  let bundle = rt.export_persist_slice()

  let rt2 = @element.Runtime::new(
    workbench_app(),
    WorkbenchState::initial(w_px=2160, h_px=1400, scale=2.0),
    1080.0,
    700.0,
    2.0,
    clear_color=@base.Theme::dark().bg_surface,
  )
  rt2.set_persist_hooks(workbench_persist_hooks())
  assert_eq(
    rt2.frame_with_host([], 1000UL, shaper, host, clip, submit_gpu),
    Some(Accepted),
  )
  // Overflow payload MUST be rejected (app_restored == false)
  let bad_rep = rt2.restore_persist_slice(
    "NBPS 1 1 1 0000000000000000 0\nA 0;4294967296;4294967297",
  )
  assert_false(bad_rep.app_restored)
  assert_eq(rt2.state().dark, true)
  assert_eq(rt2.state().vl.active, 0)

  let rep = rt2.restore_persist_slice(bundle)
  assert_false(rep.version_mismatch)
  assert_true(rep.app_restored)
  assert_eq(rt2.state().dark, false)
  assert_eq(rt2.state().vl.active, 50_000)
  assert_eq(
    rt2.frame_with_host([], 2000UL, shaper, host, clip, submit_gpu),
    Some(Accepted),
  )
  let rep_after = rt2.last_restore_report().unwrap()
  assert_true(rep_after.focus_restored)
  assert_eq(
    rt2.scene().focused_id(),
    rt2.scene().find_by_key(@element.hash_key_str("wb-btn-palette")),
  )
  let vl2_id = rt2.scene().find_by_key(wb_vl_key)
  assert_eq(rt2.scene().scroll_offset_d(vl2_id), Some((0.0, 1_000_000.5)))

  target.destroy()
  app.destroy()
}

///|
test "Phase 2 P2.11 workbench Metal zero-interference Inspector panel and isolated NbResourceDomain pixel gate" {
  // Run the exact same main workbench session (focus TextInput -> type new text after Inspector
  // would open) twice on fresh AppContexts:
  //   Run A: NO Inspector opened at all.
  //   Run B: Open non-activating Inspector NSPanel with isolated NbResourceDomain, capture idle
  //          zero-submit snapshot, render Inspector panel on its own OffscreenTarget, click tabs
  //          and shape brand-new text in Inspector's domain, THEN type brand-new text in main.
  // Assert main's base_v1, NBEX sidecar, AND full offscreen RGBA pixels are 100% byte-identical!
  let run_session = fn(
    with_inspector : Bool,
  ) -> (FixedArray[Byte], FixedArray[Byte], FixedArray[Byte]) raise {
    let app = @macos_host.AppContext::new()
    let shaper = @macos_host.MacosTextShaper::new(app)
    let icon_port = @macos_host.MacosIconPort::new(app)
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

    // Frame 1: initial accepted frame + click into right-pane editor to focus TextInput.
    assert_eq(
      rt.frame_with_host_ext([], 1_000_000UL, shaper, icon_port, host, clip, fn(
        b,
        s,
      ) {
        target.submit_packet_ext(b, s)
      }),
      Some(Accepted),
    )
    let focus_evs : Array[@engine.HostEvent] = [
      Pointer(1U, 2_000_000UL, 1U, Down, Primary, 0U, 760.0, 220.0),
      Pointer(1U, 2_100_000UL, 1U, Up, Primary, 0U, 760.0, 220.0),
    ]
    assert_eq(
      rt.frame_with_host_ext(
        focus_evs,
        2_200_000UL,
        shaper,
        icon_port,
        host,
        clip,
        fn(b, s) { target.submit_packet_ext(b, s) },
      ),
      Some(Accepted),
    )
    let ed_id = rt.scene().find_by_key(wb_editor_key)
    assert_eq(rt.scene().focused_id(), ed_id)
    let frame_before = rt.scene().accepted_frame_id()

    let mut insp_panel_opt : @macos_host.NativeWindow? = None
    let mut insp_target_opt : @macos_host.OffscreenTarget? = None
    if with_inspector {
      let panel = @macos_host.NativeWindow::new_inspector_panel(
        app, b"P2.11 Zero-Interference Inspector", 420, 620,
      )
      panel.show()
      assert_eq(panel.is_key(), false)
      let insp_shaper = @macos_host.MacosTextShaper::for_window(app, panel)
      let insp_icon_port = @macos_host.MacosIconPort::for_window(app, panel)
      let insp_target = @macos_host.OffscreenTarget::new_for_window(
        panel, 840, 1240,
      )
      let insp_host = @element.NoopHostOutbound::new()
      let insp_clip = @element.NoopClipboard::new()

      // Idle zero-submit capture must NOT advance main frame_id.
      rt.set_inspector_capture(true)
      let snap = rt.capture_inspector_snapshot().unwrap()
      assert_eq(snap.accepted_frame_id, frame_before)
      assert_eq(snap.stale, false)
      assert_eq(rt.scene().accepted_frame_id(), frame_before)

      let snap_ref : Ref[@engine.InspectorSnapshot?] = { val: Some(snap), }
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
            width_pt=420.0,
            height_pt=620.0,
          )
        },
        on_host: fn(_) { None },
      }
      let insp_rt = @element.Runtime::new(
        insp_app,
        @base.InspectorPanelModel::new(),
        420.0,
        620.0,
        2.0,
        clear_color=@base.Theme::dark().bg_surface,
      )
      insp_rt.set_host_caps(app.caps())
      assert_eq(
        insp_rt.frame_with_host_ext(
          [],
          2_500_000UL,
          insp_shaper,
          insp_icon_port,
          insp_host,
          insp_clip,
          fn(b, s) { insp_target.submit_packet_ext(b, s) },
        ),
        Some(Accepted),
      )
      // Click Tab 1 ("Box & Props") in Inspector -> shapes lots of new text strictly in Inspector's domain!
      let tab1_click : Array[@engine.HostEvent] = [
        Pointer(
          panel.window_id(),
          2_600_000UL,
          1U,
          Down,
          Primary,
          0U,
          210.0,
          96.0,
        ),
        Pointer(
          panel.window_id(),
          2_700_000UL,
          1U,
          Up,
          Primary,
          0U,
          210.0,
          96.0,
        ),
      ]
      assert_eq(
        insp_rt.frame_with_host_ext(
          tab1_click,
          2_800_000UL,
          insp_shaper,
          insp_icon_port,
          insp_host,
          insp_clip,
          fn(b, s) { insp_target.submit_packet_ext(b, s) },
        ),
        Some(Accepted),
      )
      assert_eq(insp_rt.state().active_tab, 1)
      let _ = insp_target.read_pixel(10, 10)
      insp_rt.release_icons(insp_icon_port)
      insp_panel_opt = Some(panel)
      insp_target_opt = Some(insp_target)
    }

    // Frame 3: Main window shapes brand-new text ("新排版测试") AFTER Inspector was opened & operated!
    let type_evs : Array[@engine.HostEvent] = [
      Key(1U, 3_000_000UL, 0U, 0U, Down, false, false, 1U, 1UL, "a", [
        InsertText(-1, 0, "新排版测试"),
      ]),
    ]
    assert_eq(
      rt.frame_with_host_ext(
        type_evs,
        3_100_000UL,
        shaper,
        icon_port,
        host,
        clip,
        fn(b, s) { target.submit_packet_ext(b, s) },
      ),
      Some(Accepted),
    )
    assert_eq(rt.audit_last_accepted().hard_count(), 0)
    let base_out = rt.last_accepted_packet().unwrap()
    let sc_out = rt.last_accepted_sidecar()
    let rgba_out = target.read_all_rgba()
    assert_true(rgba_out.length() == 2160 * 1400 * 4)

    rt.set_inspector_capture(false)
    rt.release_icons(icon_port)
    match insp_target_opt {
      Some(t) => t.destroy()
      None => ()
    }
    match insp_panel_opt {
      Some(p) => p.destroy()
      None => ()
    }
    target.destroy()
    app.destroy()
    (base_out, sc_out, rgba_out)
  }

  let (base_a, sc_a, rgba_a) = run_session(false)
  let (base_b, sc_b, rgba_b) = run_session(true)
  assert_true(wb_bytes_eq(base_a, base_b))
  assert_true(wb_bytes_eq(sc_a, sc_b))
  assert_true(wb_bytes_eq(rgba_a, rgba_b))
}

///|
test "Phase 3 P3.3b workbench variable-height VirtualList CoreText+Metal audit and prepend stability" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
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

  // Switch to variable-height VirtualList mode and render until converged.
  rt.dispatch_msg(ToggleVarVlMode)
  let mut t_ns = 1_000_000UL
  for _i = 0; _i < 5; _i = _i + 1 {
    let _ = rt.frame_with_host_ext([], t_ns, shaper, icon_port, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    t_ns = t_ns + 16_000_000UL
    if !rt.needs_tick() {
      break
    }
  }
  let rep0 = rt.audit_last_accepted()
  assert_eq(rep0.hard_count(), 0)
  assert_eq(rep0.warn_count(), 0)

  // Verify real CoreText-wrapped rows have genuinely varied heights (>= 60pt spread).
  let vl_id = rt.scene().find_unique_by_key(wb_var_vl_key)
  assert_true(vl_id.is_present())
  let hs = rt.scene().var_vl_child_heights(vl_id)
  assert_true(hs.length() >= 8)
  let mut min_h : Float = 99999.0
  let mut max_h : Float = 0.0
  for p in hs {
    if p.1 < min_h {
      min_h = p.1
    }
    if p.1 > max_h {
      max_h = p.1
    }
  }
  assert_true(max_h - min_h >= (60.0 : Float))

  // Scroll to y=2000pt, capture first visible row Y, then prepend 20 rows -> 0 px visual drift!
  rt.request_scroll(wb_var_vl_key, 0.0, 2_000.0)
  for _i = 0; _i < 6; _i = _i + 1 {
    let _ = rt.frame_with_host_ext([], t_ns, shaper, icon_port, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    t_ns = t_ns + 16_000_000UL
    if !rt.needs_tick() {
      break
    }
  }
  let vl_rect = rt.scene().abs_rect(vl_id).unwrap()
  let kids_before = rt.scene().var_vl_child_heights(vl_id)
  let ws_before = rt.state().var_vl_win_s
  let mut anchor_row = -1
  let mut anchor_y : Float = 0.0
  for i = 0; i < kids_before.length(); i = i + 1 {
    let r = rt.scene().abs_rect(kids_before[i].0).unwrap()
    if r.y >= vl_rect.y && r.y < vl_rect.y + vl_rect.h {
      anchor_row = ws_before + i
      anchor_y = r.y
      break
    }
  }
  assert_true(anchor_row >= 0)

  rt.dispatch_msg(VarVlPrepend(20))
  for _i = 0; _i < 6; _i = _i + 1 {
    let _ = rt.frame_with_host_ext([], t_ns, shaper, icon_port, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    t_ns = t_ns + 16_000_000UL
    if !rt.needs_tick() {
      break
    }
  }
  let kids_after = rt.scene().var_vl_child_heights(vl_id)
  let rel_after = anchor_row + 20 - rt.state().var_vl_win_s
  assert_true(rel_after >= 0 && rel_after < kids_after.length())
  let after_y = rt.scene().abs_rect(kids_after[rel_after].0).unwrap().y
  let dy = if after_y > anchor_y {
    after_y - anchor_y
  } else {
    anchor_y - after_y
  }
  assert_true(dy <= (0.5 : Float))

  // O(1) Append 100,000 rows + jump to bottom -> converges cleanly with 0 Hard / 0 Warn!
  rt.dispatch_msg(VarVlAppend(100_000))
  rt.dispatch_msg(VarVlToggleAnchor)
  rt.request_scroll(wb_var_vl_key, 0.0, 1.0e12)
  for _i = 0; _i < 8; _i = _i + 1 {
    let _ = rt.frame_with_host_ext([], t_ns, shaper, icon_port, host, clip, fn(
      b,
      s,
    ) {
      target.submit_packet_ext(b, s)
    })
    t_ns = t_ns + 16_000_000UL
    if !rt.needs_tick() {
      break
    }
  }
  assert_eq(rt.state().var_vl_total, 102_020)
  assert_true(rt.state().var_vl_win_e == 102_020)
  let rep_end = rt.audit_last_accepted()
  assert_eq(rep_end.hard_count(), 0)
  assert_eq(rep_end.warn_count(), 0)

  rt.release_icons(icon_port)
  target.destroy()
  app.destroy()
}
