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
/// A replay of a workbench loaded for headless scripts: 1080x700 pt at 2x, the
/// deterministic shaper, the app's own `FrameWork` carrying the script's
/// streams.
pub fn wb_replay(
  wb : Workbench,
  shaper : @engine.DeterministicMetricsShaper,
  width_pt~ : Float = 1080.0,
  height_pt~ : Float = 700.0,
  scale~ : Float = 2.0,
  window_id~ : UInt32 = 0U,
) -> @signal_replay.SignalReplay {
  @signal_replay.SignalReplay::new(
    wb.host(),
    shaper,
    width_pt~,
    height_pt~,
    scale~,
    work=wb.work(),
    window_id~,
  )
}

///|
fn wb_vl_scroll_y(wb : Workbench) -> Double? {
  let scene = wb.driver().scene()
  scene.scroll_offset_d(scene.find_by_key(wb_vl_key)).map(p => p.1)
}

///|
/// Run a built-in workbench script headlessly twice on brand-new workbenches and
/// assert the script's invariants, a clean audit of the last accepted frame and a
/// byte-identical `dump_tree` across the runs.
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
    (String, Workbench, Int32, Int32, Double, @engine.StreamGateStats),
    String,
  ] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let wb = Workbench::load(platform="replay") catch {
      err => return Err("load failed: \{@debug.to_string(err)}")
    }
    let replay = wb_replay(wb, shaper)
    let results = @signal_replay.replay_script(replay, src) catch {
      err => return Err("replay failed: \{@debug.to_string(err)}")
    }
    let scene = wb.driver().scene()
    let discards = replay.discard_ime_count()
    if name == "builtin" || name == "ime-scroll-retry" {
      if results.length() != 7 || results[3] != Some(Retry) {
        return Err("expected 7 frames with Retry at frame 3")
      }
      if discards != 0 {
        return Err("discard_ime_count must be 0 during composition scroll")
      }
      if !wb.editor_text().contains("你好🚀") {
        return Err(
          "expected editor to contain '你好🚀', got '\{wb.editor_text()}'",
        )
      }
      if wb.replace_status() != "diag-2" || wb.append_log() != "[tok0][tok1]" {
        return Err("stream results did not match expected Replace/Append state")
      }
      // Verify caret_y actually moved up when scrolling DOWN during composition
      let geom_ys = replay.ime_geometry().map(r => r.y)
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
      match wb_vl_scroll_y(wb) {
        Some(sy) =>
          if sy != 1_999_000.1 {
            return Err("expected exact Double scroll_y 1_999_000.1, got \{sy}")
          }
        None => return Err("missing VirtualList scroll offset")
      }
      if wb.vl_active() != 2 {
        return Err("expected vl.active == 2 after Down+Down")
      }
      if wb.vl_selected() != 0 {
        return Err("expected vl.selected == 0 after clicking row 0")
      }
    } else if name == "stream-flood" {
      if wb.replace_status() != "r3" ||
        wb.append_log() != "FRESH" ||
        !wb.append_saw_gap() {
        return Err("stream-flood invariant mismatch")
      }
    } else if name == "focus-keymap" {
      if !wb.streams_on() {
        return Err("expected Cmd+Shift+S to toggle streams_on == true")
      }
      if wb.last_command() != wb_cmd_toggle_streams {
        return Err("expected last_command == wb_cmd_toggle_streams")
      }
      let jump_top_id = scene.find_by_key(wb_key("wb-jump-top"))
      if scene.focused_id() != jump_top_id {
        return Err("expected Tab out of roving toolbar to land on wb-jump-top")
      }
    } else if name == "nested-menu" {
      if wb.menu_open() {
        return Err("expected menu to be closed after OutsideClick")
      }
      if wb.vl_active() != 50_000 || wb.jump_row() != 50_000 {
        return Err(
          "expected nested menu submenu action to jump to row 50,000, got active=\{wb.vl_active()}",
        )
      }
      if wb.last_command() != wb_cmd_toggle_menu {
        return Err(
          "expected last_command == wb_cmd_toggle_menu after reopen + OutsideClick",
        )
      }
    } else if name == "cmd-palette-ime" {
      if wb.palette_open() {
        return Err("expected Command Palette to close after Return activation")
      }
      if wb.menu_open() {
        return Err("Cmd+M during active IME composition leaked into menu")
      }
      // 0 discards during composition, and none when the palette input unmounts on Return: its
      // composition was committed first, and Signal discards only a live composition (Elm sent
      // one for every unmounted IME owner). The editor then owns a fresh live session.
      if discards != 0 {
        return Err(
          "expected 0 discard_ime (composition committed before the palette closed), got \{discards}",
        )
      }
      if replay.last_ime_session() == 0U {
        return Err("expected the restored editor to own a live IME session")
      }
      if wb.vl_active() != 50_000 || wb.last_command() != wb_cmd_jump_mid {
        return Err(
          "expected Cmd+K Chinese filter '列表' + Ctrl+N + Return to run Jump Mid (#50,000), got active=\{wb.vl_active()} cmd=\{wb.last_command()}",
        )
      }
      if !wb.editor_focused() {
        return Err("expected restore_focus to return focus to wb-ime-editor")
      }
    } else if name == "theme-hotswap" {
      if wb.dark() {
        return Err("expected final theme to be Light (dark == false)")
      }
      if discards != 0 {
        return Err("expected discard_ime_count == 0 across Theme hot-swaps")
      }
      if !wb.editor().is_composing() {
        return Err(
          "expected editor IME composition to remain active after Theme swap",
        )
      }
      match wb_vl_scroll_y(wb) {
        Some(sy) =>
          if sy != 1_999_000.1 {
            return Err(
              "expected 100k VL scroll_y 1_999_000.1 preserved, got \{sy}",
            )
          }
        None => return Err("missing VirtualList scroll offset after Theme swap")
      }
      let layout_runs = wb.driver().layout_runs()
      // Initial frame (1) + 100k VL bucket convergence (1) + editor composition frame (1) = 3;
      // the 3 AppearanceChanged Theme hot-swaps MUST add 0 layout runs!
      if layout_runs != 3 {
        return Err(
          "expected 0 layout_runs added by AppearanceChanged Theme swaps (total == 3), got total layout_runs=\{layout_runs}",
        )
      }
    } else if name == "spring-motion" {
      if scene.active_spring_count() != 0 {
        return Err(
          "expected all springs converged at end of spring-motion, got active=\{scene.active_spring_count()}",
        )
      }
      if wb.driver().needs_frame() {
        return Err("expected needs_frame() == false after spring convergence")
      }
      let layout_runs = wb.driver().layout_runs()
      let encode_runs = wb.driver().staged_frames()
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
    let audit = replay.audit_last_accepted()
    if audit.stale || audit.hard_count() != 0 {
      return Err("audit_last_accepted failed: \{audit.format_summary()}")
    }
    let sy = wb_vl_scroll_y(wb).unwrap_or(0.0)
    Ok(
      (
        scene.dump_tree(),
        wb,
        discards,
        replay.ime_geometry().length(),
        sy,
        wb.work().stream_stats(),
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
  let (dump_a, wb_a, disc_a, geom_a, sy_a, stats_a) = res_a
  let (dump_b, _, disc_b, geom_b, _, _) = res_b
  if dump_a != dump_b || disc_a != disc_b || geom_a != geom_b {
    return Err("non-deterministic dump_tree between runs")
  }
  Ok(
    "NativeBit workbench --script \{name}: PASS (dump_bytes=\{dump_a.length()} discard_ime=\{disc_a} geom_syncs=\{geom_a} vl_y=\{sy_a} active=\{wb_a.vl_active()} dropped_stale=\{stats_a.dropped_stale} dropped_dup=\{stats_a.dropped_dup} dropped_canceled=\{stats_a.dropped_canceled})",
  )
}
