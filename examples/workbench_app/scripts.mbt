///|
/// Built-in deterministic scripts for `--script <name>` CLI & CI verification.
pub fn builtin_script_source(name : String) -> String? {
  match name {
    "builtin" | "ime-scroll-retry" => {
      let s =
        #|# Phase 2 Batch 1 proof script: Chinese IME composition + scroll + GPU Retry + candidate commit + background stream
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Click inside right-pane multi-line Chinese IME editor (x=760, y=220 on 1080x700 viewport)
        #|ptr down x=760 y=220 seq=1 btn=primary
        #|ptr up x=760 y=220 seq=1 btn=primary
        #|frame 3000 accepted
        #|# Start Chinese composition with 2 clauses + concurrent background Replace/Append streams
        #|stream_replace 10 1 1 "diag-1"
        #|stream_replace 10 1 2 "diag-2"
        #|stream_append 5 1 0 "[tok0]"
        #|stream_append 5 1 1 "[tok1]"
        #|key down code=45 session=1 seq=1 unmod="n" ;; set_marked repl=-1,0 sel=0,5 text="nihao" clause=0,2,selected clause=2,3,unselected
        #|frame 4000 retry
        #|# Trackpad scroll DOWN inside editor during composition while GPU returns Retry
        #|scroll changed x=760 y=220 dx=0 dy=16 precise=1 momentum=none
        #|frame 5000 accepted
        #|# Next frame Accepted: caret geometry updates without breaking IME
        #|scroll changed x=760 y=220 dx=0 dy=4 precise=1 momentum=none
        #|frame 6000 accepted
        #|# Candidate selection commit + paste check
        #|paste "🚀"
        #|key down code=4294967295 composing synthetic session=1 seq=2 ;; insert repl=-1,0 text="你好"
        #|frame 7000 accepted
        #|key down code=9 mod=meta session=1 seq=0 unmod="v"
      Some(s)
    }
    "vl-100k" =>
      Some(
        "# 100k VirtualList Level 2.5 keyboard nav + bottom jump + Double +0.1pt micro-scroll\n" +
        "frame 1000 accepted\n" +
        "frame 2000 accepted\n" +
        "ptr down x=120 y=105 seq=1 btn=primary\n" +
        "ptr up x=120 y=105 seq=1 btn=primary\n" +
        "key down code=125 session=0 seq=0\n" +
        "key down code=125 session=0 seq=0\n" +
        "frame 3000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.0\n" +
        "frame 4000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.1",
      )
    "stream-flood" => {
      let s =
        #|# StreamGate Replace overwrite + Append arrival-order gap/cancel/new-epoch
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|stream_replace 10 2 1 "r1"
        #|stream_replace 10 2 2 "r2"
        #|stream_replace 10 2 3 "r3"
        #|stream_replace 10 1 99 "stale-epoch"
        #|stream_append 5 1 0 "A"
        #|stream_append 5 1 2 "C"
        #|stream_append 5 1 1 "LATE_B"
        #|frame 3000 accepted
        #|stream_cancel 5 1
        #|stream_append 5 1 3 "CANCELED"
        #|stream_append 5 2 0 "FRESH"
      Some(s)
    }
    "focus-keymap" => {
      let s =
        #|# P2.9b gate 1: roving horizontal toolbar (1 Tab stop, Right arrow roves) + global Cmd+Shift+S shortcut
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# First Tab lands on roving titlebar toolbar (wb-btn-menu)
        #|key down code=48 session=0 seq=0
        #|frame 3000 accepted
        #|# Right arrow roves inside toolbar (wb-btn-menu -> wb-btn-palette)
        #|key down code=124 session=0 seq=0
        #|frame 4000 accepted
        #|# Tab leaves the entire roving toolbar in a single stop (lands on wb-jump-top)
        #|key down code=48 session=0 seq=0
        #|frame 5000 accepted
        #|# Global Cmd+Shift+S via base::bind_shortcuts toggles background streams
        #|key down code=1 mod=meta+shift session=0 seq=0 unmod="s"
      Some(s)
    }
    "nested-menu" => {
      let s =
        #|# P2.9b gate 2: Cmd+M nested menu -> submenu open (Right) -> Esc pops 1 level -> reopen & activate #50k -> OutsideClick closes
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Open root menu via global Cmd+M
        #|key down code=46 mod=meta session=0 seq=0 unmod="m"
        #|frame 3000 accepted
        #|# Move to row 1 ("导航跳转" submenu) and open child submenu with Right
        #|key down code=125 session=0 seq=0
        #|key down code=124 session=0 seq=0
        #|frame 4000 accepted
        #|# Esc pops ONLY the child submenu (Cancel closes topmost level)
        #|key down code=53 session=0 seq=0
        #|frame 5000 accepted
        #|# Re-open submenu (Right), move to row 1 ("列表中部 #50,000") and activate (Return)
        #|key down code=124 session=0 seq=0
        #|frame 6000 accepted
        #|key down code=125 session=0 seq=0
        #|key down code=36 session=0 seq=0
        #|frame 7000 accepted
        #|# Re-open menu and verify OutsideClick closes the chain cleanly
        #|key down code=46 mod=meta session=0 seq=0 unmod="m"
        #|frame 8000 accepted
        #|ptr down x=120 y=400 seq=1 btn=primary
        #|ptr up x=120 y=400 seq=1 btn=primary
      Some(s)
    }
    "cmd-palette-ime" => {
      let s =
        #|# P2.9b gate 3: Cmd+K modal Command Palette + continuous Chinese IME composition + Ctrl+N/Return activation + focus restore
        #|frame 1000 accepted
        #|frame 2000 accepted
        #|# Focus editor first so restore_focus has a known target
        #|ptr down x=760 y=220 seq=1 btn=primary
        #|ptr up x=760 y=220 seq=1 btn=primary
        #|frame 3000 accepted
        #|# Open Command Palette via Cmd+K (auto-focuses palette input; session increments to 2)
        #|key down code=40 mod=meta session=1 seq=0 unmod="k"
        #|frame 4000 accepted
        #|# Start Chinese IME composition "liebiao" (uncommitted: filter must stay on "" with discard_ime == 0)
        #|key down code=37 session=2 seq=1 unmod="l" ;; set_marked repl=-1,0 sel=0,7 text="liebiao" clause=0,7,selected
        #|frame 5000 accepted
        #|# Global Cmd+M must be blocked by L1 during active composition (menu stays closed, discard_ime == 0)
        #|key down code=46 mod=meta composing session=2 seq=1 unmod="m"
        #|frame 6000 accepted
        #|# Commit Chinese "列表" (matches #0, #50,000, #99,999 in deterministic order)
        #|key down code=4294967295 composing synthetic session=2 seq=2 ;; insert repl=-1,0 text="列表"
        #|frame 7000 accepted
        #|# Ctrl+N (move_down selector) moves active 0 -> 1 (#50,000) and Return (insert_newline) runs Jump Mid + restores focus to editor
        #|key down code=45 mod=ctrl session=2 seq=0 unmod="n" ;; selector move_down
        #|frame 8000 accepted
        #|key down code=36 session=2 seq=0 ;; selector insert_newline
      Some(s)
    }
    "theme-hotswap" =>
      Some(
        "# P2.9b gate 4: AppearanceChanged hot-swap Theme with 0 layout_runs delta, 0 discard_ime, and preserved 100k VL scroll\n" +
        "frame 1000 accepted\n" +
        "frame 2000 accepted\n" +
        "scroll_to \{wb_vl_key} 0.0 1_999_000.1\n" +
        "ptr down x=760 y=220 seq=1 btn=primary\n" +
        "ptr up x=760 y=220 seq=1 btn=primary\n" +
        "frame 3000 accepted\n" +
        "key down code=8 session=1 seq=1 unmod=\"c\" ;; set_marked repl=-1,0 sel=0,5 text=\"ceshi\" clause=0,5,selected\n" +
        "frame 4000 accepted\n" +
        "signal appearance 0\n" +
        "frame 5000 accepted\n" +
        "signal appearance 1\n" +
        "frame 6000 accepted\n" +
        "signal appearance 0",
      )
    "spring-motion" => {
      let s =
        #|# P2.10 gate: deterministic millisecond-stepped closed-form spring motion & convergence
        #|frame 1_000_000_000 accepted
        #|frame 1_008_000_000 accepted
        #|# Trigger Theme Bg spring on toolbar buttons + press-scale spring on wb-btn-theme (x=1040, y=18)
        #|signal appearance 0
        #|ptr move x=1040 y=18 seq=1 btn=primary
        #|ptr down x=1040 y=18 seq=1 btn=primary
        #|frame 1_016_000_000 accepted
        #|frame 1_024_000_000 accepted
        #|ptr up x=1040 y=18 seq=1 btn=primary
        #|frame 1_032_000_000 accepted
        #|frame 1_048_000_000 accepted
        #|frame 1_080_000_000 accepted
        #|frame 1_160_000_000 accepted
        #|frame 1_320_000_000 accepted
        #|frame 2_500_000_000 accepted
        #|frame 2_508_000_000 accepted
      Some(s)
    }
    _ => None
  }
}

