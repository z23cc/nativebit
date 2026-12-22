///|
using @wb_app {
  wb_key,
  wb_var_vl_key,
  wb_menu_anchor_key,
  wb_menu_root_id,
  wb_menu_nav_id,
  wb_cmd_jump_mid,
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
  let wb = wbt_load()
  assert_eq(wbt_gpu_frame(wb, shaper, target, 1000UL), Some(Accepted))
  target.save_png(b"/tmp/nativebit_workbench_test.png")
  let px = target.read_pixel(20, 20)
  assert_true(px.a() == 255)
  // P2.5 audit regression: zero Hard and zero Warn at standard 2160x1400@2 CoreText layout
  let audit_initial = wb.audit_last_accepted()
  assert_eq(audit_initial.stale, false)
  assert_eq(audit_initial.hard_count(), 0)
  assert_eq(audit_initial.warn_count(), 0)

  // Verify safe drag_rects exclude traffic lights (>= safe_left=78), top 4pt edge, and right buttons
  let scene = wb.driver().scene()
  let rects = wb.drag_rects()
  assert_eq(rects.length(), 1)
  let dr = rects[0]
  assert_true(dr.x >= 78.0)
  assert_true(dr.y >= 4.0)
  assert_true(dr.w > 100.0)
  let actions_id = scene.find_by_key(wb_key("wb-titlebar-actions"))
  match scene.abs_rect(actions_id) {
    Some(ar) => assert_true(dr.x + dr.w <= ar.x + 0.5)
    None => assert_true(false)
  }
  // Fullscreen / zero titlebar_h produces empty drag_rects
  wb.set_titlebar(0.0, 78.0)
  let _ = wbt_gpu_frame(wb, shaper, target, 1500UL)
  assert_eq(wb.drag_rects().length(), 0)
  wb.set_titlebar(32.0, 78.0)
  let _ = wbt_gpu_frame(wb, shaper, target, 1600UL)
  assert_eq(wb.drag_rects().length(), 1)
  let plain = wbt_load(unified_titlebar=false)
  assert_true(wbt_frame(plain, shaper, 1000UL, scale=2.0) is Some(Accepted))
  assert_eq(plain.drag_rects().length(), 0)

  // Dynamic resize (1080x700 -> 900x520) via ViewportChanged keeps VL height locked with zero uncovered rows
  let target2 = @macos_host.OffscreenTarget::new(app, 1800, 1040)
  assert_eq(
    wbt_gpu_frame(wb, shaper, target2, 2100UL, width=900.0, height=520.0),
    Some(Accepted),
  )
  let vl_id = scene.find_by_key(wb_vl_key)
  assert_eq(scene.virtual_list_needs_bucket(vl_id), None)
  // P2.5 audit regression: zero Hard and zero Warn after narrow resize (1800x1040@2)
  let audit_resized = wb.audit_last_accepted()
  assert_eq(audit_resized.stale, false)
  assert_eq(audit_resized.hard_count(), 0)
  assert_eq(audit_resized.warn_count(), 0)

  // Regression (Claude Opus P1-1): VL bottom MUST fit strictly inside left-pane content bottom
  // (accounting for BOTH left_pad=10 and left_border=1) across odd & even scales/sizes!
  let check_vl_fit = fn(w_px : Int32, h_px : Int32, sc : Float) -> Unit raise {
    let sh_det = @engine.DeterministicMetricsShaper::new()
    let w = Float::from_int(w_px) / sc
    let h = Float::from_int(h_px) / sc
    let wb_f = wbt_load(width=w, height=h)
    assert_eq(
      wbt_frame(wb_f, sh_det, 1000UL, width=w, height=h, scale=sc),
      Some(Accepted),
    )
    let sc_f = wb_f.driver().scene()
    let lp_id = sc_f.find_by_key(wb_key("wb-left-pane"))
    let fvl_id = sc_f.find_by_key(wb_vl_key)
    match (sc_f.abs_rect(lp_id), sc_f.abs_rect(fvl_id)) {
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

  scene.release_all_shapes(shaper)
  plain.driver().scene().release_all_shapes(shaper)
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
  let wb = wbt_load()
  let persist = @signal_persist.SignalPersist::new(
    wb.ext(),
    hooks=wb.persist_hooks(),
  )
  let d = wb.driver()
  let scene = d.scene()
  let gpu = (now : UInt64) => {
    let r = wbt_gpu_frame(wb, shaper, target, now)
    if r is Some(Accepted) {
      let _ = target.read_pixel(0, 0)
    }
    r
  }
  assert_eq(gpu(1000UL), Some(Accepted))

  // 1. Open nested submenu via Cmd+M -> Down -> Right on real Metal/CoreText and verify audit #5 & viewport bounds
  wbt_key(wb, 46U, mods=@engine.mod_meta, chars="m")
  assert_eq(gpu(2000UL), Some(Accepted))
  assert_eq(wb.menu_model().levels.length(), 1)
  wbt_key(wb, 125U)
  wbt_key(wb, 124U)
  assert_eq(gpu(3001UL), Some(Accepted))
  assert_eq(wb.menu_model().levels.length(), 2)
  // Native titlebar drag rects MUST be suppressed while menu is open (prevents hijacking OutsideClick)
  assert_eq(wb.drag_rects().length(), 0)
  // Both menu panels must sit strictly inside viewport (0..1080, 0..700) — submenu flips left near right edge!
  let root_menu_id = scene.find_by_key(wb_menu_root_id)
  let sub_menu_id = scene.find_by_key(wb_menu_nav_id)
  match (scene.abs_rect(root_menu_id), scene.abs_rect(sub_menu_id)) {
    (Some(rr), Some(sr)) => {
      assert_true(rr.x >= 0.0 && rr.x + rr.w <= 1080.0 + 0.5)
      assert_true(rr.y >= 0.0 && rr.y + rr.h <= 700.0 + 0.5)
      assert_true(sr.x >= 0.0 && sr.x + sr.w <= 1080.0 + 0.5)
      assert_true(sr.y >= 0.0 && sr.y + sr.h <= 700.0 + 0.5)
    }
    _ => assert_true(false)
  }
  let audit_menu = wb.audit_last_accepted()
  assert_eq(audit_menu.stale, false)
  assert_eq(audit_menu.hard_count(), 0)

  // 2. Open modal Command Palette via Cmd+K (closes menu), verify modal inert_floor > 0,
  //    continuous Chinese IME composition (0 discards during composition), and audit #5 Pass
  wbt_key(wb, 40U, mods=@engine.mod_meta, chars="k")
  assert_eq(gpu(4000UL), Some(Accepted))
  assert_true(wb.palette_open())
  assert_false(wb.menu_open())
  assert_true(scene.inert_floor() > 0)
  // Native titlebar drag rects MUST be suppressed while modal Command Palette is open
  assert_eq(wb.drag_rects().length(), 0)
  // Modal trap MUST block main_root global shortcuts (Cmd+M must NOT open menu behind modal!)
  wbt_key(wb, 46U, mods=@engine.mod_meta, chars="m")
  let _ = gpu(4100UL)
  assert_false(wb.menu_open())
  // Chinese IME composition inside palette must produce 0 discard_ime while composing
  let _ = wbt_take_discards(wb)
  let pal_sess = d.ime_session()
  d.push_host_key(Window, 37U, 0U, session=pal_sess, seq=1UL, chars="l", interps=[
    SetMarkedText(-1, 0, 0, 7, "liebiao", [{ start: 0U, len: 7U, style: 1U, }]),
  ])
  assert_eq(gpu(4200UL), Some(Accepted))
  assert_eq(wbt_take_discards(wb), 0)
  assert_eq(wb.palette_model().query, "")
  d.push_host_key(
    Window,
    @engine.key_code_synthetic_ime,
    0U,
    repeat=true,
    ime=true,
    session=pal_sess,
    seq=2UL,
    interps=[InsertText(-1, 0, "列表")],
  )
  assert_eq(gpu(4300UL), Some(Accepted))
  assert_eq(wbt_take_discards(wb), 0)
  assert_eq(wb.palette_model().query, "列表")
  let audit_pal = wb.audit_last_accepted()
  assert_eq(audit_pal.stale, false)
  assert_eq(audit_pal.overlay_status, Pass)
  assert_eq(audit_pal.hard_count(), 0)

  // Close Command Palette via Esc
  wbt_key(wb, 53U)
  assert_eq(gpu(5000UL), Some(Accepted))
  assert_false(wb.palette_open())
  // Closing all overlays restores safe drag rects
  assert_eq(wb.drag_rects().length(), 1)
  // Verify roving toolbar actually moves focus to wb-btn-palette on Right arrow
  wbt_key(wb, 48U)
  assert_eq(gpu(5100UL), Some(Accepted))
  assert_eq(scene.focused_id(), scene.find_by_key(wb_menu_anchor_key))
  wbt_key(wb, 124U)
  assert_eq(gpu(5200UL), Some(Accepted))
  assert_eq(scene.focused_id(), scene.find_by_key(wb_key("wb-btn-palette")))

  // 3. 100 consecutive Theme hot-swaps: 0 layout_runs delta and 0 StyleTable live_count growth
  let layout_before = d.layout_runs()
  let style_before = scene.style_table_live_count()
  for i = 0; i < 100; i = i + 1 {
    let want_dark = i % 2 == 1
    d.push_appearance(want_dark)
    assert_eq(
      wbt_frame(wb, shaper, 6000UL + i.to_uint64(), scale=2.0),
      Some(Accepted),
    )
  }
  assert_eq(d.layout_runs() - layout_before, 0)
  assert_eq(scene.style_table_live_count(), style_before)

  // 4. PersistSlice export & restore preserves Light theme, active_row, focused_key, and 100k VL anchor,
  //    and rejects overflowing Int32 payloads cleanly without wrapping.
  assert_eq(wb_parse_i32_simple("4294967296"), None)
  assert_eq(wb_parse_i32_simple("-2147483649"), None)
  assert_eq(wb_parse_i32_simple("2147483647"), Some(2147483647))
  assert_eq(wb_parse_i32_simple("-2147483648"), Some(-2147483648))
  d.push_appearance(false)
  wb.run_command(wb_cmd_jump_mid)
  wb.work().scroll_to(d.root_scope(), wb_vl_key, 1_000_000.5, _ => ()) |> ignore
  assert_eq(gpu(7000UL), Some(Accepted))
  assert_false(wb.dark())
  let bundle = persist.export_bundle()

  let wb2 = wbt_load()
  let persist2 = @signal_persist.SignalPersist::new(
    wb2.ext(),
    hooks=wb2.persist_hooks(),
  )
  assert_eq(wbt_gpu_frame(wb2, shaper, target, 1000UL), Some(Accepted))
  // Overflow payload MUST be rejected (app_restored == false)
  let bad_rep = persist2.restore(
    "NBPS 1 1 1 0000000000000000 0\nA 0;4294967296;4294967297",
  )
  assert_false(bad_rep.app_restored)
  assert_eq(wb2.dark(), true)
  assert_eq(wb2.vl_active(), 0)

  let rep = persist2.restore(bundle)
  assert_false(rep.version_mismatch)
  assert_true(rep.app_restored)
  assert_eq(wb2.dark(), false)
  assert_eq(wb2.vl_active(), 50_000)
  assert_eq(wbt_gpu_frame(wb2, shaper, target, 2000UL), Some(Accepted))
  let rep_after = persist2.last_restore_report().unwrap()
  assert_true(rep_after.focus_restored)
  let scene2 = wb2.driver().scene()
  assert_eq(scene2.focused_id(), scene2.find_by_key(wb_key("wb-btn-palette")))
  let vl2_id = scene2.find_by_key(wb_vl_key)
  assert_eq(scene2.scroll_offset_d(vl2_id), Some((0.0, 1_000_000.5)))

  scene.release_all_shapes(shaper)
  scene2.release_all_shapes(shaper)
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
  ) -> (FixedArray[Byte], FixedArray[Byte]?, FixedArray[Byte]) raise {
    let app = @macos_host.AppContext::new()
    let shaper = @macos_host.MacosTextShaper::new(app)
    let icon_port = @macos_host.MacosIconPort::new(app)
    let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
    let wb = wbt_load(host_caps=app.caps(), icon_port~)
    let d = wb.driver()

    // Frame 1: initial accepted frame + click into right-pane editor to focus TextInput.
    assert_eq(wbt_gpu_frame(wb, shaper, target, 1_000_000UL), Some(Accepted))
    d.push_pointer(760.0, 220.0, Down, now_ns=2_000_000UL, seq_id=1U)
    d.push_pointer(760.0, 220.0, Up, now_ns=2_100_000UL, seq_id=1U)
    assert_eq(wbt_gpu_frame(wb, shaper, target, 2_200_000UL), Some(Accepted))
    assert_eq(d.scene().focused_id(), wb.editor_field_id())
    assert_true(d.scene().find_by_key(wb_editor_key).is_present())
    let frame_before = d.scene().accepted_frame_id()

    let mut insp_panel_opt : @macos_host.NativeWindow? = None
    let mut insp_target_opt : @macos_host.OffscreenTarget? = None
    let inspector = @signal_inspector.SignalInspector::new(wb.ext())
    if with_inspector {
      let panel = @macos_host.NativeWindow::new_inspector_panel(
        app, b"P2.11 Zero-Interference Inspector", 420, 620,
      )
      panel.show()
      assert_eq(panel.is_key(), false)
      let insp_shaper = @macos_host.MacosTextShaper::for_window(app, panel)
      let insp_target = @macos_host.OffscreenTarget::new_for_window(
        panel, 840, 1240,
      )

      // Idle zero-submit capture must NOT advance main frame_id.
      inspector.set_capture(true)
      let snap = inspector.snapshot().unwrap()
      assert_eq(snap.accepted_frame_id, frame_before)
      assert_eq(snap.stale, false)
      assert_eq(d.scene().accepted_frame_id(), frame_before)

      let insp = InspectorPanel::load(
        platform="macos",
        width=420.0,
        height=620.0,
        snapshot=Some(snap),
      )
      wb_mount(insp.host())
      let insp_frame = (now : UInt64) => {
        wb_submitted(
          wb_offscreen_frame(
            insp.host(),
            insp_shaper,
            insp_target,
            now,
            420.0,
            620.0,
            2.0,
          ),
        )
      }
      assert_eq(insp_frame(2_500_000UL), Some(Accepted))
      // Click Tab 1 ("Box & Props") in Inspector -> shapes lots of new text strictly in Inspector's domain!
      let tab1 = insp.tab_rect(1).unwrap()
      let (tx, ty) = (tab1.x + tab1.w / 2.0, tab1.y + tab1.h / 2.0)
      let pd = insp.driver()
      pd.push_pointer(tx, ty, Down, now_ns=2_600_000UL, seq_id=1U)
      pd.push_pointer(tx, ty, Up, now_ns=2_700_000UL, seq_id=1U)
      assert_eq(insp_frame(2_800_000UL), Some(Accepted))
      assert_eq(insp.active_tab(), 1)
      let _ = insp_target.read_pixel(10, 10)
      pd.scene().release_all_shapes(insp_shaper)
      insp_panel_opt = Some(panel)
      insp_target_opt = Some(insp_target)
    }

    // Frame 3: Main window shapes brand-new text ("新排版测试") AFTER Inspector was opened & operated!
    d.push_host_key(
      Window,
      0U,
      0U,
      session=d.ime_session(),
      seq=1UL,
      chars="a",
      interps=[InsertText(-1, 0, "新排版测试")],
    )
    assert_eq(wbt_gpu_frame(wb, shaper, target, 3_100_000UL), Some(Accepted))
    assert_eq(wb.audit_last_accepted().hard_count(), 0)
    let (base_out, sc_out, _) = wb.ext().last_accepted().unwrap()
    let rgba_out = target.read_all_rgba()
    assert_true(rgba_out.length() == 2160 * 1400 * 4)

    inspector.set_capture(false)
    wb.ext().release_icons()
    d.scene().release_all_shapes(shaper)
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
  match (sc_a, sc_b) {
    (Some(a), Some(b)) => assert_true(wb_bytes_eq(a, b))
    (None, None) => ()
    _ => assert_true(false)
  }
  assert_true(wb_bytes_eq(rgba_a, rgba_b))
}

///|
test "Phase 3 P3.3b workbench variable-height VirtualList CoreText+Metal audit and prepend stability" {
  let app = @macos_host.AppContext::new()
  let shaper = @macos_host.MacosTextShaper::new(app)
  let icon_port = @macos_host.MacosIconPort::new(app)
  let target = @macos_host.OffscreenTarget::new(app, 2160, 1400)
  let wb = wbt_load(host_caps=app.caps(), icon_port~)
  let scene = wb.driver().scene()
  let mut t_ns = 1_000_000UL
  let settle = (n : Int32) => {
    for _i = 0; _i < n; _i = _i + 1 {
      // The simulated clock advances faster than Metal can free upload slots.
      // Only count completed frames toward the layout budget.
      assert_eq(wbt_gpu_frame(wb, shaper, target, t_ns), Some(Accepted))
      assert_true(target.wait_timing() is Some(_))
      t_ns = t_ns + 16_000_000UL
      if !wbt_needs_frame(wb) {
        break
      }
    }
  }
  settle(1)

  // Switch to variable-height VirtualList mode and render until converged.
  wb.run_command(@wb_app.wb_cmd_toggle_var_vl)
  settle(5)
  assert_true(wb.var_vl_mode())
  let rep0 = wb.audit_last_accepted()
  assert_eq(rep0.hard_count(), 0)
  assert_eq(rep0.warn_count(), 0)

  // Verify real CoreText-wrapped rows have genuinely varied heights (>= 60pt spread).
  let vl_id = scene.find_unique_by_key(wb_var_vl_key)
  assert_true(vl_id.is_present())
  let hs = scene.var_vl_child_heights(vl_id)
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
  let list = wb.var_list().unwrap()
  list.scroll_to(2_000.0)
  settle(6)
  let vl_rect = scene.abs_rect(vl_id).unwrap()
  let kids_before = scene.var_vl_child_heights(vl_id)
  let ws_before = list.window().0
  let mut anchor_row = -1
  let mut anchor_y : Float = 0.0
  for i = 0; i < kids_before.length(); i = i + 1 {
    let r = scene.abs_rect(kids_before[i].0).unwrap()
    if r.y >= vl_rect.y && r.y < vl_rect.y + vl_rect.h {
      anchor_row = ws_before + i
      anchor_y = r.y
      break
    }
  }
  assert_true(anchor_row >= 0)

  // "+20顶" prepends 20 rows.
  wbt_click_key(wb, wb_key("wb-var-prepend"), t_ns, 1U)
  settle(6)
  assert_eq(wb.var_vl_total(), 2_020)
  let kids_after = scene.var_vl_child_heights(vl_id)
  let rel_after = anchor_row + 20 - list.window().0
  assert_true(rel_after >= 0 && rel_after < kids_after.length())
  let after_y = scene.abs_rect(kids_after[rel_after].0).unwrap().y
  let dy = if after_y > anchor_y {
    after_y - anchor_y
  } else {
    anchor_y - after_y
  }
  assert_true(dy <= (0.5 : Float))

  // O(1) Append 100,000 rows + jump to bottom -> converges cleanly with 0 Hard / 0 Warn!
  wbt_click_key(wb, wb_key("wb-var-append100k"), t_ns, 2U)
  wbt_click_key(wb, wb_key("wb-var-anchor"), t_ns + 10_000UL, 3U)
  settle(1)
  // The anchor switch remounts the list in its new mode.
  let list = wb.var_list().unwrap()
  list.scroll_to(1.0e12)
  settle(8)
  assert_eq(wb.var_vl_total(), 102_020)
  assert_true(list.window().1 == 102_020)
  let rep_end = wb.audit_last_accepted()
  assert_eq(rep_end.hard_count(), 0)
  assert_eq(rep_end.warn_count(), 0)

  wb.ext().release_icons()
  scene.release_all_shapes(shaper)
  target.destroy()
  app.destroy()
}
