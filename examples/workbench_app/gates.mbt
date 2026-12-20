///|
/// The physical audit of the last accepted frame against the scene, its sidecar included, plus
/// the check that the IME owner has not escaped into an inert or exiting layer
/// (`SignalReplay::audit_last_accepted`).
pub fn Workbench::audit_last_accepted(self : Workbench) -> @engine.AuditReport {
  let d = self.driver()
  let scene = d.scene()
  let rep = match self.ext.last_accepted() {
    Some((base, Some(sidecar), caps)) =>
      @engine.audit_scene_ext(scene, base, sidecar, caps)
    Some((base, None, caps)) =>
      @engine.audit_scene_ext(scene, base, FixedArray::make(0, b'\x00'), caps)
    None => return @engine.AuditReport::no_accepted_frame()
  }
  match d.ime_owner_id() {
    Some(id) if !rep.stale &&
      scene.has_layer_stack() &&
      id.is_present() &&
      !scene.is_node_interactive_in_stack(id) => {
      let issues = rep.issues.copy()
      issues.push({
        check: OverlayPenetration,
        severity: Hard,
        node: Some(id),
        detail: "active IME owner escaped into inert or exiting overlay layer",
      })
      { ..rep, overlay_status: Hard, issues, }
    }
    _ => rep
  }
}

///|
/// The last accepted frame as SVG, its sidecar drawn when it had one.
pub fn Workbench::last_accepted_svg(self : Workbench) -> String? raise {
  match self.ext.last_accepted() {
    Some((base, Some(sidecar), caps)) =>
      Some(@engine.nbfp_to_svg_ext(base, sidecar, caps))
    Some((base, None, _)) => Some(@engine.nbfp_to_svg(base))
    None => None
  }
}

///|
/// One frame of `host` at `now_ns` with `answer` as the window: the base packet and the
/// sidecar, empty for a frame without one. `None` when nothing was submitted.
pub fn[T : @engine.TextLayoutPort] wb_ext_frame(
  host : @runtime_abi.RuntimeHost,
  shaper : T,
  now_ns : UInt64,
  answer : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
  width_pt~ : Float = 1080.0,
  height_pt~ : Float = 700.0,
  scale~ : Float = 2.0,
) -> @engine.SubmitResult? {
  let d = host.driver()
  d.set_frame_time_ns(now_ns)
  let out = host.flush_ext(
    shaper,
    submit=bytes => {
      match d.staged_ext_packet() {
        Some({ sidecar: Some(sidecar), base, .. }) => answer(base, sidecar)
        _ => answer(bytes, FixedArray::make(0, b'\x00'))
      }
    },
    viewport_w=width_pt,
    viewport_h=height_pt,
    scale~,
  )
  match out {
    Frame(_, r) => r
    Refused(_) => None
  }
}

///|
fn wb_mount_host(host : @runtime_abi.RuntimeHost) -> Result[Unit, String] {
  if host.state() is Loaded {
    let rc = host.mount()
    if rc != 0 {
      return Err("mount failed with \{rc}")
    }
  }
  Ok(())
}

///|
fn wb_opt_bytes_eq(a : FixedArray[Byte]?, b : FixedArray[Byte]?) -> Bool {
  match (a, b) {
    (Some(x), Some(y)) => wb_bytes_eq(x, y)
    (None, None) => true
    _ => false
  }
}