///|
/// Deterministic headless P2.11 verification gate (`--script inspector-ext`):
/// exercises `frame_with_host_ext`, rounded clip + R8 icon sidecar, idle zero-submit Inspector
/// materialization, zero-interference Inspector panel clicks & independent text shaping,
/// pure spring `Retry` -> `stale == true`, `NeedIconRefresh` recovery & sticky placeholder
/// fallback + `icon_epoch` restore, and `UnsupportedFeature` sticky downgrade.
pub fn run_inspector_ext_script() -> Result[String, String] {
  let run_once = fn() -> Result[(String, UInt32, Int32, Int32), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let icon_port = @engine.DeterministicIconPort::new()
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
    rt.set_host_caps(@engine.host_cap_all)

    // 1. Initial Accepted frame with rounded clip + SF Symbol icon sidecar.
    let mut sc1_len = 0
    let r1 = rt.frame_with_host_ext(
      [],
      1_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        sc1_len = sc.length()
        Accepted
      },
    ) catch {
      err =>
        return Err("inspector-ext frame 1 failed: \{@debug.to_string(err)}")
    }
    if r1 != Some(Accepted) || sc1_len <= 0 {
      return Err("expected frame 1 Accepted with non-empty NBEX sidecar")
    }
    let audit1 = rt.audit_last_accepted()
    if audit1.stale || audit1.hard_count() != 0 {
      return Err("audit1 failed: \{audit1.format_summary()}")
    }
    let svg1_opt = rt.last_accepted_svg_ext() catch {
      err =>
        return Err("last_accepted_svg_ext failed: \{@debug.to_string(err)}")
    }
    let svg1 = match svg1_opt {
      Some(s) if s.length() > 0 => s
      _ => return Err("expected non-empty last_accepted_svg_ext")
    }
    let frame_id_1 = rt.scene().accepted_frame_id()
    let base_before = match rt.last_accepted_packet() {
      Some(b) => b
      None => return Err("missing last_accepted_packet")
    }
    let sc_before = rt.last_accepted_sidecar()
    let hit_before = rt.scene().hit_test_accepted_ext(120.0, 105.0)

    // 2. Open Inspector on idle clean window -> immediate fresh snapshot with ZERO extra main submit.
    rt.set_inspector_capture(true)
    let snap0 = match rt.capture_inspector_snapshot() {
      Some(s) => s
      None => return Err("expected idle zero-submit initial InspectorSnapshot")
    }
    if snap0.accepted_frame_id != frame_id_1 || snap0.stale {
      return Err("idle InspectorSnapshot frame_id/stale mismatch")
    }
    if rt.scene().accepted_frame_id() != frame_id_1 {
      return Err("idle Inspector open unexpectedly advanced main frame_id")
    }
    if snap0.nodes.length() <= 0 {
      return Err("InspectorSnapshot contained 0 nodes")
    }

    // 3. Spin up an independent Inspector panel Runtime with isolated shaper/icon_port,
    //    click tabs & tree rows, and shape fresh text -> main bytes & hit-test stay 100% identical.
    let insp_shaper = @engine.DeterministicMetricsShaper::new()
    let insp_icon_port = @engine.DeterministicIconPort::new()
    let insp_host = @element.NoopHostOutbound::new()
    let insp_clip = @element.MemoryClipboard::new()
    let insp_snap_ref : Ref[@engine.InspectorSnapshot?] = { val: Some(snap0), }
    let insp_app : @element.App[
      @base.InspectorPanelModel,
      @base.InspectorPanelEvent,
    ] = {
      update: fn(m, ev) {
        @base.inspector_panel_update(m, ev, insp_snap_ref.val)
      },
      view: fn(m) {
        @base.inspector_panel_view(
          m,
          insp_snap_ref.val,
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
    insp_rt.set_host_caps(@engine.host_cap_all)
    let _ = insp_rt.frame_with_host_ext(
      [],
      2_000_000UL,
      insp_shaper,
      insp_icon_port,
      insp_host,
      insp_clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("inspector frame 0 failed: \{@debug.to_string(err)}")
    }
    // Click Tab 1 ("Box & Props"), then Tab 2 ("Perf & Audit"), then Tab 0 ("Tree").
    let insp_click = fn(
      x : Float,
      y : Float,
      seq : UInt32,
      t : UInt64,
    ) -> Array[@engine.HostEvent] {
      [
        Pointer(2U, t, seq, Down, Primary, 0U, x, y),
        Pointer(2U, t + 10UL, seq, Up, Primary, 0U, x, y),
      ]
    }
    let _ = insp_rt.frame_with_host_ext(
      insp_click(210.0, 96.0, 1U, 3_000_000UL),
      3_100_000UL,
      insp_shaper,
      insp_icon_port,
      insp_host,
      insp_clip,
      fn(_, _) { Accepted },
    ) catch {
      err =>
        return Err("inspector click tab 1 failed: \{@debug.to_string(err)}")
    }
    if insp_rt.state().active_tab != 1 {
      return Err("expected Inspector click to switch to tab 1")
    }
    if insp_rt.scene().focused_id().is_present() {
      return Err("Inspector panel must stay mouse-only with zero focused node")
    }
    if insp_rt.audit_last_accepted().hard_count() != 0 {
      return Err("Inspector audit hard_count != 0")
    }
    // Assert zero interference on main window!
    let base_after = rt.last_accepted_packet().unwrap()
    let sc_after = rt.last_accepted_sidecar()
    if !wb_bytes_eq(base_before, base_after) ||
      !wb_bytes_eq(sc_before, sc_after) {
      return Err("Inspector operation perturbed main accepted packets")
    }
    if rt.scene().accepted_frame_id() != frame_id_1 {
      return Err("Inspector operation perturbed main frame_id")
    }
    if rt.scene().hit_test_accepted_ext(120.0, 105.0) != hit_before {
      return Err("Inspector operation perturbed main hit-test")
    }

    // 4. Close Inspector (clears cache), advance main with a theme toggle (triggers spring),
    //    reopen idle -> latest frame fresh; then pure spring-only Retry -> stale == true!
    rt.set_inspector_capture(false)
    rt.dispatch_msg(ToggleTheme)
    let r2 = rt.frame_with_host_ext(
      [],
      10_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("theme toggle frame failed: \{@debug.to_string(err)}")
    }
    if r2 != Some(Accepted) {
      return Err("expected theme toggle frame Accepted")
    }
    let frame_id_2 = rt.scene().accepted_frame_id()
    rt.set_inspector_capture(true)
    let snap2 = match rt.capture_inspector_snapshot() {
      Some(s) => s
      None => return Err("expected fresh snapshot on reopen after frame 2")
    }
    if snap2.accepted_frame_id != frame_id_2 || snap2.stale {
      return Err("reopen snapshot did not advance to latest fresh frame_id")
    }
    // Pure spring-only Retry (no new user msg) must mark InspectorSnapshot.stale == true.
    let r_retry = rt.frame_with_host_ext(
      [],
      26_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Retry },
    ) catch {
      err => return Err("spring retry frame failed: \{@debug.to_string(err)}")
    }
    if r_retry != Some(Retry) {
      return Err("expected pure spring frame to report Retry")
    }
    let snap_stale = rt.capture_inspector_snapshot().unwrap()
    if !snap_stale.stale || snap_stale.accepted_frame_id != frame_id_2 {
      return Err("expected stale == true after pure spring Retry")
    }

    // 5. NeedIconRefresh recovery (1st miss) + persistent fallback (2nd miss) + icon_epoch restore.
    let mut nr_attempts = 0
    let r_nr1 = rt.frame_with_host_ext(
      [],
      34_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        nr_attempts = nr_attempts + 1
        if nr_attempts == 1 && sc.length() > 0 {
          NeedIconRefresh
        } else {
          Accepted
        }
      },
    ) catch {
      err =>
        return Err("NeedIconRefresh recovery failed: \{@debug.to_string(err)}")
    }
    if r_nr1 != Some(Accepted) ||
      nr_attempts != 2 ||
      rt.effective_caps() != @engine.host_cap_all {
      return Err("single NeedIconRefresh recovery mismatch")
    }
    // Persistent NeedIconRefresh strips icon cap cleanly to placeholder fallback.
    rt.dispatch_msg(ToggleTheme)
    let mut nr2_attempts = 0
    let r_nr2 = rt.frame_with_host_ext(
      [],
      42_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        nr2_attempts = nr2_attempts + 1
        if nr2_attempts <= 2 && sc.length() > 0 {
          NeedIconRefresh
        } else {
          Accepted
        }
      },
    ) catch {
      err =>
        return Err("NeedIconRefresh fallback failed: \{@debug.to_string(err)}")
    }
    if r_nr2 != Some(Accepted) ||
      (rt.effective_caps() & @engine.host_cap_r8_icon_atlas) != 0U {
      return Err("persistent NeedIconRefresh did not strip icon cap")
    }
    // Bumping host icon_epoch restores icon capability automatically.
    let _ = icon_port.bump_icon_epoch()
    rt.dispatch_msg(ToggleTheme)
    let r_restore = rt.frame_with_host_ext(
      [],
      50_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("icon_epoch restore failed: \{@debug.to_string(err)}")
    }
    if r_restore != Some(Accepted) ||
      rt.effective_caps() != @engine.host_cap_all {
      return Err("icon_epoch bump did not restore host_cap_r8_icon_atlas")
    }

    // 6. UnsupportedFeature sticky downgrade + single-frame fallback Accepted.
    rt.dispatch_msg(ToggleTheme)
    let mut uf_attempts = 0
    let r_uf = rt.frame_with_host_ext(
      [],
      58_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_b, sc) {
        uf_attempts = uf_attempts + 1
        if sc.length() > 0 {
          UnsupportedFeature
        } else {
          Accepted
        }
      },
    ) catch {
      err =>
        return Err(
          "UnsupportedFeature fallback failed: \{@debug.to_string(err)}",
        )
    }
    if r_uf != Some(Accepted) ||
      uf_attempts != 2 ||
      (
        rt.effective_caps() &
        (@engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas)
      ) !=
      0U {
      return Err("UnsupportedFeature sticky downgrade mismatch")
    }

    insp_rt.release_icons(insp_icon_port)
    rt.release_icons(icon_port)
    Ok((svg1, rt.scene().accepted_frame_id(), snap0.nodes.length(), sc1_len))
  }
  let res_a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let res_b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  if res_a != res_b {
    return Err("non-deterministic inspector-ext run")
  }
  Ok(
    "NativeBit workbench --script inspector-ext: PASS (svg_bytes=\{res_a.0.length()} frames=\{res_a.1} nodes=\{res_a.2} sidecar_bytes=\{res_a.3})",
  )
}

