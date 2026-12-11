///|
/// Phase 3 P3.6 deterministic headless `--script` gates appended after the original 9 + `ax-tree`:
/// - `multi-window-shell`
/// - `editor-varlist`
/// - `surface-ext`
/// Each gate runs twice on brand-new Runtimes and verifies byte-identical determinism + 0 hard audits.

///|
fn rec_last_ime_session(host : @element.RecordingHostOutbound) -> UInt32 {
  let mut i = host.calls.length() - 1
  while i >= 0 {
    match host.calls[i] {
      SyncImeModel(active, sess, _, _, _, _, _, _) =>
        return if active { sess } else { 0U }
      _ => ()
    }
    i = i - 1
  }
  0U
}

///|
fn find_var_vl_anchor_from_bundle(
  bundle : String,
  key : UInt64,
) -> (Int32, Double)? {
  match @element.decode_persist_bundle(bundle) {
    Some((_, _, slice)) => {
      for sc in slice.scrolls {
        match sc {
          VirtualListAnchor(k, row, off_bits, row_h_bits) if k == key &&
            row_h_bits == 0UL =>
            return Some((row, off_bits.reinterpret_as_double()))
          _ => ()
        }
      }
      None
    }
    None => None
  }
}

///|
/// `--script multi-window-shell`:
/// Pure headless multi-Runtime deterministic gate (dual-Peer + Inspector, NBMN menu wire H2,
/// `DeterministicDialogPort` per-window busy guard & concurrent Open/Save completions, and
/// independent IME state). Native sequenced ledger & mixed-window OS dispatch are verified by
/// `test_f3_key_norm.m` and `--bench-live W7`.
fn run_multi_window_shell_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, Int32, String), String] {
    try {
      let shaper = @engine.DeterministicMetricsShaper::new()
      let icons = @engine.DeterministicIconPort::new()
      let host_a = @element.RecordingHostOutbound::new()
      let host_b = @element.RecordingHostOutbound::new()
      let host_i = @element.RecordingHostOutbound::new()
      let clip = @element.MemoryClipboard::new()

      let rt_a = @element.Runtime::new(
        workbench_app(),
        WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
        1080.0,
        700.0,
        1.0,
        clear_color=@base.Theme::dark().bg_surface,
      )
      let rt_b = @element.Runtime::new(
        workbench_app(),
        {
          ..WorkbenchState::initial(w_px=900, h_px=600, scale=1.0),
          var_vl_mode: true,
          dark: false,
        },
        900.0,
        600.0,
        1.0,
        clear_color=@base.Theme::light().bg_surface,
      )
      rt_a.set_host_caps(@engine.host_cap_all)
      rt_b.set_host_caps(@engine.host_cap_all)
      rt_a.set_inspector_capture(true)

      let init_snap_ref : Ref[@engine.InspectorSnapshot?] = { val: None, }
      let insp_app : @element.App[
        @base.InspectorPanelModel,
        @base.InspectorPanelEvent,
      ] = {
        update: fn(m, ev) {
          @base.inspector_panel_update(m, ev, init_snap_ref.val)
        },
        view: fn(m) {
          @base.inspector_panel_view(
            m,
            init_snap_ref.val,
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
        1.0,
        clear_color=@base.Theme::dark().bg_surface,
      )
      insp_rt.set_host_caps(@engine.host_cap_all)

      // 1. Initial Accepted frames for Peer A, Peer B, and Inspector.
      if !(rt_a.frame_with_host_ext([], 1_000UL, shaper, icons, host_a, clip, fn(
          _,
          _,
        ) {
          Accepted
        })
        is Some(Accepted)) {
        return Err("multi-window-shell: Peer A initial frame failed")
      }
      if !(rt_b.frame_with_host_ext([], 1_000UL, shaper, icons, host_b, clip, fn(
          _,
          _,
        ) {
          Accepted
        })
        is Some(Accepted)) {
        return Err("multi-window-shell: Peer B initial frame failed")
      }
      match rt_a.capture_inspector_snapshot() {
        Some(s) => init_snap_ref.val = Some(s)
        None => return Err("multi-window-shell: missing initial inspector snap")
      }
      if !(insp_rt.frame_with_host_ext(
          [],
          1_000UL,
          shaper,
          icons,
          host_i,
          clip,
          fn(_, _) { Accepted },
        )
        is Some(Accepted)) {
        return Err("multi-window-shell: Inspector initial frame failed")
      }

      // 2. Native NSMenu bar H2 wire round-trip (Cmd+M remains Runtime-only).
      let bar = wb_native_menu_bar(1UL, true)
      let bar_bytes = @element.encode_menu_snapshot(bar)
      if @element.decode_menu_snapshot(bar_bytes) != bar {
        return Err("multi-window-shell: menu wire round-trip mismatch")
      }
      for row in bar.items {
        if row.shortcut is Some(sc) && sc.owner is System {
          if sc.key == "m" || sc.key == "M" {
            return Err("multi-window-shell: H2 violation on Cmd+M")
          }
        }
      }

      // 3. Focus Peer A editor via click, compose IME on A, while Peer B handles an independent
      //    theme/var-vl menu command -> Peer A IME MUST stay intact (`discard_ime == 0`).
      let ed_id = rt_a.scene().find_unique_by_key(wb_editor_key)
      if !ed_id.is_present() {
        return Err("multi-window-shell: missing Peer A editor node")
      }
      let a_ed = match rt_a.scene().abs_rect(ed_id) {
        Some(r) => r
        None => return Err("multi-window-shell: missing Peer A editor rect")
      }
      let ax = a_ed.x + 20.0
      let ay = a_ed.y + 18.0
      let _ = rt_a.frame_with_host_ext(
        [
          Pointer(1U, 2_000UL, 1U, Down, Primary, 0U, ax, ay),
          Pointer(1U, 2_010UL, 1U, Up, Primary, 0U, ax, ay),
        ],
        2_010UL,
        shaper,
        icons,
        host_a,
        clip,
        fn(_, _) { Accepted },
      )
      let sess_a = rec_last_ime_session(host_a)
      if sess_a == 0U {
        return Err("multi-window-shell: Peer A did not acquire IME session")
      }
      let _ = rt_a.frame_with_host_ext(
        [
          Key(1U, 2_500UL, 45U, 0U, Down, false, false, sess_a, 1UL, "n", [
            SetMarkedText(-1, 0, 2, 0, "ni", []),
          ]),
        ],
        2_500UL,
        shaper,
        icons,
        host_a,
        clip,
        fn(_, _) { Accepted },
      )
      // Interleaved Peer B menu command & frame while Peer A is composing.
      rt_b.dispatch_msg(ToggleTheme)
      let _ = rt_b.frame_with_host_ext(
        [],
        2_600UL,
        shaper,
        icons,
        host_b,
        clip,
        fn(_, _) { Accepted },
      )
      if host_a.discard_ime_count != 0 || !rt_a.state().editor.edit.has_marked() {
        return Err("multi-window-shell: Peer B activity disturbed Peer A IME")
      }
      // Commit IME on Peer A cleanly.
      let _ = rt_a.frame_with_host_ext(
        [
          Key(1U, 2_800UL, 36U, 0U, Down, false, false, sess_a, 2UL, "", [
            InsertText(-1, 0, "你好"),
          ]),
        ],
        2_800UL,
        shaper,
        icons,
        host_a,
        clip,
        fn(_, _) { Accepted },
      )
      if rt_a.state().editor.edit.has_marked() {
        return Err("multi-window-shell: Peer A IME commit failed")
      }

      // 4. DeterministicDialogPort: per-window busy guard + dual-Peer concurrent Open(Cancelled) & Save(Selected).
      let dlg = @element.DeterministicDialogPort::new()
      let r1 = match
        dlg.begin_file_dialog(
          1U,
          OpenOne,
          @element.FileDialogSpec::new(title="Open", allowed_extensions=["txt"]),
        ) {
        Ok(id) => id
        Err(e) => return Err("multi-window-shell: open dialog failed: \{e}")
      }
      if !(dlg.begin_file_dialog(
          1U,
          Save,
          @element.FileDialogSpec::new(title="Busy"),
        )
        is Err(_)) {
        return Err("multi-window-shell: expected same-window dialog_busy")
      }
      let r2 = match
        dlg.begin_file_dialog(
          2U,
          Save,
          @element.FileDialogSpec::new(title="Save", default_name="out.txt", allowed_extensions=[
            "txt",
          ]),
        ) {
        Ok(id) => id
        Err(e) => return Err("multi-window-shell: save dialog failed: \{e}")
      }
      let _ = dlg.complete_cancelled(r1)
      let _ = dlg.complete_selected(r2, ["/tmp/p36_out.txt"])
      let cmds = dlg.drain_commands()
      if cmds.length() != 2 {
        return Err("multi-window-shell: expected 2 dialog completions")
      }
      let mut saw_cancel = false
      let mut saw_selected = false
      for c in cmds {
        match c {
          DialogCompleted(rid, Cancelled) if rid == r1 => saw_cancel = true
          DialogCompleted(rid, Selected(ps)) if rid == r2 &&
            ps == ["/tmp/p36_out.txt"] => saw_selected = true
          _ => ()
        }
      }
      if !saw_cancel || !saw_selected {
        return Err("multi-window-shell: dialog completion mismatch")
      }

      // 5. Refresh Inspector snapshot from Peer A and verify 0 hard audit errors across all 3 Runtimes.
      match rt_a.capture_inspector_snapshot() {
        Some(s) => init_snap_ref.val = Some(s)
        None =>
          return Err("multi-window-shell: missing refreshed inspector snap")
      }
      insp_rt.dispatch_msg(@base.InspectorPanelEvent::SelectTab(0))
      let _ = insp_rt.frame_with_host_ext(
        [],
        3_000UL,
        shaper,
        icons,
        host_i,
        clip,
        fn(_, _) { Accepted },
      )
      if rt_a.audit_last_accepted().hard_count() != 0 ||
        rt_b.audit_last_accepted().hard_count() != 0 ||
        insp_rt.audit_last_accepted().hard_count() != 0 {
        return Err("multi-window-shell: non-zero hard audit count")
      }
      let (va, _, _) = rt_a.stats()
      let (vb, _, _) = rt_b.stats()
      let (vi, _, _) = insp_rt.stats()
      let summary = rt_a.scene().dump_tree() + "|" + rt_b.scene().dump_tree()
      Ok((va, vb, vi, bar_bytes.length(), summary))
    } catch {
      err =>
        Err("multi-window-shell: unexpected raise: \{@debug.to_string(err)}")
    }
  }
  let a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if a != b {
    return Err("multi-window-shell: non-deterministic replay")
  }
  Ok(
    "NativeBit workbench --script multi-window-shell: PASS (peer_a_views=\{a.0} peer_b_views=\{a.1} insp_views=\{a.2} menu_bytes=\{a.3} dump_len=\{a.4.length()})",
  )
}

///|
/// `--script editor-varlist`:
/// Verifies multiline editor Undo/Redo + double-click word selection, plus variable-height
/// VirtualList 50-row prepend with 0 px anchor drift and `export_persist_slice` / `restore_persist_slice`.
fn run_editor_varlist_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, Int32, String), String] {
    try {
      let shaper = @engine.DeterministicMetricsShaper::new()
      let icons = @engine.DeterministicIconPort::new()
      let host = @element.RecordingHostOutbound::new()
      let clip = @element.MemoryClipboard::new()
      let rt = @element.Runtime::new(
        workbench_app(),
        {
          ..WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
          var_vl_mode: true,
        },
        1080.0,
        700.0,
        1.0,
        clear_color=@base.Theme::dark().bg_surface,
      )
      rt.set_persist_hooks(workbench_persist_hooks())
      rt.set_host_caps(@engine.host_cap_all)

      if !(rt.frame_with_host_ext([], 1_000UL, shaper, icons, host, clip, fn(
          _,
          _,
        ) {
          Accepted
        })
        is Some(Accepted)) {
        return Err("editor-varlist: initial frame failed")
      }

      // 1. Focus multiline editor via double-click, insert text, Undo (Cmd+Z), Redo (Shift+Cmd+Z).
      let ed_id = rt.scene().find_unique_by_key(wb_editor_key)
      if !ed_id.is_present() {
        return Err("editor-varlist: missing editor node")
      }
      let ed_rect = match rt.scene().abs_rect(ed_id) {
        Some(r) => r
        None => return Err("editor-varlist: missing editor rect")
      }
      let ex = ed_rect.x + 24.0
      let ey = ed_rect.y + 18.0
      let _ = rt.frame_with_host_ext(
        [
          Pointer(1U, 2_000_000UL, 1U, Down, Primary, 0U, ex, ey),
          Pointer(1U, 2_010_000UL, 1U, Up, Primary, 0U, ex, ey),
          Pointer(1U, 2_100_000UL, 2U, Down, Primary, 0U, ex, ey),
          Pointer(1U, 2_110_000UL, 2U, Up, Primary, 0U, ex, ey),
        ],
        2_110_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(_, _) { Accepted },
      )
      let sess = rec_last_ime_session(host)
      if sess == 0U {
        return Err("editor-varlist: editor failed to focus")
      }
      // Explicitly verify double-click selected the first word ("NativeBit", [0, 9)) rather than caret-only.
      let (sel_s, sel_e) = rt.state().editor.edit.edit.selection_range()
      if sel_s != 0 || sel_e != 9 {
        return Err(
          "editor-varlist: expected double-click word selection [0, 9), got [\{sel_s}, \{sel_e})",
        )
      }
      let text_before_edit = rt.state().editor.edit.edit.text
      let _ = rt.frame_with_host_ext(
        [
          Key(1U, 3_000_000UL, 0U, 0U, Down, false, false, sess, 1UL, "X", [
            InsertText(-1, 0, "XYZ"),
          ]),
        ],
        3_000_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(_, _) { Accepted },
      )
      let text_after_insert = rt.state().editor.edit.edit.text
      if text_after_insert == text_before_edit || !rt.state().editor.can_undo() {
        return Err("editor-varlist: insert or undo recording failed")
      }
      // Cmd+Z undo
      let _ = rt.frame_with_host_ext(
        [
          Key(
            1U,
            4_000_000UL,
            6U,
            @engine.mod_meta,
            Down,
            false,
            false,
            sess,
            2UL,
            "z",
            [],
          ),
        ],
        4_000_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(_, _) { Accepted },
      )
      if rt.state().editor.edit.edit.text != text_before_edit {
        return Err("editor-varlist: Cmd+Z did not restore original text")
      }
      // Shift+Cmd+Z redo
      let _ = rt.frame_with_host_ext(
        [
          Key(
            1U,
            5_000_000UL,
            6U,
            @engine.mod_meta | @engine.mod_shift,
            Down,
            false,
            false,
            sess,
            3UL,
            "Z",
            [],
          ),
        ],
        5_000_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(_, _) { Accepted },
      )
      if rt.state().editor.edit.edit.text != text_after_insert {
        return Err("editor-varlist: Shift+Cmd+Z redo mismatch")
      }

      // 2. Variable-height VirtualList: scroll down, settle, prepend 50 rows, verify 0 px anchor drift!
      let mut ts = 6_000_000UL
      rt.request_scroll(wb_var_vl_key, 0.0, 2_400.0)
      for _step = 0; _step < 10; _step = _step + 1 {
        ts = ts + 16_000_000UL
        let _ = rt.frame_with_host_ext([], ts, shaper, icons, host, clip, fn(
          _,
          _,
        ) {
          Accepted
        })
        if !rt.needs_tick() {
          break
        }
      }
      let (row_before, off_before) = match
        find_var_vl_anchor_from_bundle(rt.export_persist_slice(), wb_var_vl_key) {
        Some(a) => a
        None =>
          return Err("editor-varlist: missing var_vl anchor before prepend")
      }
      let content_id_before = rt.state().var_vl_head_id + row_before.to_int64()

      rt.dispatch_msg(VarVlPrepend(50))
      for _step = 0; _step < 10; _step = _step + 1 {
        ts = ts + 16_000_000UL
        let _ = rt.frame_with_host_ext([], ts, shaper, icons, host, clip, fn(
          _,
          _,
        ) {
          Accepted
        })
        if !rt.needs_tick() {
          break
        }
      }
      let (row_after, off_after) = match
        find_var_vl_anchor_from_bundle(rt.export_persist_slice(), wb_var_vl_key) {
        Some(a) => a
        None =>
          return Err("editor-varlist: missing var_vl anchor after prepend")
      }
      let content_id_after = rt.state().var_vl_head_id + row_after.to_int64()
      if content_id_after != content_id_before {
        return Err(
          "editor-varlist: prepend anchor content drifted (\{content_id_before} -> \{content_id_after})",
        )
      }
      let drift = (off_after - off_before).abs()
      if drift > 1.0e-3 {
        return Err("editor-varlist: prepend visual offset drifted by \{drift}")
      }

      // 3. PersistSlice bundle export + restore round-trip on a fresh Runtime (Opt-4 telemetry).
      let bundle = rt.export_persist_slice()
      let rt2 = @element.Runtime::new(
        workbench_app(),
        WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
        1080.0,
        700.0,
        1.0,
        clear_color=@base.Theme::dark().bg_surface,
      )
      rt2.set_persist_hooks(workbench_persist_hooks())
      rt2.set_host_caps(@engine.host_cap_all)
      let report = rt2.restore_persist_slice(bundle)
      if report.version_mismatch || !report.app_restored {
        return Err("editor-varlist: persist restore failed")
      }
      let _ = rt2.frame_with_host_ext(
        [],
        ts + 16_000_000UL,
        shaper,
        icons,
        host,
        clip,
        fn(_, _) { Accepted },
      )
      if rt.audit_last_accepted().hard_count() != 0 ||
        rt2.audit_last_accepted().hard_count() != 0 {
        return Err("editor-varlist: non-zero hard audit count")
      }
      Ok(
        (
          row_before,
          row_after,
          rt.state().var_vl_total,
          rt.state().editor.edit.edit.text.length(),
          rt.scene().dump_tree(),
        ),
      )
    } catch {
      err => Err("editor-varlist: unexpected raise: \{@debug.to_string(err)}")
    }
  }
  let a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if a != b {
    return Err("editor-varlist: non-deterministic replay")
  }
  Ok(
    "NativeBit workbench --script editor-varlist: PASS (anchor_row=\{a.0}->\{a.1} var_total=\{a.2} editor_cu=\{a.3} dump_len=\{a.4.length()})",
  )
}