///|
/// Deterministic headless P2.11 verification gate (`--script inspector-ext`):
/// exercises extended frames, rounded clip + R8 icon sidecar, idle zero-submit Inspector
/// materialization, zero-interference Inspector panel clicks & independent text shaping,
/// pure spring `Retry` -> `stale == true`, `NeedIconRefresh` recovery & sticky placeholder
/// fallback + `icon_epoch` restore, and `UnsupportedFeature` sticky downgrade. Signal answers a
/// refusal on the next frame, so an Elm frame that resent inside one call is two frames here,
/// with the same attempts in total.
pub fn run_inspector_ext_script() -> Result[String, String] {
  let run_once = fn() -> Result[(String, UInt32, Int32, Int32), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let icon_port = @engine.DeterministicIconPort::new()
    let wb = Workbench::load(
      platform="headless",
      width=1080.0,
      height=700.0,
      host_caps=@engine.host_cap_all,
      icon_port~,
    ) catch {
      err => return Err("inspector-ext load failed: \{@debug.to_string(err)}")
    }
    if wb_mount_host(wb.host()) is Err(e) {
      return Err("inspector-ext: \{e}")
    }
    let ext = wb.ext()
    let d = wb.driver()
    let frame = (now, answer) => wb_ext_frame(wb.host(), shaper, now, answer)

    // 1. Initial Accepted frame with rounded clip + SF Symbol icon sidecar.
    let mut sc1_len = 0
    let r1 = frame(1_000_000UL, (_b, sc) => {
      sc1_len = sc.length()
      Accepted
    })
    if r1 != Some(Accepted) || sc1_len <= 0 {
      return Err("expected frame 1 Accepted with non-empty NBEX sidecar")
    }
    let audit1 = wb.audit_last_accepted()
    if audit1.stale || audit1.hard_count() != 0 {
      return Err("audit1 failed: \{audit1.format_summary()}")
    }
    let svg1_opt = wb.last_accepted_svg() catch {
      err =>
        return Err("last_accepted_svg_ext failed: \{@debug.to_string(err)}")
    }
    let svg1 = match svg1_opt {
      Some(s) if s.length() > 0 => s
      _ => return Err("expected non-empty last_accepted_svg_ext")
    }
    let frame_id_1 = d.scene().accepted_frame_id()
    let (base_before, sc_before) = match ext.last_accepted() {
      Some((b, sc, _)) => (b, sc)
      None => return Err("missing last_accepted_packet")
    }
    let hit_before = d.scene().hit_test_accepted_ext(120.0, 105.0)

    // 2. Open Inspector on idle clean window -> immediate fresh snapshot with ZERO extra main submit.
    let inspector = @signal_inspector.SignalInspector::new(ext)
    inspector.set_capture(true)
    let snap0 = match inspector.snapshot() {
      Some(s) => s
      None => return Err("expected idle zero-submit initial InspectorSnapshot")
    }
    if snap0.accepted_frame_id != frame_id_1 || snap0.stale {
      return Err("idle InspectorSnapshot frame_id/stale mismatch")
    }
    if d.scene().accepted_frame_id() != frame_id_1 {
      return Err("idle Inspector open unexpectedly advanced main frame_id")
    }
    if snap0.nodes.length() <= 0 {
      return Err("InspectorSnapshot contained 0 nodes")
    }

    // 3. Spin up an independent Inspector panel with its own shaper, click tabs & shape fresh
    //    text -> main bytes & hit-test stay 100% identical.
    let insp_shaper = @engine.DeterministicMetricsShaper::new()
    let panel = InspectorPanel::load(
      platform="headless",
      width=420.0,
      height=620.0,
      snapshot=Some(snap0),
    ) catch {
      err => return Err("inspector panel load failed: \{@debug.to_string(err)}")
    }
    if wb_mount_host(panel.host()) is Err(e) {
      return Err("inspector panel: \{e}")
    }
    let mut panel_packet : FixedArray[Byte]? = None
    let panel_frame = (now : UInt64) => {
      wb_ext_frame(
        panel.host(),
        insp_shaper,
        now,
        (b, _) => {
          panel_packet = Some(b)
          Accepted
        },
        width_pt=420.0,
        height_pt=620.0,
      )
    }
    panel_frame(2_000_000UL) |> ignore
    // Click Tab 1 ("Box & Props").
    let tab1 = match panel.tab_rect(1) {
      Some(r) => r
      None => return Err("Inspector tab 1 is not laid out")
    }
    let pd = panel.driver()
    let (tx, ty) = (tab1.x + tab1.w / 2.0, tab1.y + tab1.h / 2.0)
    pd.push_pointer(tx, ty, Down, now_ns=3_000_000UL, seq_id=1U)
    pd.push_pointer(tx, ty, Up, now_ns=3_000_010UL, seq_id=1U)
    panel_frame(3_100_000UL) |> ignore
    if panel.active_tab() != 1 {
      return Err("expected Inspector click to switch to tab 1")
    }
    if pd.scene().focused_id().is_present() {
      return Err("Inspector panel must stay mouse-only with zero focused node")
    }
    let panel_audit = match panel_packet {
      Some(pkt) => @engine.audit_scene(pd.scene(), pkt)
      None => return Err("Inspector panel submitted no frame")
    }
    if panel_audit.hard_count() != 0 {
      return Err("Inspector audit hard_count != 0")
    }
    // Assert zero interference on main window!
    match ext.last_accepted() {
      Some((b, sc, _)) =>
        if !wb_bytes_eq(base_before, b) || !wb_opt_bytes_eq(sc_before, sc) {
          return Err("Inspector operation perturbed main accepted packets")
        }
      None => return Err("Inspector operation dropped main accepted packet")
    }
    if d.scene().accepted_frame_id() != frame_id_1 {
      return Err("Inspector operation perturbed main frame_id")
    }
    if d.scene().hit_test_accepted_ext(120.0, 105.0) != hit_before {
      return Err("Inspector operation perturbed main hit-test")
    }

    // 4. Close Inspector (clears cache), advance main with a theme toggle (triggers spring),
    //    reopen idle -> latest frame fresh; then pure spring-only Retry -> stale == true!
    inspector.set_capture(false)
    wb.run_command(wb_cmd_toggle_theme)
    let r2 = frame(10_000_000UL, (_, _) => Accepted)
    if r2 != Some(Accepted) {
      return Err("expected theme toggle frame Accepted")
    }
    let frame_id_2 = d.scene().accepted_frame_id()
    inspector.set_capture(true)
    let snap2 = match inspector.snapshot() {
      Some(s) => s
      None => return Err("expected fresh snapshot on reopen after frame 2")
    }
    if snap2.accepted_frame_id != frame_id_2 || snap2.stale {
      return Err("reopen snapshot did not advance to latest fresh frame_id")
    }
    // Pure spring-only Retry (no new user msg) must mark InspectorSnapshot.stale == true.
    let r_retry = frame(26_000_000UL, (_, _) => Retry)
    if r_retry != Some(Retry) {
      return Err("expected pure spring frame to report Retry")
    }
    let snap_stale = match inspector.snapshot() {
      Some(s) => s
      None => return Err("expected a snapshot after the spring Retry")
    }
    if !snap_stale.stale || snap_stale.accepted_frame_id != frame_id_2 {
      return Err("expected stale == true after pure spring Retry")
    }

    // 5. NeedIconRefresh recovery (1st miss) + persistent fallback (2nd miss) + icon_epoch restore.
    let mut nr_attempts = 0
    let nr_answer = (_b : FixedArray[Byte], sc : FixedArray[Byte]) => {
      nr_attempts = nr_attempts + 1
      if nr_attempts == 1 && sc.length() > 0 {
        @engine.SubmitResult::NeedIconRefresh
      } else {
        Accepted
      }
    }
    let r_nr0 = frame(34_000_000UL, nr_answer)
    let r_nr1 = if r_nr0 == Some(NeedIconRefresh) {
      frame(35_000_000UL, nr_answer)
    } else {
      r_nr0
    }
    if r_nr1 != Some(Accepted) ||
      nr_attempts != 2 ||
      ext.effective_caps() != @engine.host_cap_all {
      return Err("single NeedIconRefresh recovery mismatch")
    }
    // Persistent NeedIconRefresh strips icon cap cleanly to placeholder fallback.
    wb.run_command(wb_cmd_toggle_theme)
    let mut nr2_attempts = 0
    let nr2_answer = (_b : FixedArray[Byte], sc : FixedArray[Byte]) => {
      nr2_attempts = nr2_attempts + 1
      if nr2_attempts <= 2 && sc.length() > 0 {
        @engine.SubmitResult::NeedIconRefresh
      } else {
        Accepted
      }
    }
    let mut r_nr2 = frame(42_000_000UL, nr2_answer)
    let mut t_nr2 = 42_000_000UL
    while r_nr2 == Some(NeedIconRefresh) && nr2_attempts < 4 {
      t_nr2 = t_nr2 + 1_000_000UL
      r_nr2 = frame(t_nr2, nr2_answer)
    }
    if r_nr2 != Some(Accepted) ||
      (ext.effective_caps() & @engine.host_cap_r8_icon_atlas) != 0U {
      return Err("persistent NeedIconRefresh did not strip icon cap")
    }
    // Bumping host icon_epoch restores icon capability automatically.
    let _ = icon_port.bump_icon_epoch()
    wb.run_command(wb_cmd_toggle_theme)
    let r_restore = frame(50_000_000UL, (_, _) => Accepted)
    if r_restore != Some(Accepted) ||
      ext.effective_caps() != @engine.host_cap_all {
      return Err("icon_epoch bump did not restore host_cap_r8_icon_atlas")
    }

    // 6. UnsupportedFeature sticky downgrade + single-frame fallback Accepted.
    wb.run_command(wb_cmd_toggle_theme)
    let mut uf_attempts = 0
    let uf_answer = (_b : FixedArray[Byte], sc : FixedArray[Byte]) => {
      uf_attempts = uf_attempts + 1
      if sc.length() > 0 {
        @engine.SubmitResult::UnsupportedFeature
      } else {
        Accepted
      }
    }
    let r_uf0 = frame(58_000_000UL, uf_answer)
    let r_uf = if r_uf0 == Some(UnsupportedFeature) {
      frame(59_000_000UL, uf_answer)
    } else {
      r_uf0
    }
    if r_uf != Some(Accepted) ||
      uf_attempts != 2 ||
      (
        ext.effective_caps() &
        (@engine.host_cap_rounded_clip | @engine.host_cap_r8_icon_atlas)
      ) !=
      0U {
      return Err("UnsupportedFeature sticky downgrade mismatch")
    }

    ext.release_icons()
    Ok((svg1, d.scene().accepted_frame_id(), snap0.nodes.length(), sc1_len))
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
/// Runs twice on fresh workbenches and verifies byte-identical `NBAX` v5 packets, idle zero-submit
/// first-frame materialization, role inference (Button/TextField/TextArea/List/Row/Dialog),
/// inert-background hiding when Cmd+K opens, and double-verified `Press`/`Focus`/`SetValue`.
pub fn run_ax_tree_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, UInt32), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let icon_port = @engine.DeterministicIconPort::new()
    let wb = Workbench::load(
      platform="headless",
      width=1080.0,
      height=700.0,
      host_caps=@engine.host_cap_all,
      icon_port~,
    ) catch {
      err => return Err("ax-tree load failed: \{@debug.to_string(err)}")
    }
    if wb_mount_host(wb.host()) is Err(e) {
      return Err("ax-tree: \{e}")
    }
    let d = wb.driver()
    let frame = (now : UInt64) => {
      wb_ext_frame(wb.host(), shaper, now, (_, _) => Accepted, scale=1.0)
    }

    // 1. Initial Accepted frame with AX still inactive (zero AX allocation cost).
    if frame(1_000_000UL) != Some(Accepted) {
      return Err("expected frame 1 Accepted")
    }
    let enc_before = d.staged_frames()

    // 2. Idle activation: encode the first AX packet with ZERO extra submission!
    let pkt1 = match d.encode_ax_publish_packet_v5(1U) {
      Some(p) => p
      None => return Err("expected zero-submit idle AX packet on activation")
    }
    if d.staged_frames() != enc_before {
      return Err("idle AX activation must not submit an extra frame")
    }
    let dec1 = match @host.decode_nbax_v5(pkt1.bytes) {
      Ok(v) => v
      Err(e) => return Err("decode_nbax_v5 frame 1 failed: \{e}")
    }
    d.ax_published()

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
    let dark_before = wb.dark()
    if !d.push_ax_action_packed(1, theme_btn_pk) {
      return Err("Press on theme button was rejected")
    }
    if wb.dark() == dark_before {
      return Err("Press on theme button did not toggle dark theme")
    }
    if !d.push_ax_action_packed(2, search_pk) {
      return Err("Focus on search TextField was rejected")
    }
    if !d.push_ax_action_packed(3, search_pk, value="AX_QUERY") {
      return Err("SetValue on search TextField was rejected")
    }
    if wb.search_text() != "AX_QUERY" {
      return Err("SetValue did not update controlled search state")
    }

    // 4. Open modal Cmd+K Command Palette -> Dialog exposed, background inert nodes hidden!
    wb.run_command(wb_cmd_open_palette)
    if frame(2_000_000UL) != Some(Accepted) {
      return Err("expected palette frame Accepted")
    }
    let pkt2 = match d.encode_ax_publish_packet_v5(2U) {
      Some(p) => p
      None => return Err("expected AX packet after palette open")
    }
    let dec2 = match @host.decode_nbax_v5(pkt2.bytes) {
      Ok(v) => v
      Err(e) => return Err("decode_nbax_v5 frame 2 failed: \{e}")
    }
    d.ax_published()
    let mut saw_dialog = false
    let mut saw_inert_theme_btn = false
    for nd in dec2.nodes {
      // NBAX v5 names the palette a modal dialog.
      if nd.role is ModalDialog {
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
    if d.push_ax_action_packed(1, theme_btn_pk) {
      return Err("AX Press on inert background button must be rejected")
    }
    if wb.audit_last_accepted().hard_count() != 0 {
      return Err("ax-tree audit hard_count != 0")
    }

    wb.ext().release_icons()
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
/// `--script multi-window-shell`:
/// Pure headless multi-window deterministic gate (dual-Peer + Inspector, NBMN menu wire H2,
/// `DeterministicDialogPort` per-window busy guard & concurrent Open/Save completions, and
/// independent IME state). Native sequenced ledger & mixed-window OS dispatch are verified by
/// `test_f3_key_norm.m` and `--bench-live W7`. A window's `views` are its layout runs.
pub fn run_multi_window_shell_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, Int32, String), String] {
    try {
      let shaper = @engine.DeterministicMetricsShaper::new()
      let icons = @engine.DeterministicIconPort::new()
      let wb_a = Workbench::load(
        platform="headless",
        width=1080.0,
        height=700.0,
        host_caps=@engine.host_cap_all,
        icon_port=icons,
      )
      let wb_b = Workbench::load(
        platform="headless",
        width=900.0,
        height=600.0,
        host_caps=@engine.host_cap_all,
        icon_port=icons,
        var_vl=true,
        dark=false,
      )
      if wb_mount_host(wb_a.host()) is Err(e) {
        return Err("multi-window-shell: Peer A \{e}")
      }
      if wb_mount_host(wb_b.host()) is Err(e) {
        return Err("multi-window-shell: Peer B \{e}")
      }
      let inspector = @signal_inspector.SignalInspector::new(wb_a.ext())
      inspector.set_capture(true)
      let panel = InspectorPanel::load(
        platform="headless",
        width=420.0,
        height=620.0,
      )
      if wb_mount_host(panel.host()) is Err(e) {
        return Err("multi-window-shell: inspector \{e}")
      }
      let accept = (_ : FixedArray[Byte], _ : FixedArray[Byte]) => {
        @engine.SubmitResult::Accepted
      }
      let frame_a = (now : UInt64) => {
        wb_ext_frame(wb_a.host(), shaper, now, accept, scale=1.0)
      }
      let frame_b = (now : UInt64) => {
        wb_ext_frame(
          wb_b.host(),
          shaper,
          now,
          accept,
          width_pt=900.0,
          height_pt=600.0,
          scale=1.0,
        )
      }
      let mut panel_packet : FixedArray[Byte]? = None
      let frame_i = (now : UInt64) => {
        wb_ext_frame(
          panel.host(),
          shaper,
          now,
          (b, _) => {
            panel_packet = Some(b)
            Accepted
          },
          width_pt=420.0,
          height_pt=620.0,
          scale=1.0,
        )
      }

      // 1. Initial Accepted frames for Peer A, Peer B, and Inspector.
      if !(frame_a(1_000UL) is Some(Accepted)) {
        return Err("multi-window-shell: Peer A initial frame failed")
      }
      if !(frame_b(1_000UL) is Some(Accepted)) {
        return Err("multi-window-shell: Peer B initial frame failed")
      }
      match inspector.snapshot() {
        Some(s) => panel.show(Some(s))
        None => return Err("multi-window-shell: missing initial inspector snap")
      }
      if !(frame_i(1_000UL) is Some(Accepted)) {
        return Err("multi-window-shell: Inspector initial frame failed")
      }

      // 2. Native NSMenu bar H2 wire round-trip (Cmd+M remains Runtime-only).
      let bar = wb_native_menu_bar(1UL, true)
      let bar_bytes = @menu_codec.encode_menu_snapshot(bar)
      if @menu_codec.decode_menu_snapshot(bar_bytes) != bar {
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
      //    theme menu command -> Peer A IME MUST stay intact (`discard_ime == 0`).
      let da = wb_a.driver()
      let ed_id = da.scene().find_unique_by_key(wb_editor_key)
      if !ed_id.is_present() {
        return Err("multi-window-shell: missing Peer A editor node")
      }
      let a_ed = match da.scene().abs_rect(ed_id) {
        Some(r) => r
        None => return Err("multi-window-shell: missing Peer A editor rect")
      }
      let ax = a_ed.x + 20.0
      let ay = a_ed.y + 18.0
      da.push_pointer(ax, ay, Down, now_ns=2_000UL, seq_id=1U)
      da.push_pointer(ax, ay, Up, now_ns=2_010UL, seq_id=1U)
      frame_a(2_010UL) |> ignore
      let sess_a = da.ime_session()
      if sess_a == 0U {
        return Err("multi-window-shell: Peer A did not acquire IME session")
      }
      let discards0 = wb_a.editor().buffer().discard_requests()
      da.push_host_key(Window, 45U, 0U, session=sess_a, seq=1UL, chars="n", interps=[
        SetMarkedText(-1, 0, 2, 0, "ni", []),
      ])
      frame_a(2_500UL) |> ignore
      // Interleaved Peer B menu command & frame while Peer A is composing.
      wb_b.run_command(wb_cmd_toggle_theme)
      frame_b(2_600UL) |> ignore
      // Every `DiscardIme` Peer A sent its host so far, driver- or buffer-initiated.
      let host_discards = wb_a
        .host()
        .take_platform_actions()
        .iter()
        .filter(a => a is DiscardIme(_))
        .count()
      if host_discards != 0 ||
        wb_a.editor().buffer().discard_requests() != discards0 ||
        !wb_a.editor().is_composing() {
        return Err("multi-window-shell: Peer B activity disturbed Peer A IME")
      }
      // Commit IME on Peer A cleanly: the platform flags a key that ends a live composition.
      da.push_host_key(Window, 36U, 0U, ime=true, session=sess_a, seq=2UL, interps=[
        InsertText(-1, 0, "你好"),
      ])
      frame_a(2_800UL) |> ignore
      if wb_a.editor().is_composing() {
        return Err("multi-window-shell: Peer A IME commit failed")
      }

      // 4. DeterministicDialogPort: per-window busy guard + dual-Peer concurrent Open(Cancelled) & Save(Selected).
      let dlg = @host.DeterministicDialogPort::new()
      let r1 = match
        dlg.begin_file_dialog(
          1U,
          OpenOne,
          @host.FileDialogSpec::new(title="Open", allowed_extensions=["txt"]),
        ) {
        Ok(id) => id
        Err(e) => return Err("multi-window-shell: open dialog failed: \{e}")
      }
      if !(dlg.begin_file_dialog(
          1U,
          Save,
          @host.FileDialogSpec::new(title="Busy"),
        )
        is Err(_)) {
        return Err("multi-window-shell: expected same-window dialog_busy")
      }
      let r2 = match
        dlg.begin_file_dialog(
          2U,
          Save,
          @host.FileDialogSpec::new(title="Save", default_name="out.txt", allowed_extensions=[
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

      // 5. Refresh Inspector snapshot from Peer A and verify 0 hard audit errors across all 3 windows.
      match inspector.snapshot() {
        Some(s) => panel.show(Some(s))
        None =>
          return Err("multi-window-shell: missing refreshed inspector snap")
      }
      frame_i(3_000UL) |> ignore
      let insp_hard = match panel_packet {
        Some(pkt) =>
          @engine.audit_scene(panel.driver().scene(), pkt).hard_count()
        None => 1
      }
      if wb_a.audit_last_accepted().hard_count() != 0 ||
        wb_b.audit_last_accepted().hard_count() != 0 ||
        insp_hard != 0 {
        return Err("multi-window-shell: non-zero hard audit count")
      }
      let va = da.layout_runs()
      let vb = wb_b.driver().layout_runs()
      let vi = panel.driver().layout_runs()
      let summary = da.scene().dump_tree() +
        "|" +
        wb_b.driver().scene().dump_tree()
      wb_a.ext().release_icons()
      wb_b.ext().release_icons()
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
/// The `(row, offset)` anchor `bundle` records for the variable-height list keyed `key`.
pub fn find_var_vl_anchor_from_bundle(
  bundle : String,
  key : UInt64,
) -> (Int32, Double)? {
  match @signal_persist.decode_persist_bundle(bundle) {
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
/// `--script editor-varlist`: double-click word selection, insert, Cmd+Z / Shift+Cmd+Z in the
/// multiline editor; a variable-height list prepend that keeps its anchor row and offset; a
/// persistence bundle restored into a fresh workbench; zero hard audits.
pub fn run_editor_varlist_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, Int32, String), String] {
    let shaper = @engine.DeterministicMetricsShaper::new()
    let wb = Workbench::load(
      platform="headless",
      width=1080.0,
      height=700.0,
      host_caps=@engine.host_cap_all,
      var_vl=true,
    ) catch {
      err => return Err("editor-varlist: load failed: \{@debug.to_string(err)}")
    }
    if wb_mount_host(wb.host()) is Err(e) {
      return Err("editor-varlist: \{e}")
    }
    let persist = @signal_persist.SignalPersist::new(
      wb.ext(),
      hooks=wb.persist_hooks(),
    )
    let d = wb.driver()
    let frame = (now : UInt64) => {
      wb_ext_frame(wb.host(), shaper, now, (_, _) => Accepted, scale=1.0)
    }
    if !(frame(1_000UL) is Some(Accepted)) {
      return Err("editor-varlist: initial frame failed")
    }
    match wb.var_list() {
      Some(l) => persist.track_var_list(l)
      None => return Err("editor-varlist: missing var list")
    }

    // 1. Focus multiline editor via double-click, insert text, Undo (Cmd+Z), Redo (Shift+Cmd+Z).
    let ed_id = d.scene().find_unique_by_key(wb_editor_key)
    if !ed_id.is_present() {
      return Err("editor-varlist: missing editor node")
    }
    let ed_rect = match d.scene().abs_rect(ed_id) {
      Some(r) => r
      None => return Err("editor-varlist: missing editor rect")
    }
    let ex = ed_rect.x + 24.0
    let ey = ed_rect.y + 18.0
    d.push_pointer(ex, ey, Down, now_ns=2_000_000UL, seq_id=1U)
    d.push_pointer(ex, ey, Up, now_ns=2_010_000UL, seq_id=1U)
    d.push_pointer(ex, ey, Down, now_ns=2_100_000UL, seq_id=2U)
    d.push_pointer(ex, ey, Up, now_ns=2_110_000UL, seq_id=2U)
    frame(2_110_000UL) |> ignore
    let sess = d.ime_session()
    if sess == 0U {
      return Err("editor-varlist: editor failed to focus")
    }
    // Explicitly verify double-click selected the first word ("NativeBit", [0, 9)) rather than caret-only.
    let (sel_s, sel_e) = wb.editor().selection_range()
    if sel_s != 0 || sel_e != 9 {
      return Err(
        "editor-varlist: expected double-click word selection [0, 9), got [\{sel_s}, \{sel_e})",
      )
    }
    let text_before_edit = wb.editor_text()
    d.push_host_key(Window, 0U, 0U, session=sess, seq=1UL, chars="X", interps=[
      InsertText(-1, 0, "XYZ"),
    ])
    frame(3_000_000UL) |> ignore
    let text_after_insert = wb.editor_text()
    if text_after_insert == text_before_edit || !wb.can_undo() {
      return Err("editor-varlist: insert or undo recording failed")
    }
    // Cmd+Z undo
    d.push_host_key(
      Window,
      6U,
      @engine.mod_meta,
      session=sess,
      seq=2UL,
      chars="z",
    )
    frame(4_000_000UL) |> ignore
    if wb.editor_text() != text_before_edit {
      return Err("editor-varlist: Cmd+Z did not restore original text")
    }
    // Shift+Cmd+Z redo
    d.push_host_key(
      Window,
      6U,
      @engine.mod_meta | @engine.mod_shift,
      session=sess,
      seq=3UL,
      chars="Z",
    )
    frame(5_000_000UL) |> ignore
    if wb.editor_text() != text_after_insert {
      return Err("editor-varlist: Shift+Cmd+Z redo mismatch")
    }

    // 2. Variable-height list: scroll down, settle, prepend 50 rows, verify 0 px anchor drift.
    let mut ts = 6_000_000UL
    let settle = () => {
      for _step = 0; _step < 10; _step = _step + 1 {
        ts = ts + 16_000_000UL
        frame(ts) |> ignore
        if !(d.needs_frame() || d.ext_needs_frame()) {
          break
        }
      }
    }
    match wb.var_list() {
      Some(l) => l.scroll_to(2_400.0)
      None => return Err("editor-varlist: missing var list")
    }
    settle()
    let (row_before, off_before) = match
      find_var_vl_anchor_from_bundle(persist.export_bundle(), wb_var_vl_key) {
      Some(a) => a
      None => return Err("editor-varlist: missing var_vl anchor before prepend")
    }
    let content_id_before = wb.st().var_vl_head_id.peek() +
      row_before.to_int64()
    wb.var_prepend(50)
    settle()
    let (row_after, off_after) = match
      find_var_vl_anchor_from_bundle(persist.export_bundle(), wb_var_vl_key) {
      Some(a) => a
      None => return Err("editor-varlist: missing var_vl anchor after prepend")
    }
    let content_id_after = wb.st().var_vl_head_id.peek() + row_after.to_int64()
    if content_id_after != content_id_before {
      return Err(
        "editor-varlist: prepend anchor content drifted (\{content_id_before} -> \{content_id_after})",
      )
    }
    let drift = (off_after - off_before).abs()
    if drift > 1.0e-3 {
      return Err("editor-varlist: prepend visual offset drifted by \{drift}")
    }

    // 3. Persistence bundle export + restore round-trip on a fresh workbench.
    let bundle = persist.export_bundle()
    let wb2 = Workbench::load(
      platform="headless",
      width=1080.0,
      height=700.0,
      host_caps=@engine.host_cap_all,
    ) catch {
      err =>
        return Err("editor-varlist: reload failed: \{@debug.to_string(err)}")
    }
    if wb_mount_host(wb2.host()) is Err(e) {
      return Err("editor-varlist: \{e}")
    }
    let persist2 = @signal_persist.SignalPersist::new(
      wb2.ext(),
      hooks=wb2.persist_hooks(),
    )
    let report = persist2.restore(bundle)
    if report.version_mismatch || !report.app_restored {
      return Err("editor-varlist: persist restore failed")
    }
    wb_ext_frame(
      wb2.host(),
      shaper,
      ts + 16_000_000UL,
      (_, _) => Accepted,
      scale=1.0,
    )
    |> ignore
    if wb.audit_last_accepted().hard_count() != 0 ||
      wb2.audit_last_accepted().hard_count() != 0 {
      return Err("editor-varlist: non-zero hard audit count")
    }
    Ok(
      (
        row_before,
        row_after,
        wb.var_vl_total(),
        wb.editor_text().length(),
        d.scene().dump_tree(),
      ),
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
    return Err("editor-varlist: non-deterministic replay")
  }
  Ok(
    "NativeBit workbench --script editor-varlist: PASS (anchor_row=\{a.0}->\{a.1} var_total=\{a.2} editor_cu=\{a.3} dump_len=\{a.4.length()})",
  )
}

///|
/// `--script surface-ext`:
/// Verifies `NBEX` kind-3 `SurfaceQuad` sidecar encoding & strict validation, multi-window shared
/// `SurfaceRef` dirty repaint via `WorkbenchExt::poll_surfaces` with 0 extra layout runs,
/// `nbfp_to_svg_ext` deterministic `data-surface-*` markup, `InspectorNode.has_surface`, and 0 audits.
pub fn run_surface_ext_script() -> Result[String, String] {
  let run_once = fn() -> Result[(Int32, Int32, Int32, Int32, String), String] {
    try {
      let shaper = @engine.DeterministicMetricsShaper::new()
      let surf = @engine.MockSurfacePort::new()
      let s_shared = surf.create(320, 180)
      let s_priv = surf.create(320, 180)
      let load = (w : Float, h : Float, dark : Bool) => {
        let wb = Workbench::load(
          platform="headless",
          width=w,
          height=h,
          host_caps=@engine.host_cap_all,
          surface_demo=true,
          dark~,
        )
        if wb_mount_host(wb.host()) is Err(e) {
          fail("surface-ext: \{e}")
        }
        wb.set_surface_refs(s_shared, s_priv)
        wb
      }
      let wb_a = load(1080.0, 700.0, true)
      let wb_b = load(960.0, 640.0, false)
      let inspector = @signal_inspector.SignalInspector::new(wb_a.ext())
      inspector.set_capture(true)
      let mut last_base : FixedArray[Byte] = FixedArray::make(0, b'\x00')
      let mut last_sidecar : FixedArray[Byte] = FixedArray::make(0, b'\x00')
      let mut sub_a = 0
      let mut sub_b = 0
      let frame_a = (now : UInt64) => {
        wb_ext_frame(
          wb_a.host(),
          shaper,
          now,
          (base, sidecar) => {
            sub_a = sub_a + 1
            last_base = base
            last_sidecar = sidecar
            Accepted
          },
          scale=1.0,
        )
      }
      let frame_b = (now : UInt64) => {
        wb_ext_frame(
          wb_b.host(),
          shaper,
          now,
          (_, _) => {
            sub_b = sub_b + 1
            Accepted
          },
          width_pt=960.0,
          height_pt=640.0,
          scale=1.0,
        )
      }
      frame_a(1_000UL) |> ignore
      frame_b(1_000UL) |> ignore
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
      let insp_snap = match inspector.snapshot() {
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
      let _ = wb_a.ext().poll_surfaces(surf)
      let _ = wb_b.ext().poll_surfaces(surf)
      let lay_a0 = wb_a.driver().layout_runs()
      let lay_b0 = wb_b.driver().layout_runs()
      if !surf.publish(s_shared) {
        return Err("surface-ext: mock publish failed")
      }
      let dirty_a = wb_a.ext().poll_surfaces(surf)
      let dirty_b = wb_b.ext().poll_surfaces(surf)
      if !dirty_a || !dirty_b {
        return Err(
          "surface-ext: shared surface publish did not dirty both peers",
        )
      }
      if !(frame_a(2_000UL) is Some(Accepted)) {
        return Err("surface-ext: Peer A repaint after publish was not Accepted")
      }
      if !(frame_b(2_000UL) is Some(Accepted)) {
        return Err("surface-ext: Peer B repaint after publish was not Accepted")
      }
      if sub_a != 2 || sub_b != 2 {
        return Err(
          "surface-ext: expected 2 submits per peer after publish (got sub_a=\{sub_a}, sub_b=\{sub_b})",
        )
      }
      if wb_a.driver().layout_runs() != lay_a0 ||
        wb_b.driver().layout_runs() != lay_b0 {
        return Err("surface-ext: poll_surfaces repaint triggered extra layout")
      }
      if wb_a.audit_last_accepted().hard_count() != 0 ||
        wb_b.audit_last_accepted().hard_count() != 0 {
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