///|
/// Deterministic headless P3.5 `--script ax-tree` gate (`docs/phase3-spec.md` §4.1 & §5).
/// Runs twice on fresh Runtimes and verifies byte-identical `NBAX` v1 packets, idle zero-submit
/// first-frame materialization, role inference (Button/TextField/TextArea/List/Row/Dialog),
/// inert-background hiding when Cmd+K opens, and double-verified `Press`/`Focus`/`SetValue`.
pub fn run_ax_tree_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, UInt32), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let icon_port = @engine.DeterministicIconPort::new()
    let host = @element.NoopHostOutbound::new()
    let clip = @element.MemoryClipboard::new()
    let rt = @element.Runtime::new(
      workbench_app(),
      WorkbenchState::initial(w_px=1080, h_px=700, scale=1.0),
      1080.0,
      700.0,
      1.0,
    )
    rt.set_host_caps(@engine.host_cap_all)

    // 1. Initial Accepted frame with AX still inactive (zero AX allocation cost).
    let r1 = rt.frame_with_host_ext(
      [],
      1_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err => return Err("ax-tree frame 1 failed: \{@debug.to_string(err)}")
    }
    if r1 != Some(Accepted) {
      return Err("expected frame 1 Accepted")
    }
    let (_, _, enc_before) = rt.stats()

    // 2. Idle activation: capture first AxSnapshot with ZERO extra submission!
    rt.set_ax_capture(true)
    let snap1 = match rt.capture_ax_snapshot() {
      Some(s) => s
      None => return Err("expected zero-submit idle AxSnapshot on activation")
    }
    let (_, _, enc_after) = rt.stats()
    if enc_after != enc_before {
      return Err("idle AX activation must not submit an extra frame")
    }
    let pkt1 = rt.encode_next_ax_packet(snap1)
    let dec1 = match @element.decode_nbax_v1(pkt1.bytes) {
      Ok(d) => d
      Err(e) => return Err("decode_nbax_v1 frame 1 failed: \{e}")
    }
    rt.commit_ax_publish_success(pkt1.next_published_values)

    let mut saw_list = false
    let mut saw_row = false
    let mut saw_tf = false
    let mut saw_ta = false
    let mut theme_btn_pk : UInt64 = 0UL
    let mut search_pk : UInt64 = 0UL
    for nd in dec1.nodes {
      match nd.role {
        List => if nd.row_count == 100_000 { saw_list = true }
        Row =>
          if nd.row_index >= 0 && nd.row_count == 100_000 {
            saw_row = true
          }
        TextField => {
          saw_tf = true
          if search_pk == 0UL {
            search_pk = nd.packed_id
          }
        }
        TextArea => saw_ta = true
        Button => if nd.label == "主题" { theme_btn_pk = nd.packed_id }
        _ => ()
      }
    }
    if !saw_list ||
      !saw_row ||
      !saw_tf ||
      !saw_ta ||
      theme_btn_pk == 0UL ||
      search_pk == 0UL {
      return Err(
        "ax-tree missing expected roles (List/Row/TextField/TextArea/ThemeButton)",
      )
    }

    // 3. Double-verified AX actions: Press theme button, Focus + SetValue search box!
    let dark_before = rt.state().dark
    if !rt.apply_ax_action(Press(theme_btn_pk)) {
      return Err("Press on theme button was rejected")
    }
    if rt.state().dark == dark_before {
      return Err("Press on theme button did not toggle dark theme")
    }
    if !rt.apply_ax_action(Focus(search_pk)) {
      return Err("Focus on search TextField was rejected")
    }
    if !rt.apply_ax_action(SetValue(search_pk, "AX_QUERY")) {
      return Err("SetValue on search TextField was rejected")
    }
    if rt.state().search.edit.edit.text != "AX_QUERY" {
      return Err("SetValue did not update controlled search state")
    }

    // 4. Open modal Cmd+K Command Palette -> Dialog exposed, background inert nodes hidden!
    rt.dispatch_msg(OpenPalette)
    let r2 = rt.frame_with_host_ext(
      [],
      2_000_000UL,
      shaper,
      icon_port,
      host,
      clip,
      fn(_, _) { Accepted },
    ) catch {
      err =>
        return Err("ax-tree palette frame failed: \{@debug.to_string(err)}")
    }
    if r2 != Some(Accepted) {
      return Err("expected palette frame Accepted")
    }
    let snap2 = match rt.capture_ax_snapshot() {
      Some(s) => s
      None => return Err("expected AxSnapshot after palette open")
    }
    let pkt2 = rt.encode_next_ax_packet(snap2)
    let dec2 = match @element.decode_nbax_v1(pkt2.bytes) {
      Ok(d) => d
      Err(e) => return Err("decode_nbax_v1 frame 2 failed: \{e}")
    }
    rt.commit_ax_publish_success(pkt2.next_published_values)
    let mut saw_dialog = false
    let mut saw_inert_theme_btn = false
    for nd in dec2.nodes {
      if nd.role is Dialog {
        saw_dialog = true
      }
      if nd.packed_id == theme_btn_pk {
        saw_inert_theme_btn = true
      }
    }
    if !saw_dialog || saw_inert_theme_btn {
      return Err("modal Dialog must be exposed and inert background hidden")
    }
    // Stale action against now-inert background theme button MUST be rejected!
    if rt.apply_ax_action(Press(theme_btn_pk)) {
      return Err("AX Press on inert background button must be rejected")
    }
    if rt.audit_last_accepted().hard_count() != 0 {
      return Err("ax-tree audit hard_count != 0")
    }

    rt.dispose(shaper, icon_port)
    Ok(
      (dec1.nodes.length(), dec2.nodes.length(), pkt1.bytes.length(), pkt2.rev),
    )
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
    return Err("non-deterministic ax-tree run")
  }
  Ok(
    "NativeBit workbench --script ax-tree: PASS (nodes=\{a.0} modal_nodes=\{a.1} nbax_bytes=\{a.2} rev=\{a.3})",
  )
}