///|
/// `--script surface-ext`:
/// Verifies `NBEX` kind-3 `SurfaceQuad` sidecar encoding & strict validation, multi-window shared
/// `SurfaceRef` dirty repaint via `Runtime::poll_surfaces` with 0 extra layout runs,
/// `nbfp_to_svg_ext` deterministic `data-surface-*` markup, `InspectorNode.has_surface`, and 0 audits.
fn run_surface_ext_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, Int32, String), String] {
    try {
      let shaper = @engine.DeterministicMetricsShaper::new()
      let icons = @engine.DeterministicIconPort::new()
      let surf = @engine.MockSurfacePort::new()
      let host_a = @element.RecordingHostOutbound::new()
      let host_b = @element.RecordingHostOutbound::new()
      let clip = @element.MemoryClipboard::new()

      let s_shared = surf.create(320, 180)
      let s_priv = surf.create(320, 180)

      let init_a : WorkbenchState = {
        ..WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
        surface_demo_mode: true,
        surface_shared_ref: s_shared,
        surface_priv_ref: s_priv,
      }
      let init_b : WorkbenchState = {
        ..WorkbenchState::initial(w_px=960, h_px=640, scale=1.0),
        surface_demo_mode: true,
        surface_shared_ref: s_shared,
        surface_priv_ref: s_priv,
        dark: false,
      }
      let rt_a = @element.Runtime::new(
        workbench_app(),
        init_a,
        1080.0,
        700.0,
        1.0,
      )
      let rt_b = @element.Runtime::new(
        workbench_app(),
        init_b,
        960.0,
        640.0,
        1.0,
      )
      rt_a.set_host_caps(@engine.host_cap_all)
      rt_b.set_host_caps(@engine.host_cap_all)
      rt_a.set_inspector_capture(true)

      let mut last_base : FixedArray[Byte] = FixedArray::make(0, b'\x00')
      let mut last_sidecar : FixedArray[Byte] = FixedArray::make(0, b'\x00')
      let mut sub_a = 0
      let mut sub_b = 0

      let _ = rt_a.frame_with_host_ext(
        [],
        1_000UL,
        shaper,
        icons,
        host_a,
        clip,
        fn(base, sidecar) {
          sub_a = sub_a + 1
          last_base = base
          last_sidecar = sidecar
          Accepted
        },
      )
      let _ = rt_b.frame_with_host_ext(
        [],
        1_000UL,
        shaper,
        icons,
        host_b,
        clip,
        fn(_, _) {
          sub_b = sub_b + 1
          Accepted
        },
      )
      if last_sidecar.length() == 0 {
        return Err("surface-ext: expected non-empty NBEX sidecar")
      }
      let _ = @engine.decode_sidecar_ext(
        last_base, last_sidecar, @engine.host_cap_all,
      )
      let svg = @engine.nbfp_to_svg_ext(
        last_base, last_sidecar, @engine.host_cap_all,
      )
      if !svg.contains("data-surface-id=") ||
        !svg.contains("data-surface-gen=") ||
        !svg.contains("data-fit=") {
        return Err("surface-ext: SVG missing data-surface-* attributes")
      }
      let insp_snap = match rt_a.capture_inspector_snapshot() {
        Some(s) => s
        None => return Err("surface-ext: missing inspector snapshot")
      }
      let mut surf_nodes = 0
      for nd in insp_snap.nodes {
        if nd.has_surface {
          surf_nodes = surf_nodes + 1
        }
      }
      if surf_nodes < 2 {
        return Err("surface-ext: expected >= 2 InspectorNode.has_surface nodes")
      }

      // Publish new frame on shared surface -> BOTH Peer A and Peer B MUST repaint with 0 extra layout!
      let _ = rt_a.poll_surfaces(surf)
      let _ = rt_b.poll_surfaces(surf)
      let (_, lay_a0, _) = rt_a.stats()
      let (_, lay_b0, _) = rt_b.stats()
      if !surf.publish(s_shared) {
        return Err("surface-ext: mock publish failed")
      }
      let dirty_a = rt_a.poll_surfaces(surf)
      let dirty_b = rt_b.poll_surfaces(surf)
      if !dirty_a || !dirty_b {
        return Err(
          "surface-ext: shared surface publish did not dirty both peers",
        )
      }
      if !(rt_a.frame_with_host_ext([], 2_000UL, shaper, icons, host_a, clip, fn(
          _,
          _,
        ) {
          sub_a = sub_a + 1
          Accepted
        })
        is Some(Accepted)) {
        return Err("surface-ext: Peer A repaint after publish was not Accepted")
      }
      if !(rt_b.frame_with_host_ext([], 2_000UL, shaper, icons, host_b, clip, fn(
          _,
          _,
        ) {
          sub_b = sub_b + 1
          Accepted
        })
        is Some(Accepted)) {
        return Err("surface-ext: Peer B repaint after publish was not Accepted")
      }
      if sub_a != 2 || sub_b != 2 {
        return Err(
          "surface-ext: expected 2 submits per peer after publish (got sub_a=\{sub_a}, sub_b=\{sub_b})",
        )
      }
      let (_, lay_a1, _) = rt_a.stats()
      let (_, lay_b1, _) = rt_b.stats()
      if lay_a1 != lay_a0 || lay_b1 != lay_b0 {
        return Err("surface-ext: poll_surfaces repaint triggered extra layout")
      }
      if rt_a.audit_last_accepted().hard_count() != 0 ||
        rt_b.audit_last_accepted().hard_count() != 0 {
        return Err("surface-ext: non-zero hard audit count")
      }
      Ok((surf_nodes, last_sidecar.length(), sub_a, sub_b, svg))
    } catch {
      err => Err("surface-ext: unexpected raise: \{@debug.to_string(err)}")
    }
  }
  let a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if a != b {
    return Err("surface-ext: non-deterministic replay")
  }
  Ok(
    "NativeBit workbench --script surface-ext: PASS (surface_nodes=\{a.0} sidecar_bytes=\{a.1} sub_a=\{a.2} sub_b=\{a.3} svg_bytes=\{a.4.length()})",
  )
}