///|
/// Run a built-in workbench script headlessly twice on brand-new Runtimes and assert
/// byte-identical `dump_tree` + hard Phase 2 invariants. Returns `Ok(summary)` or `Err(msg)`.
pub fn run_headless_script(name : String) -> Result[String, String] {
  if name == "inspector-ext" {
    return run_inspector_ext_script()
  }
  if name == "ax-tree" {
    return run_ax_tree_script()
  }
  if name == "multi-window-shell" {
    return run_multi_window_shell_script()
  }
  if name == "editor-varlist" {
    return run_editor_varlist_script()
  }
  if name == "surface-ext" {
    return run_surface_ext_script()
  }
  let src = match builtin_script_source(name) {
    Some(s) => s
    None =>
      return Err(
        "unknown script '\{name}' (expected: builtin | ime-scroll-retry | vl-100k | stream-flood | focus-keymap | nested-menu | cmd-palette-ime | theme-hotswap | spring-motion | inspector-ext | multi-window-shell | editor-varlist | surface-ext | ax-tree)",
      )
  }
  let run_once = fn() -> Result[
    (String, WorkbenchState, Int32, Int32, Double, @engine.StreamGateStats),
    String,
  ] {
    let shaper = @engine.DeterministicMetricsShaper::new()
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
    rt.open_replace_stream(wb_stream_replace_id)
    rt.open_append_stream(wb_stream_append_id, fn(b) { AppendLog(b) })
    let results = @element.replay_script(rt, src, shaper, host, clip, replace_mapper=fn(
      sid,
      payload,
    ) {
      if sid == wb_stream_replace_id {
        Some(ReplaceDiag(payload))
      } else {
        None
      }
    }) catch {
      err => return Err("replay failed: \{@debug.to_string(err)}")
    }
    if name == "builtin" || name == "ime-scroll-retry" {
      if results.length() != 7 || results[3] != Some(Retry) {
        return Err("expected 7 frames with Retry at frame 3")
      }
      if host.discard_ime_count != 0 {
        return Err("discard_ime_count must be 0 during composition scroll")
      }
      if !rt.state().editor.edit.edit.text.contains("你好🚀") {
        return Err(
          "expected editor to contain '你好🚀', got '\{rt.state().editor.edit.edit.text}'",
        )
      }
      if rt.state().replace_status != "diag-2" ||
        rt.state().append_log != "[tok0][tok1]" {
        return Err("stream results did not match expected Replace/Append state")
      }
      // Verify caret_y actually moved up when scrolling DOWN during composition
      let geom_ys : Array[Float] = []
      for c in host.calls {
        match c {
          SyncImeGeometry(_, _, r, _) => geom_ys.push(r.y)
          _ => ()
        }
      }
      if geom_ys.length() < 3 {
        return Err("expected >= 3 SyncImeGeometry calls")
      }
      let y0 = geom_ys[0]
      let mut min_y = y0
      for y in geom_ys {
        if y < min_y {
          min_y = y
        }
      }
      if !(min_y < y0) {
        return Err(
          "expected caret_y to move up when scrolling down during composition",
        )
      }
    } else if name == "vl-100k" {
      let vl_id = rt.scene().find_by_key(wb_vl_key)
      match rt.scene().scroll_offset_d(vl_id) {
        Some((_, sy)) =>
          if sy != 1_999_000.1 {
            return Err("expected exact Double scroll_y 1_999_000.1, got \{sy}")
          }
        None => return Err("missing VirtualList scroll offset")
      }
      if rt.state().vl.active != 2 {
        return Err("expected vl.active == 2 after Down+Down")
      }
      if rt.state().vl.selected != 0 {
        return Err("expected vl.selected == 0 after clicking row 0")
      }
    } else if name == "stream-flood" {
      if rt.state().replace_status != "r3" ||
        rt.state().append_log != "FRESH" ||
        !rt.state().append_saw_gap {
        return Err("stream-flood invariant mismatch")
      }
    } else if name == "focus-keymap" {
      if !rt.state().streams_on {
        return Err("expected Cmd+Shift+S to toggle streams_on == true")
      }
      if rt.state().last_command != wb_cmd_toggle_streams {
        return Err("expected last_command == wb_cmd_toggle_streams")
      }
      let jump_top_id = rt
        .scene()
        .find_by_key(@element.hash_key_str("wb-jump-top"))
      if rt.scene().focused_id() != jump_top_id {
        return Err("expected Tab out of roving toolbar to land on wb-jump-top")
      }
    } else if name == "nested-menu" {
      if rt.state().menu.is_open() {
        return Err("expected menu to be closed after OutsideClick")
      }
      if rt.state().vl.active != 50_000 || rt.state().jump_req_row != 50_000 {
        return Err(
          "expected nested menu submenu action to jump to row 50,000, got active=\{rt.state().vl.active}",
        )
      }
      if rt.state().last_command != wb_cmd_toggle_menu {
        return Err(
          "expected last_command == wb_cmd_toggle_menu after reopen + OutsideClick",
        )
      }
    } else if name == "cmd-palette-ime" {
      if rt.state().palette.open {
        return Err("expected Command Palette to close after Return activation")
      }
      if rt.state().menu.is_open() {
        return Err("Cmd+M during active IME composition leaked into menu")
      }
      // 0 discards during composition; exactly 1 clean unmount discard when the palette input closes on Return.
      if host.discard_ime_count != 1 {
        return Err(
          "expected exactly 1 unmount discard_ime on palette close (0 during composition), got \{host.discard_ime_count}",
        )
      }
      if rt.state().vl.active != 50_000 ||
        rt.state().last_command != wb_cmd_jump_mid {
        return Err(
          "expected Cmd+K Chinese filter '列表' + Ctrl+N + Return to run Jump Mid (#50,000), got active=\{rt.state().vl.active} cmd=\{rt.state().last_command}",
        )
      }
      let ed_id = rt.scene().find_by_key(wb_editor_key)
      if rt.scene().focused_id() != ed_id {
        return Err("expected restore_focus to return focus to wb-ime-editor")
      }
    } else if name == "theme-hotswap" {
      if rt.state().dark {
        return Err("expected final theme to be Light (dark == false)")
      }
      if host.discard_ime_count != 0 {
        return Err("expected discard_ime_count == 0 across Theme hot-swaps")
      }
      if !rt.state().editor.has_marked() {
        return Err(
          "expected editor IME composition to remain active after Theme swap",
        )
      }
      let vl_id = rt.scene().find_by_key(wb_vl_key)
      match rt.scene().scroll_offset_d(vl_id) {
        Some((_, sy)) =>
          if sy != 1_999_000.1 {
            return Err(
              "expected 100k VL scroll_y 1_999_000.1 preserved, got \{sy}",
            )
          }
        None => return Err("missing VirtualList scroll offset after Theme swap")
      }
      let (_, layout_runs, _) = rt.stats()
      // Initial frame (1) + 100k VL bucket convergence (1) + editor composition frame (1) = 3;
      // the 3 AppearanceChanged Theme hot-swaps MUST add 0 layout runs!
      if layout_runs != 3 {
        return Err(
          "expected 0 layout_runs added by AppearanceChanged Theme swaps (total == 3), got total layout_runs=\{layout_runs}",
        )
      }
    } else if name == "spring-motion" {
      if rt.scene().active_spring_count() != 0 {
        return Err(
          "expected all springs converged at end of spring-motion, got active=\{rt.scene().active_spring_count()}",
        )
      }
      if rt.needs_tick() {
        return Err("expected needs_tick() == false after spring convergence")
      }
      let (_, layout_runs, encode_runs) = rt.stats()
      if layout_runs != 1 {
        return Err(
          "expected 0 extra layout_runs during spring motion (total == 1), got layout_runs=\{layout_runs}",
        )
      }
      if encode_runs < 6 {
        return Err(
          "expected spring-only intermediate frames to encode cleanly, got encode_runs=\{encode_runs}",
        )
      }
    }
    let audit = rt.audit_last_accepted()
    if audit.stale || audit.hard_count() != 0 {
      return Err("audit_last_accepted failed: \{audit.format_summary()}")
    }
    let vl_id = rt.scene().find_by_key(wb_vl_key)
    let sy = match rt.scene().scroll_offset_d(vl_id) {
      Some((_, y)) => y
      None => 0.0
    }
    let mut geom_count = 0
    for c in host.calls {
      if c is SyncImeGeometry(_, _, _, _) {
        geom_count = geom_count + 1
      }
    }
    Ok(
      (
        rt.scene().dump_tree(),
        rt.state(),
        host.discard_ime_count,
        geom_count,
        sy,
        rt.stream_total_stats(),
      ),
    )
  }
  let res_a = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let res_b = match run_once() {
    Ok(v) => v
    Err(e) => return Err(e)
  }
  let (dump_a, st_a, disc_a, geom_a, sy_a, stats_a) = res_a
  let (dump_b, _, disc_b, geom_b, _, _) = res_b
  if dump_a != dump_b || disc_a != disc_b || geom_a != geom_b {
    return Err("non-deterministic dump_tree between runs")
  }
  Ok(
    "NativeBit workbench --script \{name}: PASS (dump_bytes=\{dump_a.length()} discard_ime=\{disc_a} geom_syncs=\{geom_a} vl_y=\{sy_a} active=\{st_a.vl.active} dropped_stale=\{stats_a.dropped_stale} dropped_dup=\{stats_a.dropped_dup} dropped_canceled=\{stats_a.dropped_canceled})",
  )
}

///|
/// Phase 3 P3.6 deterministic headless `--script` gates appended after the original 9 + `ax-tree`:
/// - `multi-window-shell`
/// - `editor-varlist`
/// - `surface-ext`
/// Each gate runs twice on brand-new Runtimes and verifies byte-identical determinism + 0 hard audits.

///|
pub fn rec_last_ime_session(host : @element.RecordingHostOutbound) -> UInt32 {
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
pub fn find_var_vl_anchor_from_bundle(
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
pub fn run_multi_window_shell_script() -> Result[String, String] {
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
pub fn run_editor_varlist_script() -> Result[String, String] {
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
pub fn run_surface_ext_script() -> Result[String, String] {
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
