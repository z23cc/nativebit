///|
/// Explicit admission status for `post_stream_append_status`, distinguishing legitimate gate
/// drops (stale/duplicate/canceled) from buffer byte-cap backpressure.
#derive(Eq, Debug)
pub(all) enum StreamPostResult {
  Accepted
  Dropped
  Backpressured
}

///|
priv enum ScrollTarget {
  ByKey(UInt64)
  RevealActive(@engine.StableId)
  RevealText(@engine.StableId)
  ByCommand(UInt64, UInt64) // (command id, target key)
}

///|
let append_chunk_overhead_bytes : Int32 = 16

///|
fn append_chunk_cost(s : String) -> Int32 {
  s.length() * 2 + append_chunk_overhead_bytes
}

///|
/// Coalesced per-frame batch emitted for an `Append` stream (`docs/phase2-spec.md` §4).
#derive(Eq, Debug)
pub(all) struct AppendBatch {
  epoch : UInt64
  text : String
  first_seq : UInt64
  last_seq : UInt64
  reset : Bool
  missing_before : Bool
}

///|
/// Single-pipeline UI runtime tying `App[State, Msg]` to `@engine.FrameArena`
/// and `@engine.Scene` (`docs/phase1-spec.md` §2.4 & `docs/phase2-spec.md` §2/§3/§4/§5).

///|
/// Authoritative per-frame scroll anchor intent for a variable-height VirtualList.
priv enum VarVlFrameAnchor {
  RowAnchor(Int32, Double) // Keep row at visual offset `-off` across height measurements/splices
  PixelAnchor(Double) // Keep explicit absolute scroll_y (keyless gap or explicit request_scroll)
  RevealRow(Int32, Bool) // Pin ActiveDescendant revealed row to top (`true`) or bottom (`false`)
  RestoreRow(Int32, Double) // Explicit PersistSlice restore (takes precedence over BottomAnchor)
}

///|
/// Per-list Runtime state for variable-height `VirtualList` (`docs/phase3-spec.md` §3.2).
priv struct VarVlRuntimeState {
  index : @engine.VarHeightIndex
  mut last_applied_rev : UInt32
  mut pinned_bottom : Bool
  mut last_anchor_row : Int32
  mut last_anchor_off : Double
  mut last_anchor_content_key : UInt64
  mut frame_anchor : VarVlFrameAnchor?
  mut unconverged : Bool
  mut last_settled_sy : Double
}

///|
pub struct Runtime[State, Msg] {
  priv app : App[State, Msg]
  priv frame_task : ((State) -> Msg?)?
  priv mut state : State
  priv arena : @engine.FrameArena
  priv scene : @engine.Scene
  // `pending_actions` matches the latest lowered Scene; `accepted_actions` matches
  // the last `Accepted` hit-test snapshot and is promoted ONLY on `SubmitResult::Accepted`.
  priv mut pending_actions : ActionTable[Msg]
  priv mut accepted_actions : ActionTable[Msg]
  priv mut captured_msg : Msg?
  priv mut drag : DragSession[Msg]?
  priv mut swallowed_pointer_seq : UInt32
  priv mut pending_overlay_recheck : Bool
  priv mut viewport_w_pt : Float
  priv mut viewport_h_pt : Float
  priv mut scale_factor : Float
  priv mut clear_color : @nb.Color
  priv mut occluded : Bool
  priv mut window_focused : Bool
  priv tooltip_keys : Array[UInt64]
  priv mut tooltip_visible : UInt64
  priv tooltip_suppressed : Array[UInt64]
  // P2.2: Monotonic per-window IME session & dual-channel outbound sync tracking
  priv mut ime_owner : @engine.StableId
  priv mut ime_session_id : UInt32
  priv mut ime_confirmed_seq : UInt64
  priv mut ime_edit_gen : UInt64
  priv mut ime_revealed_gen : UInt64
  priv mut last_synced_model : (
    Bool,
    UInt32,
    UInt64,
    String,
    Int32,
    Int32,
    Int32,
    Int32,
  )?
  priv mut last_synced_geom : (UInt32, Int32, @nb.Rect, Bool)?
  priv mut last_cursor : CursorKind
  priv mut text_reveal_tokens : Map[UInt64, UInt64]
  priv pending_scroll_requests : Array[(ScrollTarget, Double, Double)]
  // P2.3: Dual-mode background StreamGate host (user-first drain in ascending stream_id order)
  priv stream_gate : @engine.StreamGate
  priv replace_pending : Map[UInt32, (UInt64, UInt64, Msg)]
  priv append_handlers : Map[UInt32, (AppendBatch) -> Msg]
  priv append_pending : Map[UInt32, Array[(UInt64, UInt64, String)]]
  priv mut append_pending_bytes : Int32
  priv mut max_append_pending_bytes : Int32
  priv mut view_runs : Int32
  priv mut layout_runs : Int32
  priv mut encode_runs : Int32
  priv mut last_accepted_packet : FixedArray[Byte]?
  // P2.8: Optional hot-restart / PersistSlice hooks & pending restore state
  priv mut persist_hooks : PersistHooks[State]?
  priv mut pending_persist : PendingPersistRestore?
  priv mut last_restore_report : PersistRestoreReport?
  // Reusable frame-local working maps (cleared per frame to avoid 2 Map allocations every tick)
  priv work_map : Map[UInt64, @engine.TextEditState]
  priv list_active_work : Map[UInt64, Int32]
  // P2.11 capability negotiation, bounded fallback, icon cache, and frozen Inspector snapshot
  priv mut host_caps : UInt32
  priv mut effective_caps : UInt32
  // P4.0 shell/input capability negotiation & host primary editing modifier (kept distinct from NBEX render caps)
  priv mut shell_caps : UInt32
  priv mut primary_mod : UInt32
  priv mut icon_cap_downgraded_by_refresh : Bool
  priv mut unsupported_feature_halted : Bool
  priv mut last_submit_rejected : Bool
  priv mut last_accepted_sidecar : FixedArray[Byte]
  // The eager `Accepted`-boundary capture, held as the function `set_inspector_capture`
  // installed rather than as a flag. `Scene::capture_inspector_snapshot` reaches the whole
  // audit and NBFP decoder stack, so a statically reachable call site linked it into every
  // app whether or not that app ever turns the Inspector on. Behind an `Option` the call
  // lives inside `set_inspector_capture`'s body, which is only instantiated for an app that
  // actually calls it.
  priv mut inspector_capture : ((FixedArray[Byte], FixedArray[Byte], UInt32) -> @engine.InspectorSnapshot)?
  priv mut last_accepted_inspector_snapshot : @engine.InspectorSnapshot?
  priv icon_cache : Map[String, @engine.IconMetrics]
  priv mut cached_icon_epoch : UInt32
  // P3.4: Per-consumer observed offscreen surface revisions (`SurfaceRef::pack() -> rev`)
  priv last_seen_surface_rev : Map[UInt64, UInt64]
  // P3.1: Idempotent teardown latch freezing subsequent allocations after `Runtime::dispose`
  priv mut disposed : Bool
  // P3.3a: IME composition entry baseline keyed by `(stable_key(owner), ime_session_id)` for
  // single-record `ImeCommit` emission across all commit/cancel/blur-commit exit paths.
  priv mut ime_base : (UInt64, UInt32, @engine.TextEditState)?
  // P3.3a: Built-in multi-click & granularity drag tracker (zero `Pointer` wire changes).
  priv mut double_click_interval_ns : UInt64
  priv mut click_last_ns : UInt64
  priv mut click_last_x : Float
  priv mut click_last_y : Float
  priv mut click_last_target : @engine.StableId
  priv mut click_count : Int32
  priv mut click_granularity : Int32 // 0 = Char, 1 = Word, 2 = Paragraph
  priv mut click_anchor_range : (Int32, Int32)
  // P3.3b: Variable-height VirtualList adaptive Fenwick states & continuation tick latch.
  priv var_vl_states : Map[UInt64, VarVlRuntimeState]
  priv mut var_vl_unconverged : Bool
  // P3.5: On-demand NSAccessibility metadata, frozen snapshot, and committed host value baseline.
  priv mut pending_ax_by_pk : Map[UInt64, AxData]
  priv mut accepted_ax_by_pk : Map[UInt64, AxData]
  priv mut pending_ax_max_role : UInt32
  priv mut accepted_ax_max_role : UInt32
  priv mut pending_ax_v5 : Bool
  priv mut accepted_ax_v5 : Bool
  priv mut ax_capture : Bool
  priv mut last_accepted_ax_snapshot : AxSnapshot?
  priv mut accepted_ax_bindings : Map[UInt64, (Int32, Int32, UInt32)]
  priv mut last_published_ax_values : Map[UInt64, String]
  priv mut ax_rev_counter : UInt32
  // P5.2: Optional application command driver installed by `enable_commands`. The drive
  // function receives the runtime and state as arguments so neither forms a reference cycle.
  priv mut commands : (
    CommandDriver,
    (Runtime[State, Msg], CommandDriver) -> Unit,
  )?
}

///|
/// `frame_task` selects at most one message per render, after input. The selector
/// must be pure and cheap because `needs_tick` also queries it. Do bounded work
/// in `update` and return None from the selector when cancelled or complete.
pub fn[State, Msg] Runtime::new(
  app : App[State, Msg],
  initial_state : State,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  scale_factor : Float,
  clear_color~ : @nb.Color = @nb.Color::rgb(16, 18, 24),
  frame_task? : (State) -> Msg?,
) -> Runtime[State, Msg] {
  let clean_scale = @nb.sanitize_float(scale_factor)
  {
    app,
    frame_task,
    state: initial_state,
    arena: @engine.FrameArena::new(),
    scene: @engine.Scene::new(),
    pending_actions: { entries: [], has_var_vl: false, reveal_targets: [], },
    accepted_actions: { entries: [], has_var_vl: false, reveal_targets: [], },
    captured_msg: None,
    drag: None,
    swallowed_pointer_seq: 0U,
    pending_overlay_recheck: false,
    viewport_w_pt: @nb.sanitize_float(viewport_w_pt),
    viewport_h_pt: @nb.sanitize_float(viewport_h_pt),
    scale_factor: if clean_scale > 0.0 {
      clean_scale
    } else {
      1.0
    },
    clear_color,
    occluded: false,
    window_focused: true,
    tooltip_keys: [],
    tooltip_visible: 0UL,
    tooltip_suppressed: [],
    ime_owner: @engine.StableId::invalid(),
    ime_session_id: 0U,
    ime_confirmed_seq: 0UL,
    ime_edit_gen: 0UL,
    ime_revealed_gen: 0UL,
    last_synced_model: None,
    last_synced_geom: None,
    last_cursor: Arrow,
    text_reveal_tokens: Map([]),
    pending_scroll_requests: [],
    stream_gate: @engine.StreamGate::new(),
    replace_pending: Map([]),
    append_handlers: Map([]),
    append_pending: Map([]),
    append_pending_bytes: 0,
    max_append_pending_bytes: 4 * 1024 * 1024,
    view_runs: 0,
    layout_runs: 0,
    encode_runs: 0,
    last_accepted_packet: None,
    persist_hooks: None,
    pending_persist: None,
    last_restore_report: None,
    work_map: Map([]),
    list_active_work: Map([]),
    host_caps: @engine.host_cap_none,
    effective_caps: @engine.host_cap_none,
    shell_caps: shell_cap_macos_default,
    primary_mod: @engine.mod_meta,
    icon_cap_downgraded_by_refresh: false,
    unsupported_feature_halted: false,
    last_submit_rejected: false,
    last_accepted_sidecar: FixedArray::make(0, b'\x00'),
    inspector_capture: None,
    last_accepted_inspector_snapshot: None,
    icon_cache: Map([]),
    cached_icon_epoch: 0U,
    last_seen_surface_rev: Map([]),
    disposed: false,
    ime_base: None,
    double_click_interval_ns: 500_000_000UL,
    click_last_ns: 0UL,
    click_last_x: 0.0,
    click_last_y: 0.0,
    click_last_target: @engine.StableId::invalid(),
    click_count: 0,
    click_granularity: 0,
    click_anchor_range: (0, 0),
    var_vl_states: Map([]),
    var_vl_unconverged: false,
    pending_ax_by_pk: Map([]),
    accepted_ax_by_pk: Map([]),
    pending_ax_max_role: 0U,
    accepted_ax_max_role: 0U,
    pending_ax_v5: false,
    accepted_ax_v5: false,
    ax_capture: false,
    last_accepted_ax_snapshot: None,
    accepted_ax_bindings: Map([]),
    last_published_ax_values: Map([]),
    ax_rev_counter: 0U,
    commands: None,
  }
}

///|
/// Configure the double/triple-click time window in nanoseconds (e.g. from macOS
/// `NSEvent.doubleClickInterval`, or a fixed value in deterministic headless tests).
pub fn[State, Msg] Runtime::set_double_click_interval_ns(
  self : Runtime[State, Msg],
  interval_ns : UInt64,
) -> Unit {
  if interval_ns > 0UL {
    self.double_click_interval_ns = interval_ns
  }
}

///|
fn[State, Msg] Runtime::reset_click_tracker(self : Runtime[State, Msg]) -> Unit {
  self.click_count = 0
  self.click_granularity = 0
  self.click_last_target = @engine.StableId::invalid()
  self.click_anchor_range = (0, 0)
}

///|
pub fn[State, Msg] Runtime::state(self : Runtime[State, Msg]) -> State {
  self.state
}

///|
pub fn[State, Msg] Runtime::scene(self : Runtime[State, Msg]) -> @engine.Scene {
  self.scene
}

///|
fn clone_packet_bytes(src : FixedArray[Byte]) -> FixedArray[Byte] {
  let n = src.length()
  let dst = FixedArray::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    dst[i] = src[i]
  }
  dst
}

///|
/// Return a defensive copy of the NBFP v1 binary packet from the most recent
/// `SubmitResult::Accepted` frame so caller mutations cannot corrupt stored audit/SVG state.
pub fn[State, Msg] Runtime::last_accepted_packet(
  self : Runtime[State, Msg],
) -> FixedArray[Byte]? {
  match self.last_accepted_packet {
    Some(pkt) => Some(clone_packet_bytes(pkt))
    None => None
  }
}

///|
/// Return a defensive copy of the `NBEX` v1 sidecar bytes from the most recent `Accepted` frame.
pub fn[State, Msg] Runtime::last_accepted_sidecar(
  self : Runtime[State, Msg],
) -> FixedArray[Byte] {
  clone_packet_bytes(self.last_accepted_sidecar)
}

///|
/// Configure host-supported rendering capabilities (`host_cap_rounded_clip`, `host_cap_r8_icon_atlas`).
/// Resets `effective_caps` to `caps` and clears any prior `unsupported_feature_halted` latch.
pub fn[State, Msg] Runtime::set_host_caps(
  self : Runtime[State, Msg],
  caps : UInt32,
) -> Unit {
  let was_halted = self.unsupported_feature_halted
  let changed = self.host_caps != caps || self.effective_caps != caps
  self.host_caps = caps
  self.effective_caps = caps
  self.icon_cap_downgraded_by_refresh = false
  self.unsupported_feature_halted = false
  if changed || was_halted {
    self.scene.mark_dirty(@engine.dirty_paint)
  }
}

///|
pub fn[State, Msg] Runtime::effective_caps(
  self : Runtime[State, Msg],
) -> UInt32 {
  self.effective_caps
}

///|
/// Configure host-declared shell & input capabilities (`shell_cap_*`, `docs/phase4-spec.md` §1.3).
pub fn[State, Msg] Runtime::set_shell_caps(
  self : Runtime[State, Msg],
  caps : UInt32,
) -> Unit {
  if self.shell_caps != caps {
    self.shell_caps = caps
    self.scene.mark_dirty(@engine.dirty_view)
  }
}

///|
pub fn[State, Msg] Runtime::shell_caps(self : Runtime[State, Msg]) -> UInt32 {
  self.shell_caps
}

///|
/// Whether the last accepted view uses a v2 or newer role. This is independent of
/// on-demand AX capture and ignores candidate frames rejected by the host.
pub fn[State, Msg] Runtime::requires_nbax_v2(
  self : Runtime[State, Msg],
) -> Bool {
  self.accepted_ax_max_role > ax_role_max_v1
}

///|
/// True when the last accepted view uses a v3 or newer role.
pub fn[State, Msg] Runtime::requires_nbax_v3(
  self : Runtime[State, Msg],
) -> Bool {
  self.accepted_ax_max_role > ax_role_max_v2
}

///|
pub fn[State, Msg] Runtime::requires_nbax_v4(
  self : Runtime[State, Msg],
) -> Bool {
  self.accepted_ax_max_role > ax_role_max_v3
}

///|
/// True when the last accepted view uses the `ErrorMessage` role or declares `ax_invalid`, so a
/// v5 host would publish error semantics an older one cannot carry. Unlike v2..v4 this is
/// advisory: below v5 both degrade silently rather than failing the publish, because a host
/// without a v5 bridge still has to render a view that declares an error.
pub fn[State, Msg] Runtime::requires_nbax_v5(
  self : Runtime[State, Msg],
) -> Bool {
  self.accepted_ax_v5
}

///|
/// Configure the host's primary editing modifier (`@engine.mod_meta` on macOS, `@engine.mod_ctrl` on Windows).
/// Invalid values fall back to `@engine.mod_meta`.
pub fn[State, Msg] Runtime::set_primary_mod(
  self : Runtime[State, Msg],
  mod_bit : UInt32,
) -> Unit {
  self.primary_mod = if mod_bit == @engine.mod_ctrl {
    @engine.mod_ctrl
  } else {
    @engine.mod_meta
  }
}

///|
pub fn[State, Msg] Runtime::primary_mod(self : Runtime[State, Msg]) -> UInt32 {
  self.primary_mod
}

///|
/// Enable or disable eager `Accepted`-boundary `InspectorSnapshot` capture (default `false` for
/// zero-alloc closed-Inspector 120Hz frames). Disabling immediately clears any cached snapshot.
pub fn[State, Msg] Runtime::set_inspector_capture(
  self : Runtime[State, Msg],
  enabled : Bool,
) -> Unit {
  if enabled {
    let scene = self.scene
    self.inspector_capture = Some((base, sidecar, caps) => {
      scene.capture_inspector_snapshot(base, sidecar, caps, stale=false)
    })
  } else {
    self.inspector_capture = None
    self.last_accepted_inspector_snapshot = None
  }
}

///|
/// Cheap O(1) zero-allocation freshness token `(accepted_frame_id, is_stale)` for throttling
/// Inspector panel refreshes without copying snapshot arrays before a push is due.
pub fn[State, Msg] Runtime::inspector_snapshot_token(
  self : Runtime[State, Msg],
) -> (UInt32, Bool) {
  (
    self.scene.accepted_frame_id(),
    self.scene.is_mutated_since_accept() || self.last_submit_rejected,
  )
}

///|
/// Return the immutable frozen `InspectorSnapshot` for the last `Accepted` frame (`docs/phase2-p211-inspector-spec.md` §5.1):
/// - Cache hit with matching `accepted_frame_id`: returns snapshot with live `stale = mutated || last_submit_rejected`.
/// - Cache miss on an already-clean idle window (`accepted_frame_id > 0`): materializes read-only with zero extra submission.
/// - Dirty/rejected/pre-first-frame cache miss: returns `None` so Inspector shows an explicit waiting state.
pub fn[State, Msg] Runtime::capture_inspector_snapshot(
  self : Runtime[State, Msg],
) -> @engine.InspectorSnapshot? {
  let acc_fid = self.scene.accepted_frame_id()
  let is_stale = self.scene.is_mutated_since_accept() ||
    self.last_submit_rejected
  match self.last_accepted_inspector_snapshot {
    Some(snap) if snap.accepted_frame_id == acc_fid =>
      return Some(snap.with_stale(is_stale))
    _ => ()
  }
  if acc_fid > 0U && !is_stale {
    let base_pkt = match self.last_accepted_packet {
      Some(p) => p
      None => FixedArray::make(0, b'\x00')
    }
    let snap = self.scene.capture_inspector_snapshot(
      base_pkt,
      self.last_accepted_sidecar,
      self.host_caps,
      stale=false,
    )
    if self.inspector_capture is Some(_) {
      self.last_accepted_inspector_snapshot = Some(snap)
      return Some(snap.clone(stale=false))
    }
    return Some(snap)
  }
  None
}

///|
/// Release all cached icon handles owned by this `Runtime` (e.g. on window teardown).
pub fn[State, Msg, P : @engine.IconPort] Runtime::release_icons(
  self : Runtime[State, Msg],
  icon_port : P,
) -> Unit {
  for _, m in self.icon_cache {
    icon_port.release_icon(m.icon_id, m.icon_epoch)
  }
  self.icon_cache.clear()
}

///|
/// Returns `true` once `Runtime::dispose` has permanently torn down this runtime.
pub fn[State, Msg] Runtime::is_disposed(self : Runtime[State, Msg]) -> Bool {
  self.disposed
}

///|
/// Idempotently release all host shapes and icons owned by this `Runtime` without bumping
/// any shared resource-domain epoch, and freeze subsequent frame allocations (`docs/phase3-spec.md` §2.1).
pub fn[State, Msg, T : @engine.TextLayoutPort, P : @engine.IconPort] Runtime::dispose(
  self : Runtime[State, Msg],
  shaper : T,
  icon_port : P,
) -> Unit {
  if self.disposed {
    return
  }
  self.disposed = true
  self.drag = None
  self.disable_commands()
  self.scene.release_all_shapes(shaper)
  self.release_icons(icon_port)
  self.last_accepted_inspector_snapshot = None
  // Drops the installed capture with the snapshot it produced, so a disposed runtime holds
  // no closure over its scene.
  self.inspector_capture = None
  self.last_seen_surface_rev.clear()
  self.text_reveal_tokens.clear()
  self.pending_scroll_requests.clear()
  self.pending_ax_by_pk.clear()
  self.accepted_ax_by_pk.clear()
  self.pending_ax_max_role = 0U
  self.accepted_ax_max_role = 0U
  self.pending_ax_v5 = false
  self.accepted_ax_v5 = false
  self.tooltip_keys.clear()
  self.tooltip_visible = 0UL
  self.tooltip_suppressed.clear()
  self.ax_capture = false
  self.last_accepted_ax_snapshot = None
  self.accepted_ax_bindings.clear()
  self.last_published_ax_values.clear()
}

///|
/// Poll all mounted offscreen surfaces against this `Runtime`'s private observed revision map
/// (`docs/phase3-spec.md` §3.3.3). Call BEFORE `needs_tick()` / `frame_with_host_ext` on every
/// active window so multiple windows sharing one `SurfaceRef` independently mark `dirty_paint`
/// (zero layout!) on publish, resize, or destroy.
pub fn[State, Msg, S : @engine.SurfacePort] Runtime::poll_surfaces(
  self : Runtime[State, Msg],
  surface_port : S,
) -> Bool {
  if self.disposed {
    return false
  }
  let active = self.scene.active_surface_refs()
  if active.is_empty() {
    if !self.last_seen_surface_rev.is_empty() {
      self.last_seen_surface_rev.clear()
    }
    return false
  }
  let live_pks : Map[UInt64, Bool] = Map([])
  let mut changed = false
  for pair in active {
    let (_, sref) = pair
    if !sref.is_valid() {
      continue
    }
    let pk = sref.pack()
    if live_pks.contains(pk) {
      continue
    }
    live_pks[pk] = true
    let rev = surface_port.revision(sref)
    match self.last_seen_surface_rev.get(pk) {
      Some(prev) if prev == rev => ()
      _ => {
        self.last_seen_surface_rev[pk] = rev
        changed = true
      }
    }
  }
  let dead : Array[UInt64] = []
  for pk, _ in self.last_seen_surface_rev {
    if !live_pks.contains(pk) {
      dead.push(pk)
    }
  }
  for dk in dead {
    self.last_seen_surface_rev.remove(dk)
  }
  if changed && (self.effective_caps & @engine.host_cap_offscreen_surface) != 0U {
    self.scene.mark_dirty(@engine.dirty_paint)
    return true
  }
  false
}

///|
/// Run the 6 physical invariant checks against the last `Accepted` packet + sidecar and current `Scene`,
/// including P2.8 IME owner containment check against active overlay `inert_floor` / `Exiting`.
pub fn[State, Msg] Runtime::audit_last_accepted(
  self : Runtime[State, Msg],
) -> @engine.AuditReport {
  match self.last_accepted_packet {
    Some(pkt) => {
      let rep = @engine.audit_scene_ext(
        self.scene,
        pkt,
        self.last_accepted_sidecar,
        self.host_caps,
      )
      if !rep.stale &&
        self.scene.has_layer_stack() &&
        self.ime_owner.is_present() &&
        !self.scene.is_node_interactive_in_stack(self.ime_owner) {
        let issues = rep.issues.copy()
        issues.push({
          check: OverlayPenetration,
          severity: Hard,
          node: Some(self.ime_owner),
          detail: "active IME owner escaped into inert or exiting overlay layer",
        })
        { ..rep, overlay_status: Hard, issues, }
      } else {
        rep
      }
    }
    None => @engine.AuditReport::no_accepted_frame()
  }
}

///|
/// Export deterministic physical-pixel SVG for the last `Accepted` NBFP v1 packet.
pub fn[State, Msg] Runtime::last_accepted_svg(
  self : Runtime[State, Msg],
) -> String? raise @engine.PacketDecodeError {
  match self.last_accepted_packet {
    Some(pkt) => Some(@engine.nbfp_to_svg(pkt))
    None => None
  }
}

///|
/// Export capability-aware deterministic physical-pixel SVG for the last `Accepted` packet + sidecar.
pub fn[State, Msg] Runtime::last_accepted_svg_ext(
  self : Runtime[State, Msg],
) -> String? raise @engine.SidecarDecodeError {
  match self.last_accepted_packet {
    Some(pkt) =>
      Some(
        @engine.nbfp_to_svg_ext(pkt, self.last_accepted_sidecar, self.host_caps),
      )
    None => None
  }
}

///|
pub fn[State, Msg] Runtime::is_occluded(self : Runtime[State, Msg]) -> Bool {
  self.occluded
}

///|
pub fn[State, Msg] Runtime::ime_session_id(
  self : Runtime[State, Msg],
) -> UInt32 {
  self.ime_session_id
}

///|
pub fn[State, Msg] Runtime::ime_confirmed_seq(
  self : Runtime[State, Msg],
) -> UInt64 {
  self.ime_confirmed_seq
}

///|
pub fn[State, Msg] Runtime::has_pending_streams(
  self : Runtime[State, Msg],
) -> Bool {
  !self.replace_pending.is_empty() || !self.append_pending.is_empty()
}

///|
/// Read-only diagnostic query: current adaptive mean row estimate (`est_pt`) of a variable-height VL.
pub fn[State, Msg] Runtime::var_vl_est_pt(
  self : Runtime[State, Msg],
  list_key : UInt64,
) -> Double? {
  match self.var_vl_states.get(list_key) {
    Some(vst) => Some(vst.index.est_pt())
    None => None
  }
}

///|
/// Read-only diagnostic query: number of measured rows in a variable-height VL's Fenwick index.
pub fn[State, Msg] Runtime::var_vl_measured_count(
  self : Runtime[State, Msg],
  list_key : UInt64,
) -> Int32? {
  match self.var_vl_states.get(list_key) {
    Some(vst) => Some(vst.index.measured_count())
    None => None
  }
}

///|
pub fn[State, Msg] Runtime::needs_tick(self : Runtime[State, Msg]) -> Bool {
  !self.disposed &&
  !self.occluded &&
  !self.unsupported_feature_halted &&
  (
    self.scene.has_active_scroll_inertia() ||
    self.scene.has_pending_scroll_settle() ||
    !self.pending_scroll_requests.is_empty() ||
    self.has_pending_streams() ||
    self.commands_due() ||
    self.pending_overlay_recheck ||
    self.var_vl_unconverged ||
    // A change inside a Relayout Boundary deliberately leaves `dirty_layout` clear and is
    // owed an in-place re-placement instead, so the queue has to be asked directly.
    self.scene.needs_layout() ||
    // `dirty_hit` records that the frozen `accepted_hits` snapshot is stale, not that a new
    // frame is owed: every change that needs presenting also raises paint / layout / scroll.
    (self.scene.dirty_flags() & @engine.dirty_hit.lnot()) != 0U ||
    self.scene.has_active_springs() ||
    (self.frame_task is Some(select) && select(self.state) is Some(_))
  )
}

///|
pub fn[State, Msg] Runtime::set_max_append_pending_bytes(
  self : Runtime[State, Msg],
  max_bytes : Int32,
) -> Unit {
  if max_bytes >= 0 {
    self.max_append_pending_bytes = max_bytes
  }
}

///|
pub fn[State, Msg] Runtime::open_replace_stream(
  self : Runtime[State, Msg],
  stream_id : UInt32,
) -> Unit {
  self.stream_gate.open(stream_id, Replace)
  self.append_handlers.remove(stream_id)
  match self.append_pending.get(stream_id) {
    Some(arr) => {
      for item in arr {
        let (_, _, s) = item
        self.append_pending_bytes = self.append_pending_bytes -
          append_chunk_cost(s)
      }
      self.append_pending.remove(stream_id)
    }
    None => ()
  }
}

///|
pub fn[State, Msg] Runtime::open_append_stream(
  self : Runtime[State, Msg],
  stream_id : UInt32,
  on_batch : (AppendBatch) -> Msg,
) -> Unit {
  self.stream_gate.open(stream_id, Append)
  self.replace_pending.remove(stream_id)
  self.append_handlers[stream_id] = on_batch
}

///|
pub fn[State, Msg] Runtime::close_stream(
  self : Runtime[State, Msg],
  stream_id : UInt32,
) -> Unit {
  self.stream_gate.close(stream_id)
  self.replace_pending.remove(stream_id)
  self.append_handlers.remove(stream_id)
  match self.append_pending.get(stream_id) {
    Some(arr) => {
      for item in arr {
        let (_, _, s) = item
        self.append_pending_bytes = self.append_pending_bytes -
          append_chunk_cost(s)
      }
      self.append_pending.remove(stream_id)
    }
    None => ()
  }
}

///|
pub fn[State, Msg] Runtime::cancel_stream(
  self : Runtime[State, Msg],
  stream_id : UInt32,
  epoch : UInt64,
) -> Unit {
  self.stream_gate.cancel(stream_id, epoch)
  match self.replace_pending.get(stream_id) {
    Some((pe, _, _)) if pe <= epoch => {
      self.replace_pending.remove(stream_id)
      self.stream_gate.record_canceled_drops(stream_id, 1UL)
    }
    _ => ()
  }
  match self.append_pending.get(stream_id) {
    Some(arr) => {
      let kept : Array[(UInt64, UInt64, String)] = []
      let mut dropped = 0UL
      for item in arr {
        let (ce, _, s) = item
        if ce <= epoch {
          self.append_pending_bytes = self.append_pending_bytes -
            append_chunk_cost(s)
          dropped = dropped + 1UL
        } else {
          kept.push(item)
        }
      }
      if dropped > 0UL {
        self.stream_gate.record_canceled_drops(stream_id, dropped)
      }
      if kept.is_empty() {
        self.append_pending.remove(stream_id)
      } else {
        self.append_pending[stream_id] = kept
      }
    }
    None => ()
  }
}

///|
/// Enqueue a `Replace` stream payload (Phase 1 pre-filter, never advances committed watermark).
/// Returns `true` iff this payload became the active pending slot for `stream_id`.
pub fn[State, Msg] Runtime::post_stream_replace(
  self : Runtime[State, Msg],
  stream_id : UInt32,
  epoch : UInt64,
  seq : UInt64,
  msg : Msg,
) -> Bool {
  match self.stream_gate.mode_of(stream_id) {
    Some(Replace) => ()
    _ => return false
  }
  match self.stream_gate.pre_admit(stream_id, epoch, seq) {
    Accept(_, _) =>
      match self.replace_pending.get(stream_id) {
        Some((pe, ps, _)) =>
          if epoch > pe || (epoch == pe && seq > ps) {
            self.replace_pending[stream_id] = (epoch, seq, msg)
            self.stream_gate.record_replace_drop(stream_id)
            true
          } else {
            self.stream_gate.record_replace_drop(stream_id)
            false
          }
        None => {
          self.replace_pending[stream_id] = (epoch, seq, msg)
          true
        }
      }
    _ => false
  }
}

///|
/// Enqueue an `Append` stream chunk with explicit `StreamPostResult` distinguishing
/// `Accepted`, gate `Dropped` (stale/dup/canceled), and byte-cap `Backpressured`.
pub fn[State, Msg] Runtime::post_stream_append_status(
  self : Runtime[State, Msg],
  stream_id : UInt32,
  epoch : UInt64,
  seq : UInt64,
  chunk : String,
) -> StreamPostResult {
  match self.stream_gate.mode_of(stream_id) {
    Some(Append) => ()
    _ => return Dropped
  }
  match self.stream_gate.pre_admit(stream_id, epoch, seq) {
    Accept(_, _) => {
      let chunk_bytes = append_chunk_cost(chunk)
      if chunk_bytes > self.max_append_pending_bytes - self.append_pending_bytes {
        return Backpressured
      }
      let arr = match self.append_pending.get(stream_id) {
        Some(a) => a
        None => {
          let fresh : Array[(UInt64, UInt64, String)] = []
          self.append_pending[stream_id] = fresh
          fresh
        }
      }
      arr.push((epoch, seq, chunk))
      self.append_pending_bytes = self.append_pending_bytes + chunk_bytes
      Accepted
    }
    _ => Dropped
  }
}

///|
/// Enqueue an `Append` stream chunk (Phase 1 pre-filter + explicit byte-budget backpressure).
/// Returns `false` if dropped by gate OR if the pending byte cap would be exceeded (caller retries).
pub fn[State, Msg] Runtime::post_stream_append(
  self : Runtime[State, Msg],
  stream_id : UInt32,
  epoch : UInt64,
  seq : UInt64,
  chunk : String,
) -> Bool {
  self.post_stream_append_status(stream_id, epoch, seq, chunk) is Accepted
}

///|
pub fn[State, Msg] Runtime::stream_stats(
  self : Runtime[State, Msg],
  stream_id : UInt32,
) -> @engine.StreamGateStats? {
  self.stream_gate.stats(stream_id)
}

///|
pub fn[State, Msg] Runtime::stream_total_stats(
  self : Runtime[State, Msg],
) -> @engine.StreamGateStats {
  self.stream_gate.total_stats()
}

///|
/// Drain all pending streams in deterministic ascending `stream_id` order (Phase 2 commit).
fn[State, Msg] Runtime::drain_streams(self : Runtime[State, Msg]) -> Unit {
  if !self.has_pending_streams() {
    return
  }
  for sid in self.stream_gate.sorted_stream_ids() {
    match self.stream_gate.mode_of(sid) {
      Some(Replace) =>
        match self.replace_pending.get(sid) {
          Some((epoch, seq, msg)) => {
            self.replace_pending.remove(sid)
            match self.stream_gate.admit_drain(sid, epoch, seq) {
              Accept(_, _) => self.dispatch_msg(msg)
              _ => ()
            }
          }
          None => ()
        }
      Some(Append) =>
        match self.append_pending.get(sid) {
          Some(arr) => {
            self.append_pending.remove(sid)
            let mut sb = StringBuilder()
            let mut accepted_in_epoch = 0UL
            let mut batch_epoch = 0UL
            let mut batch_first_seq = 0UL
            let mut batch_last_seq = 0UL
            let mut batch_reset = false
            let mut batch_missing = false
            for item in arr {
              let (epoch, seq, chunk) = item
              self.append_pending_bytes = self.append_pending_bytes -
                append_chunk_cost(chunk)
              match self.stream_gate.admit_drain(sid, epoch, seq) {
                Accept(reset, missing) =>
                  if reset {
                    // Higher epoch supersedes earlier-epoch chunks accumulated in this same frame
                    if accepted_in_epoch > 0UL {
                      self.stream_gate.record_stale_drops(
                        sid, accepted_in_epoch,
                      )
                    }
                    sb = StringBuilder()
                    accepted_in_epoch = 1UL
                    batch_epoch = epoch
                    batch_first_seq = seq
                    batch_last_seq = seq
                    batch_reset = true
                    batch_missing = missing
                    sb.write_string(chunk)
                  } else {
                    if accepted_in_epoch == 0UL {
                      batch_epoch = epoch
                      batch_first_seq = seq
                      batch_last_seq = seq
                      batch_missing = missing
                    } else {
                      batch_last_seq = seq
                      batch_missing = batch_missing || missing
                    }
                    accepted_in_epoch = accepted_in_epoch + 1UL
                    sb.write_string(chunk)
                  }
                _ => ()
              }
            }
            if accepted_in_epoch > 0UL {
              match self.append_handlers.get(sid) {
                Some(handler) => {
                  let msg = handler({
                    epoch: batch_epoch,
                    text: sb.to_string(),
                    first_seq: batch_first_seq,
                    last_seq: batch_last_seq,
                    reset: batch_reset,
                    missing_before: batch_missing,
                  })
                  guard !self.disposed else { return }
                  self.dispatch_msg(msg)
                }
                None => ()
              }
            }
          }
          None => ()
        }
      None => ()
    }
  }
}

///|
/// Pipeline execution counters `(view_runs, layout_runs, encode_runs)` for testing & profiling.
pub fn[State, Msg] Runtime::stats(
  self : Runtime[State, Msg],
) -> (Int32, Int32, Int32) {
  (self.view_runs, self.layout_runs, self.encode_runs)
}

///|
/// Enqueue a one-shot programmatic scroll request executed after `layout` and before `encode`.
pub fn[State, Msg] Runtime::request_scroll(
  self : Runtime[State, Msg],
  target_key : UInt64,
  x_pt : Double,
  y_pt : Double,
) -> Unit {
  if target_key != 0UL {
    self.pending_scroll_requests.push((ByKey(target_key), x_pt, y_pt))
    self.scene.mark_dirty(@engine.dirty_scroll | @engine.dirty_paint)
  }
}

///|
/// Update the window clear color (paint-only, zero `view`/`layout` rerun — used by Theme hot-swap).
pub fn[State, Msg] Runtime::set_clear_color(
  self : Runtime[State, Msg],
  color : @nb.Color,
) -> Unit {
  if self.clear_color != color {
    self.clear_color = color
    self.scene.mark_dirty(@engine.dirty_paint)
  }
}

///|
pub fn[State, Msg] Runtime::set_viewport(
  self : Runtime[State, Msg],
  w_pt : Float,
  h_pt : Float,
  scale : Float,
) -> Bool {
  let nw = @nb.sanitize_float(w_pt)
  let nh = @nb.sanitize_float(h_pt)
  let ns_raw = @nb.sanitize_float(scale)
  let ns : Float = if ns_raw > 0.0 { ns_raw } else { self.scale_factor }
  let pt_changed = nw != self.viewport_w_pt || nh != self.viewport_h_pt
  let scale_changed = ns != self.scale_factor
  self.viewport_w_pt = nw
  self.viewport_h_pt = nh
  self.scale_factor = ns
  if pt_changed || scale_changed {
    self.unsupported_feature_halted = false
  }
  if pt_changed {
    self.scene.mark_dirty(@engine.dirty_layout | @engine.dirty_paint)
  } else if scale_changed {
    self.scene.mark_dirty(@engine.dirty_paint)
  }
  pt_changed
}

///|
/// Dispatch an external application message (e.g. from background async streams)
/// into `update` and mark `DIRTY_VIEW` (cascading `DIRTY_LAYOUT | DIRTY_PAINT`).
pub fn[State, Msg] Runtime::dispatch_msg(
  self : Runtime[State, Msg],
  msg : Msg,
) -> Unit {
  self.state = (self.app.update)(self.state, msg)
  self.unsupported_feature_halted = false
  self.scene.mark_dirty(@engine.dirty_view)
  if self.commands is Some((d, _)) {
    d.scan_due = true
  }
}

///|
fn[State, Msg] Runtime::get_text_input_action(
  self : Runtime[State, Msg],
  id : @engine.StableId,
) -> TextInputAction[Msg]? {
  guard self.scene.is_valid(id) else { return None }
  let flags = self.scene.control_flags_of(id)
  if (flags & @engine.ctrl_text_input) == 0U ||
    (flags & @engine.ctrl_disabled) != 0U {
    return None
  }
  match self.scene.action_ref(id) {
    Some((scope, slot)) => self.pending_actions.get_text_input(scope, slot)
    None => None
  }
}

///|
fn[State, Msg] Runtime::get_text_input_action_even_if_disabled(
  self : Runtime[State, Msg],
  id : @engine.StableId,
) -> TextInputAction[Msg]? {
  guard self.scene.is_valid(id) else { return None }
  let flags = self.scene.control_flags_of(id)
  if (flags & @engine.ctrl_text_input) == 0U {
    return None
  }
  match self.scene.action_ref(id) {
    Some((scope, slot)) => self.pending_actions.get_text_input(scope, slot)
    None => None
  }
}

///|
fn[State, Msg] Runtime::active_ime_candidate(
  self : Runtime[State, Msg],
) -> @engine.StableId {
  if !self.window_focused {
    return @engine.StableId::invalid()
  }
  let fid = self.scene.focused_id()
  match self.get_text_input_action(fid) {
    Some(_) => fid
    None => @engine.StableId::invalid()
  }
}

///|
fn stable_key(id : @engine.StableId) -> UInt64 {
  (id.gen.to_uint64() << 32) | id.idx.reinterpret_as_uint().to_uint64()
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::sync_ime_owner_change(
  self : Runtime[State, Msg],
  work_map : Map[UInt64, @engine.TextEditState],
  host : H,
) -> Unit {
  let next_owner = self.active_ime_candidate()
  if next_owner == self.ime_owner {
    return
  }
  let old_owner = self.ime_owner
  if old_owner.is_present() {
    // Distinguish focus blur / disabled (macOS commit convention) vs unmounted (discard_ime).
    match self.get_text_input_action_even_if_disabled(old_owner) {
      Some(old_act) => {
        let prev_w = match work_map.get(stable_key(old_owner)) {
          Some(w) => w
          None => old_act.value.normalized()
        }
        if prev_w.has_marked() {
          // Route blur-commit through the single `commit_text_edit` choke point BEFORE
          // incrementing `ime_session_id` so `ime_base` emits a single `ImeCommit` EditOp.
          let committed_raw = prev_w.apply_unmark_text()
          let _ = self.commit_text_edit(
            old_owner,
            old_act,
            prev_w,
            committed_raw,
            false,
            work_map,
            op_kind=Some(ImeCommit),
          )
        }
      }
      None => host.discard_ime(self.ime_session_id)
    }
  }
  // Strictly monotonic session id on every effective owner change (A->B, A->inactive, inactive->A)
  self.ime_base = None
  self.ime_session_id = self.ime_session_id + 1U
  self.ime_owner = next_owner
  self.ime_confirmed_seq = 0UL
  self.last_synced_geom = None
  if next_owner.is_present() {
    self.ime_edit_gen = self.ime_edit_gen + 1UL
  }
  self.scene.mark_dirty(@engine.dirty_paint)
}

///|
fn[State, Msg] Runtime::commit_text_edit(
  self : Runtime[State, Msg],
  id : @engine.StableId,
  act : TextInputAction[Msg],
  prev : @engine.TextEditState,
  proposed : @engine.TextEditState,
  skip_filter : Bool,
  work_map : Map[UInt64, @engine.TextEditState],
  op_kind~ : @engine.EditOpKind? = None,
  edit_bounds~ : (Int32, Int32, Int32)? = None,
) -> @engine.TextEditState {
  let proposed_norm = proposed.normalized()
  let next = if skip_filter {
    proposed_norm
  } else {
    match act.filter {
      Some(f) => f(prev, proposed_norm).normalized()
      None => proposed_norm
    }
  }
  let id_key = stable_key(id)
  work_map[id_key] = next

  // Track IME composition entry/exit baseline keyed by `(owner, ime_session_id)`.
  let prev_marked = prev.has_marked()
  let next_marked = next.has_marked()
  let mut emitted_op : @engine.EditOp? = None
  if !prev_marked && next_marked {
    // Entering composition: snapshot pre-composition state (including any replaced selection).
    self.ime_base = Some((id_key, self.ime_session_id, prev))
  } else if prev_marked && !next_marked {
    // Exiting composition (InsertText, UnmarkText, empty SetMarkedText, Esc/discard, blur-commit,
    // or AX SetValue): emit ONE record from `ime_base` to `next` (omitted if text is unchanged).
    // Only explicit `AxSetValue` overrides the exit kind; all normal IME exit paths emit `ImeCommit`.
    let base = match self.ime_base {
      Some((bk, bs, bstate)) if bk == id_key && bs == self.ime_session_id =>
        bstate
      _ => prev
    }
    self.ime_base = None
    if act.on_edit_op is Some(_) {
      let exit_kind : @engine.EditOpKind = match op_kind {
        Some(AxSetValue) => AxSetValue
        _ => ImeCommit
      }
      emitted_op = @engine.EditOp::from_diff(
        exit_kind,
        base.text,
        (base.anchor, base.focus),
        next.text,
        (next.anchor, next.focus),
      )
    }
  } else if !prev_marked && !next_marked && prev.text != next.text {
    if act.on_edit_op is Some(_) {
      let raw_kind : @engine.EditOpKind = match op_kind {
        Some(k) => k
        None => Replace
      }
      let filter_altered = next.text != proposed_norm.text
      emitted_op = match edit_bounds {
        Some((s, oe, ne)) if !filter_altered =>
          @engine.EditOp::from_bounds(
            raw_kind,
            prev.text,
            (prev.anchor, prev.focus),
            next.text,
            (next.anchor, next.focus),
            s,
            oe,
            ne,
          )
        _ =>
          match
            @engine.EditOp::from_diff(
              raw_kind,
              prev.text,
              (prev.anchor, prev.focus),
              next.text,
              (next.anchor, next.focus),
            ) {
            Some(op) => {
              let final_kind : @engine.EditOpKind = if filter_altered {
                match raw_kind {
                  Insert | Delete | Replace =>
                    if op.removed.is_empty() && !op.inserted.is_empty() {
                      Insert
                    } else if !op.removed.is_empty() && op.inserted.is_empty() {
                      Delete
                    } else {
                      Replace
                    }
                  _ => raw_kind
                }
              } else {
                raw_kind
              }
              Some({ ..op, kind: final_kind, })
            }
            None => None
          }
      }
    }
  }

  if next != prev || emitted_op is Some(_) {
    self.ime_edit_gen = self.ime_edit_gen + 1UL
    match (act.on_edit_op, emitted_op) {
      (Some(op_fn), Some(op)) => self.dispatch_msg(op_fn(next, op))
      _ => if next != prev { self.dispatch_msg((act.on_edit)(next)) }
    }
  }
  next
}

///|
fn[State, Msg, T : @engine.TextLayoutPort] Runtime::hit_test_text_input_glyph(
  self : Runtime[State, Msg],
  outer_id : @engine.StableId,
  work_text : String,
  multiline : Bool,
  local_x : Float,
  local_y : Float,
  shaper : T,
) -> Int32? {
  self.with_pointer_text_shape(outer_id, work_text, multiline, shaper, fn(
    sp_opt,
    fsz,
  ) {
    match sp_opt {
      Some(sp) =>
        @engine.hit_test_glyph_visual_text(
          shaper, work_text, sp, fsz, local_x, local_y,
        )
      None => None
    }
  })
}

///|
fn[State, Msg, T : @engine.TextLayoutPort] Runtime::hit_test_text_input(
  self : Runtime[State, Msg],
  outer_id : @engine.StableId,
  work_text : String,
  multiline : Bool,
  local_x : Float,
  local_y : Float,
  shaper : T,
) -> (Int32, @engine.CaretAffinity)? {
  self.with_pointer_text_shape(outer_id, work_text, multiline, shaper, fn(
    sp_opt,
    fsz,
  ) {
    match sp_opt {
      Some(sp) =>
        @engine.hit_test_visual_text(
          shaper, work_text, sp, fsz, local_x, local_y,
        )
      None => None
    }
  })
}

///|
/// Execute a visual-layout query on `work.text`, using the retained `Scene` shape when
/// `work.text == scene_text`, or shaping transiently (and releasing immediately) when edited mid-frame.
fn[State, Msg, T : @engine.TextLayoutPort, R] Runtime::with_pointer_text_shape(
  self : Runtime[State, Msg],
  outer_id : @engine.StableId,
  work_text : String,
  multiline : Bool,
  shaper : T,
  f : (@engine.ShapedParagraph?, Float) -> R,
) -> R {
  let tid = self.scene.text_slot_of(outer_id)
  if !tid.is_present() {
    return f(None, 14.0)
  }
  let (scene_text, style) = match self.scene.text_of(tid) {
    Some(pair) => pair
    None => return f(None, 14.0)
  }
  if work_text == scene_text {
    match self.scene.shaped_of(tid) {
      Some(sp) => return f(Some(sp), style.font_size_pt)
      None => ()
    }
  }
  let max_w : Float = if multiline && style.wrap {
    match self.scene.layout_rect(tid) {
      Some(r) => if r.w > 0.0 { r.w } else { -1.0 }
      None => -1.0
    }
  } else {
    -1.0
  }
  let tmp = if self.scene.is_code_text(tid) {
    // The edited text has no matching spans yet. Preserve its face for caret geometry.
    shaper.shape_code(work_text, style.font_size_pt, max_w, [])
  } else {
    shaper.shape_paragraph(work_text, style.font_size_pt, max_w)
  }
  let out = f(Some(tmp), style.font_size_pt)
  shaper.release_shape(tmp.shape_id)
  out
}

///|
fn[State, Msg, T : @engine.TextLayoutPort] Runtime::line_edit_shape(
  self : Runtime[State, Msg],
  owner : @engine.StableId,
  text : String,
  shaper : T,
) -> (@engine.ShapedParagraph, Float)? {
  let id = self.scene.text_slot_of(owner)
  let epoch = shaper.font_epoch()
  let shape = self.scene.laid_out_text_shape(id, text, epoch)
  if !self.scene.needs_layout() && shape is Some(_) {
    return shape
  }
  // The event loop has reconciled the controlled view. Only resolve its
  // geometry here; overlays and host notifications remain frame work.
  let guard_shaper : LayoutEpochGuardShaper[T] = {
    inner: shaper,
    ep_before: epoch,
    post_bump_allocs: None,
  }
  self.scene.mark_dirty(@engine.dirty_paint)
  self.run_layout(guard_shaper)
  if guard_shaper.discard_if_epoch_changed(self.scene) {
    self.scene.mark_dirty(@engine.dirty_layout)
    return None
  }
  self.scene.laid_out_text_shape(id, text, epoch)
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::publish_ime_model_channel(
  self : Runtime[State, Msg],
  host : H,
) -> Unit {
  if self.ime_owner.is_present() {
    match self.get_text_input_action(self.ime_owner) {
      Some(act) => {
        let v = act.value.normalized()
        let (sel_s, sel_e) = v.selection_range()
        let sel_len = sel_e - sel_s
        let m_s = if v.has_marked() { v.marked_start } else { -1 }
        let m_l = if v.has_marked() { v.marked_len } else { 0 }
        let tuple = (
          true,
          self.ime_session_id,
          self.ime_confirmed_seq,
          v.text,
          sel_s,
          sel_len,
          m_s,
          m_l,
        )
        if self.last_synced_model != Some(tuple) {
          self.last_synced_model = Some(tuple)
          host.sync_ime_model(
            true,
            self.ime_session_id,
            self.ime_confirmed_seq,
            v.text,
            sel_s,
            sel_len,
            m_s,
            m_l,
          )
        }
        return
      }
      None => ()
    }
  }
  let inactive_tuple = (false, self.ime_session_id, 0UL, "", 0, 0, -1, 0)
  if self.last_synced_model != Some(inactive_tuple) {
    self.last_synced_model = Some(inactive_tuple)
    host.sync_ime_model(false, self.ime_session_id, 0UL, "", 0, 0, -1, 0)
  }
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::sync_cursor(
  self : Runtime[State, Msg],
  host : H,
) -> Unit {
  let hov = self.scene.hovered_id()
  let desired : CursorKind = if self.scene.is_valid(hov) {
    let flags = self.scene.control_flags_of(hov)
    if (flags & @engine.ctrl_disabled) != 0U {
      Arrow
    } else if (flags & @engine.ctrl_text_input) != 0U {
      IBeam
    } else {
      match self.scene.action_ref(hov) {
        Some((scope, slot)) =>
          if self.pending_actions.dispatch_click(scope, slot) is Some(_) {
            PointingHand
          } else {
            Arrow
          }
        None => Arrow
      }
    }
  } else {
    Arrow
  }
  if desired != self.last_cursor {
    self.last_cursor = desired
    host.set_cursor(desired)
  }
}

///|
/// Execute one pass of the single UI frame pipeline (`docs/phase1-spec.md` §2.4):
/// `apply -> view/lower/reconcile -> layout -> text_post_layout -> encode -> submit`.
/// Uses no-op outbound/clipboard ports so existing callers remain source-compatible.
pub fn[State, Msg, T : @engine.TextLayoutPort] Runtime::frame(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  submit : (FixedArray[Byte]) -> @engine.SubmitResult,
) -> @engine.SubmitResult? raise @engine.PacketError {
  self.frame_with_host(
    events,
    now_ns,
    shaper,
    NoopHostOutbound::new(),
    NoopClipboard::new(),
    submit,
  )
}

///|
fn[State, Msg] Runtime::reconcile_if_dirty_view(
  self : Runtime[State, Msg],
  opener~ : @engine.StableId = @engine.StableId::invalid(),
) -> Bool {
  if (self.scene.dirty_flags() & @engine.dirty_view) != 0U {
    // AX Press and a held pointer can open a dialog while focus is elsewhere.
    // Save the activating control without moving focus for an ordinary click.
    let prev_focus = if self.scene.is_valid(opener) &&
      (self.scene.control_flags_of(opener) & @engine.ctrl_focusable) != 0U {
      opener
    } else {
      self.scene.focused_id()
    }
    let root = self.filter_tooltips(self.app.render(self.state))
    let (next_actions, ax_arena_map) = lower_with_ax_data(root, self.arena)
    self.pending_actions = next_actions
    self.scene.reconcile(self.arena)
    self.scene.sync_cold_after_reconcile(self.arena, prev_focus)
    self.scene.sync_springs_after_reconcile(self.arena)
    self.pending_ax_by_pk = Map([])
    self.pending_ax_max_role = 0U
    self.pending_ax_v5 = false
    if !ax_arena_map.is_empty() || !next_actions.reveal_targets.is_empty() {
      let ids = self.scene.stable_ids_in_arena_order(self.arena)
      if !next_actions.reveal_targets.is_empty() {
        let tokens = Map([])
        for (arena_idx, token) in next_actions.reveal_targets {
          let id = ids[arena_idx]
          if id.is_present() {
            let key = stable_key(id)
            if token != 0UL && self.text_reveal_tokens.get(key) != Some(token) {
              self.pending_scroll_requests.push((RevealText(id), 0.0, 0.0))
            }
            tokens[key] = token
          }
        }
        self.text_reveal_tokens = tokens
      }
      for arena_idx, data in ax_arena_map {
        if arena_idx >= 0 &&
          arena_idx < ids.length() &&
          ids[arena_idx].is_present() {
          self.pending_ax_by_pk[stable_key(ids[arena_idx])] = data
          let role = data.meta.role_flags & 0xFFFFU
          if role == ax_role_error_message || data.meta.is_invalid() {
            self.pending_ax_v5 = true
          }
          // Only an `ErrorMessage` is held back: it degrades to `StaticText` below v5, so it
          // never raises the version an older host has to understand. Every other role still
          // sets the floor, invalid or not, or an invalid check box would let a v1 host through
          // the handshake and abort the encoder on wire role 11.
          if role != ax_role_error_message && role > self.pending_ax_max_role {
            self.pending_ax_max_role = role
          }
        }
      }
    }
    if next_actions.reveal_targets.is_empty() {
      self.text_reveal_tokens.clear()
    }
    if self.captured_msg is Some(_) &&
      !self.scene.captured_pointer().is_present() {
      self.captured_msg = None
    }
    self.scene.clear_dirty(@engine.dirty_view)
    self.view_runs = self.view_runs + 1
    // A cancelled drag dirties the view again; settle it before callers read the scene.
    if self.revalidate_drag() {
      let _ = self.reconcile_if_dirty_view()
    }
    true
  } else {
    false
  }
}

///|
/// Place all overlay layers and dispatch any cascading `AnchorLost` notifications in a bounded
/// pass (so closing a parent menu on `AnchorLost` also notifies dependent child submenus).
fn[State, Msg, T : @engine.TextLayoutPort, H : HostOutboundPort] Runtime::place_overlays_with_anchor_lost(
  self : Runtime[State, Msg],
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  shaper : T,
  host : H,
) -> Unit {
  self.pending_overlay_recheck = false
  if !self.scene.has_layer_stack() {
    return
  }
  let mut any_dispatched = false
  for pass = 0; pass < 8; pass = pass + 1 {
    let lost = self.scene.place_overlay_layers(
      self.viewport_w_pt,
      self.viewport_h_pt,
      shaper,
    )
    if lost.is_empty() {
      break
    }
    let mut pass_msg = false
    for item in lost {
      let (_, scope, slot) = item
      if self.pending_actions.dispatch_overlay_dismiss(scope, slot, AnchorLost)
        is Some(msg) {
        self.dispatch_msg(msg)
        pass_msg = true
        any_dispatched = true
      }
    }
    if !pass_msg {
      break
    }
    self.reconcile_and_check_ime(work_map, list_active_work, host)
    if self.scene.needs_layout() {
      self.run_layout(shaper)
    }
    if pass == 7 {
      // Per-frame bounded cascade budget exhausted: schedule a continuation frame via needs_tick()
      // so deep chains (>8 anchored layers) finish cascading cleanly without stalling.
      self.pending_overlay_recheck = true
      self.scene.mark_dirty(@engine.dirty_paint)
    }
  }
  if any_dispatched {
    self.publish_ime_model_channel(host)
    self.sync_cursor(host)
  }
}

///|

///|
/// Zero-allocation-on-steady-state shaper wrapper used solely inside `Runtime::frame_prepare_candidate`
/// (unreachable from `examples/web_preview.wasm` -> 0 B). Only lazily allocates `post_bump_allocs`
/// if the host bumps `font_epoch` mid-frame (during layout, constrained overlay placement, or
/// text-overlay shaping), ensuring every orphaned post-bump shape is released EXACTLY ONCE.
priv struct LayoutEpochGuardShaper[T] {
  inner : T
  ep_before : UInt32
  mut post_bump_allocs : Map[UInt32, UInt32]?
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn font_epoch(self) {
  self.inner.font_epoch()
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn shape_paragraph(self, text, font_size_pt, max_w_pt) {
  self.track_shape(self.inner.shape_paragraph(text, font_size_pt, max_w_pt))
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn shape_code(self, text, size, width, spans) {
  self.track_shape(self.inner.shape_code(text, size, width, spans))
}

///|
fn[T] LayoutEpochGuardShaper::track_shape(
  self : LayoutEpochGuardShaper[T],
  sp : @engine.ShapedParagraph,
) -> @engine.ShapedParagraph {
  if sp.shape_id != 0U && sp.font_epoch != self.ep_before {
    match self.post_bump_allocs {
      Some(m) => m[sp.shape_id] = sp.font_epoch
      None => {
        let m : Map[UInt32, UInt32] = Map([])
        m[sp.shape_id] = sp.font_epoch
        self.post_bump_allocs = Some(m)
      }
    }
  }
  sp
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn release_shape(self, shape_id) {
  match self.post_bump_allocs {
    Some(m) => m.remove(shape_id)
    None => ()
  }
  self.inner.release_shape(shape_id)
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn caret_x_for_utf16(self, shape_id, line_idx, abs_utf16) {
  self.inner.caret_x_for_utf16(shape_id, line_idx, abs_utf16)
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn utf16_for_x(self, shape_id, line_idx, x_pt) {
  self.inner.utf16_for_x(shape_id, line_idx, x_pt)
}

///|
impl[T : @engine.TextLayoutPort] @engine.TextLayoutPort for LayoutEpochGuardShaper[
  T,
] with fn glyph_utf16_for_x(self, shape_id, line_idx, x_pt) {
  self.inner.glyph_utf16_for_x(shape_id, line_idx, x_pt)
}

///|
fn[T : @engine.TextLayoutPort] LayoutEpochGuardShaper::discard_if_epoch_changed(
  self : LayoutEpochGuardShaper[T],
  scene : @engine.Scene,
) -> Bool {
  let epoch = self.inner.font_epoch()
  let has_post_bump = match self.post_bump_allocs {
    Some(allocs) => !allocs.is_empty()
    None => false
  }
  if epoch == self.ep_before && !has_post_bump {
    return false
  }
  // Release through this guard so retained shapes are removed from the orphan list.
  scene.release_all_shapes(self)
  if self.post_bump_allocs is Some(allocs) {
    for shape_id, shape_epoch in allocs {
      if shape_epoch == epoch && epoch != 0U {
        self.inner.release_shape(shape_id)
      }
    }
  }
  true
}

///|
fn[State, Msg, T : @engine.TextLayoutPort] Runtime::run_layout(
  self : Runtime[State, Msg],
  shaper : T,
) -> Unit {
  if self.scene.has_layer_stack() {
    self.scene.layout_layer_stack(
      self.viewport_w_pt,
      self.viewport_h_pt,
      shaper,
    )
  } else {
    self.scene.layout(self.viewport_w_pt, self.viewport_h_pt, shaper)
  }
  self.scene.clear_dirty(@engine.dirty_layout)
  self.layout_runs = self.layout_runs + 1
}

///|
fn[State, Msg] Runtime::get_active_descendant_action(
  self : Runtime[State, Msg],
  id : @engine.StableId,
) -> ActiveDescendantAction[Msg]? {
  guard self.scene.is_valid(id) else { return None }
  let flags = self.scene.control_flags_of(id)
  if (flags & @engine.ctrl_disabled) != 0U {
    return None
  }
  match self.scene.action_ref(id) {
    Some((scope, slot)) =>
      self.pending_actions.get_active_descendant(scope, slot)
    None => None
  }
}

///|
fn[State, Msg] Runtime::resolve_ad_target(
  self : Runtime[State, Msg],
  owner_id : @engine.StableId,
  ad : ActiveDescendantAction[Msg],
) -> @engine.StableId {
  if ad.target_key == 0UL {
    owner_id
  } else {
    self.scene.find_unique_by_key(ad.target_key)
  }
}

///|
fn[State, Msg] Runtime::get_var_vl_action(
  self : Runtime[State, Msg],
  id : @engine.StableId,
) -> VarVirtualListAction[Msg]? {
  guard self.scene.is_valid(id) else { return None }
  match self.scene.action_ref(id) {
    Some((scope, slot)) => self.pending_actions.get_var_vl(scope, slot)
    None => None
  }
}

///|
fn[State, Msg] Runtime::ad_page_step(
  self : Runtime[State, Msg],
  owner_id : @engine.StableId,
  ad : ActiveDescendantAction[Msg],
  direction~ : Int32 = 1,
) -> Int32 {
  let target_id = self.resolve_ad_target(owner_id, ad)
  if target_id.is_present() {
    match self.scene.layout_rect(target_id) {
      Some(lr) if lr.h > 0.0 => {
        // Select variable-height geometry by resolved target first (covers external Combobox
        // `active_descendant(..., row_h=0.0)` regardless of normalized `ad.row_h`).
        if self.get_var_vl_action(target_id) is Some(vact) {
          if self.var_vl_states.get(vact.list_key) is Some(vst) &&
            vst.index.len() > 0 {
            let cur_row = if ad.active_row < 0 {
              0
            } else {
              ad.active_row.clamp(min=0, max=vst.index.len() - 1)
            }
            let vh = lr.h.to_double()
            let cur_y = vst.index.prefix_pt(cur_row)
            let target_row = if direction < 0 {
              let ny = if cur_y > vh { cur_y - vh } else { 0.0 }
              vst.index.row_at_y(ny)
            } else {
              vst.index.row_at_y(cur_y + vh)
            }
            let diff = if direction < 0 {
              cur_row - target_row
            } else {
              target_row - cur_row
            }
            return if diff > 1 { diff } else { 1 }
          }
        }
        let eff_row_h = if ad.row_h > 0.0 { ad.row_h } else { 20.0 }
        let vis = (lr.h.to_double() / eff_row_h).floor().to_int()
        if vis > 1 {
          vis
        } else {
          1
        }
      }
      _ => 10
    }
  } else {
    10
  }
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::apply_ad_step(
  self : Runtime[State, Msg],
  owner_id : @engine.StableId,
  ad : ActiveDescendantAction[Msg],
  delta : Int32,
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  host : H,
) -> Bool {
  if ad.total_rows <= 0 {
    return false
  }
  let target_id = self.resolve_ad_target(owner_id, ad)
  let work_key = if target_id.is_present() {
    stable_key(target_id)
  } else {
    stable_key(owner_id)
  }
  let cur_row = match list_active_work.get(work_key) {
    Some(r) => r
    None => ad.active_row
  }
  let next_row = if cur_row < 0 {
    0
  } else {
    (cur_row + delta).clamp(min=0, max=ad.total_rows - 1)
  }
  list_active_work[work_key] = next_row
  if next_row != cur_row {
    self.dispatch_msg((ad.on_active)(next_row))
    self.reconcile_and_check_ime(work_map, list_active_work, host)
  }
  // Enqueue deferred RevealActive(owner_id) intent; resolved at Step 3.5a AFTER layout
  // against the final live focus, enabled state, target_id, active_row, row_h, lr.h, and sy.
  if self.scene.focused_id() == owner_id &&
    self.get_active_descendant_action(owner_id) is Some(_) {
    self.pending_scroll_requests.push((RevealActive(owner_id), 0.0, 0.0))
    self.scene.mark_dirty(@engine.dirty_scroll | @engine.dirty_paint)
  }
  true
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::apply_ad_activate(
  self : Runtime[State, Msg],
  owner_id : @engine.StableId,
  ad : ActiveDescendantAction[Msg],
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  host : H,
) -> Bool {
  guard ad.on_activate is Some(act_fn) else { return false }
  if ad.total_rows <= 0 {
    return false
  }
  let target_id = self.resolve_ad_target(owner_id, ad)
  let work_key = if target_id.is_present() {
    stable_key(target_id)
  } else {
    stable_key(owner_id)
  }
  let cur_row = match list_active_work.get(work_key) {
    Some(r) => r
    None => ad.active_row
  }
  if cur_row < 0 || cur_row >= ad.total_rows {
    return false
  }
  self.dispatch_msg(act_fn(cur_row))
  self.reconcile_and_check_ime(work_map, list_active_work, host)
  true
}

///|
/// Reconcile any pending `dirty_view`, sync owner transitions (unmount/disable), and detect
/// cross-frame or mid-frame external overrides while composing (issuing `discard_ime` + bumping
/// session so stale pre-override IME callbacks can never corrupt the externally updated text).
fn[State, Msg, H : HostOutboundPort] Runtime::reconcile_and_check_ime(
  self : Runtime[State, Msg],
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  host : H,
  opener~ : @engine.StableId = @engine.StableId::invalid(),
) -> Unit {
  if !self.reconcile_if_dirty_view(opener~) {
    return
  }
  self.sync_ime_owner_change(work_map, host)
  if self.ime_owner.is_present() {
    match self.get_text_input_action(self.ime_owner) {
      Some(act) => {
        let cur_v = act.value.normalized()
        let owner_key = stable_key(self.ime_owner)
        let (exp_has_marked, exp_text, exp_ms, exp_ml, work_changed) = match
          work_map.get(owner_key) {
          Some(w) =>
            (w.has_marked(), w.text, w.marked_start, w.marked_len, cur_v != w)
          None =>
            match self.last_synced_model {
              Some((true, prev_sess, _, prev_text, _, _, prev_ms, prev_ml)) if prev_sess ==
                self.ime_session_id =>
                (prev_ml > 0, prev_text, prev_ms, prev_ml, false)
              _ =>
                (false, cur_v.text, cur_v.marked_start, cur_v.marked_len, false)
            }
        }
        if exp_has_marked &&
          (
            cur_v.text != exp_text ||
            cur_v.marked_start != exp_ms ||
            cur_v.marked_len != exp_ml
          ) {
          host.discard_ime(self.ime_session_id)
          self.ime_base = None
          self.ime_session_id = self.ime_session_id + 1U
          self.ime_confirmed_seq = 0UL
          self.last_synced_geom = None
          self.ime_edit_gen = self.ime_edit_gen + 1UL
        } else if work_changed {
          self.ime_edit_gen = self.ime_edit_gen + 1UL
        }
      }
      None => ()
    }
  }
  let _ = self.reconcile_if_dirty_view()
  // Every reconcile rebuilds authoritative controlled values in `pending_actions`;
  // clear frame-local working copies so subsequent events in the same batch always
  // start from the latest controlled state (including non-composing external overrides).
  work_map.clear()
  list_active_work.clear()
  // Preserve active marked composition baseline across mid-frame reconciles so a subsequent
  // same-batch external override still detects the clobbered composition and calls `discard_ime`.
  if self.ime_owner.is_present() {
    match self.get_text_input_action(self.ime_owner) {
      Some(act) => {
        let cur_v = act.value.normalized()
        if cur_v.has_marked() {
          work_map[stable_key(self.ime_owner)] = cur_v
        }
      }
      None => ()
    }
  }
}

///|
fn[State, Msg, T : @engine.TextLayoutPort, H : HostOutboundPort] Runtime::handle_pointer_event(
  self : Runtime[State, Msg],
  ev_now_ns : UInt64,
  seq_id : UInt32,
  phase : @engine.PointerPhase,
  button : @engine.PointerButton,
  modifiers : UInt32,
  x_pt : Float,
  y_pt : Float,
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  shaper : T,
  host : H,
) -> Unit {
  if phase is Cancel {
    self.reset_click_tracker()
  }
  // Secondary button Down triggers declarative `on_context_menu` hit against `accepted_hits`
  // without clobbering active Primary capture (capture is cancelled explicitly at the outer
  // safe point via `Runtime::cancel_pointer_capture()` right before `popUpMenuPositioningItem:`).
  if button is Secondary {
    guard phase is Down else { return }
    self.reset_click_tracker()
    if self.scene.has_layer_stack() {
      match self.scene.check_outside_click_accepted(x_pt, y_pt) {
        DismissOutside(_, scope, slot) => {
          if self.accepted_actions.dispatch_overlay_dismiss(
              scope,
              slot,
              OutsideClick,
            )
            is Some(msg) {
            self.dispatch_msg(msg)
            self.reconcile_and_check_ime(work_map, list_active_work, host)
          }
          return
        }
        BlockedByModal => return
        InsideOverlay | PassThrough => ()
      }
    }
    let cands = self.scene.hit_test_context_menu_candidates_ext(x_pt, y_pt)
    for cand in cands {
      let (_id, scope, slot) = cand
      if self.accepted_actions.dispatch_context_menu(
          scope, slot, x_pt, y_pt, seq_id,
        )
        is Some(msg) {
        self.dispatch_msg(msg)
        self.reconcile_and_check_ime(work_map, list_active_work, host)
        return
      }
    }
    return
  }
  // Primary button owns clicks & TextInput selection; Aux never clobber capture.
  guard button is Primary else {
    if phase is Down {
      self.reset_click_tracker()
    }
    return
  }
  if phase is Down && self.cancel_drag() {
    self.reconcile_and_check_ime(work_map, list_active_work, host)
  }
  // Swallow the entire pointer seq started by an OutsideClick / BlockedByModal Down.
  if self.swallowed_pointer_seq != 0U && seq_id == self.swallowed_pointer_seq {
    if phase is Up || phase is Cancel {
      self.swallowed_pointer_seq = 0U
    }
    return
  }
  let mut preserve_focus = false
  if phase is Down && self.scene.has_layer_stack() {
    let fid = self.scene.focused_id()
    let pk = stable_key(fid)
    let open_combo = self.pending_ax_by_pk.get(pk) is Some(data) &&
      data.meta.role() is ComboBox(true)
    if open_combo && !self.scene.has_accepted_popup_for(fid) {
      // The new popup has no accepted bounds yet. A second click cancels it
      // without letting this sequence activate the content underneath.
      self.reset_click_tracker()
      self.swallowed_pointer_seq = seq_id
      self.captured_msg = None
      if self.scene.action_ref(fid) is Some((scope, slot)) &&
        self.pending_actions.dispatch_click(scope, slot) is Some(msg) {
        self.dispatch_msg(msg)
        self.reconcile_and_check_ime(work_map, list_active_work, host)
      }
      return
    }
    match self.scene.check_outside_click_accepted(x_pt, y_pt) {
      DismissOutside(_, scope, slot) => {
        self.reset_click_tracker()
        self.swallowed_pointer_seq = seq_id
        self.captured_msg = None
        if self.accepted_actions.dispatch_overlay_dismiss(
            scope,
            slot,
            OutsideClick,
          )
          is Some(msg) {
          self.dispatch_msg(msg)
          self.reconcile_and_check_ime(work_map, list_active_work, host)
        }
        return
      }
      BlockedByModal => {
        self.reset_click_tracker()
        self.swallowed_pointer_seq = seq_id
        self.captured_msg = None
        return
      }
      InsideOverlay => preserve_focus = open_combo
      PassThrough => ()
    }
  }
  let prev_hovered = self.scene.hovered_id()
  let ptr_outcome = self.scene.apply_pointer_ext(
    seq_id,
    phase,
    x_pt,
    y_pt,
    preserve_focus~,
  )
  self.scene.sync_hover_latch_after_pointer(phase, x_pt, y_pt, prev_hovered)
  // Take the click before the drag's Up reconciles: the engine already released the capture,
  // and that reconcile would otherwise drop `captured_msg`.
  let completed_click = if ptr_outcome is ClickCompleted(_, _, _) {
    let msg = self.captured_msg
    self.captured_msg = None
    msg
  } else {
    None
  }
  if self.drag_pointer(seq_id, phase, x_pt, y_pt) {
    self.reconcile_and_check_ime(work_map, list_active_work, host)
  }
  match ptr_outcome {
    Captured(cid, scope, slot) => {
      self.reset_click_tracker()
      if self.scene.is_node_interactive_in_stack(cid) {
        self.scene.record_roving_focus()
        self.sync_ime_owner_change(work_map, host)
        self.captured_msg = if self.pending_ax_by_pk.get(stable_key(cid))
          is Some(data) &&
          data.meta.role() is ComboBox(_) &&
          self.scene.action_ref(cid) is Some((live_scope, live_slot)) {
          self.pending_actions.dispatch_click(live_scope, live_slot)
        } else {
          self.accepted_actions.dispatch_click(scope, slot)
        }
        if self.accepted_actions.drag_handler(scope, slot) is Some(_) {
          // Settle any pending view so a stale accepted binding cannot start a drag.
          self.reconcile_and_check_ime(work_map, list_active_work, host)
          if self.begin_drag(cid, seq_id, x_pt, y_pt) {
            self.reconcile_and_check_ime(work_map, list_active_work, host)
          }
        }
      } else {
        self.scene.set_captured_pointer(@engine.StableId::invalid())
        self.captured_msg = None
      }
    }
    ClickCompleted(opener, _, _) =>
      if completed_click is Some(msg) {
        self.dispatch_msg(msg)
        self.reconcile_and_check_ime(work_map, list_active_work, host, opener~)
      }
    TextInputDown(outer_id, px, py, tox, toy, _clip) => {
      self.captured_msg = None
      if !self.scene.is_node_interactive_in_stack(outer_id) {
        self.reset_click_tracker()
        self.scene.set_captured_pointer(@engine.StableId::invalid())
        return
      }
      self.scene.record_roving_focus()
      self.sync_ime_owner_change(work_map, host)
      self.reconcile_and_check_ime(work_map, list_active_work, host)
      if self.get_text_input_action(outer_id) is Some(init_act) {
        let mut cur_act = init_act
        let mut prev = match work_map.get(stable_key(outer_id)) {
          Some(w) => w
          None => cur_act.value.normalized()
        }
        if self.hit_test_text_input(
            outer_id,
            prev.text,
            cur_act.multiline,
            px - tox,
            py - toy,
            shaper,
          )
          is Some((off, aff)) {
          // Clicking outside an active marked range commits composition first (macOS convention).
          // Reconcile immediately afterwards so an app override or owner/session change during
          // the ImeCommit callback is never overwritten by a stale second caret callback.
          if prev.has_marked() &&
            (
              off < prev.marked_start ||
              off > prev.marked_start + prev.marked_len
            ) {
            let committed = prev.apply_unmark_text()
            let sess_before = self.ime_session_id
            let post_commit = self.commit_text_edit(
              outer_id,
              cur_act,
              prev,
              committed,
              false,
              work_map,
              op_kind=Some(ImeCommit),
            )
            self.reconcile_and_check_ime(work_map, list_active_work, host)
            if self.ime_owner != outer_id || self.ime_session_id != sess_before {
              self.reset_click_tracker()
              return
            }
            match self.get_text_input_action(outer_id) {
              Some(next_act) => {
                let auth_v = match work_map.get(stable_key(outer_id)) {
                  Some(w) => w
                  None => next_act.value.normalized()
                }
                if auth_v != post_commit {
                  self.reset_click_tracker()
                  return
                }
                cur_act = next_act
                prev = auth_v
              }
              None => {
                self.reset_click_tracker()
                return
              }
            }
          }
          let shift_held = (modifiers & @engine.mod_shift) != 0U
          let proposed = if shift_held || prev.has_marked() {
            self.reset_click_tracker()
            prev.apply_pointer_caret(off, aff, extend_selection=shift_held)
          } else {
            let dx = px - self.click_last_x
            let dy = py - self.click_last_y
            let near = (if dx < 0.0 { -dx } else { dx }) <= 4.0 &&
              (if dy < 0.0 { -dy } else { dy }) <= 4.0
            let within_dt = ev_now_ns >= self.click_last_ns &&
              ev_now_ns - self.click_last_ns <= self.double_click_interval_ns
            let next_count = if self.click_count > 0 &&
              self.click_last_target == outer_id &&
              near &&
              within_dt {
              if self.click_count >= 3 {
                1
              } else {
                self.click_count + 1
              }
            } else {
              1
            }
            self.click_count = next_count
            self.click_last_ns = ev_now_ns
            self.click_last_x = px
            self.click_last_y = py
            self.click_last_target = outer_id
            if next_count == 2 {
              self.click_granularity = 1
              let glyph_off = match
                self.hit_test_text_input_glyph(
                  outer_id,
                  prev.text,
                  cur_act.multiline,
                  px - tox,
                  py - toy,
                  shaper,
                ) {
                Some(g) => g
                None => off
              }
              let wr = @engine.word_range_at(prev.text, glyph_off)
              self.click_anchor_range = wr
              prev.apply_pointer_range(wr, wr)
            } else if next_count == 3 {
              self.click_granularity = 2
              let glyph_off = match
                self.hit_test_text_input_glyph(
                  outer_id,
                  prev.text,
                  cur_act.multiline,
                  px - tox,
                  py - toy,
                  shaper,
                ) {
                Some(g) => g
                None => off
              }
              let pr = @engine.paragraph_range_at(prev.text, glyph_off)
              self.click_anchor_range = pr
              prev.apply_pointer_range(pr, pr)
            } else {
              self.click_granularity = 0
              self.click_anchor_range = (off, off)
              prev.apply_pointer_caret(off, aff, extend_selection=false)
            }
          }
          let _ = self.commit_text_edit(
            outer_id,
            cur_act,
            prev,
            proposed,
            proposed.has_marked(),
            work_map,
          )
        }
      }
    }
    TextInputDrag(outer_id, px, py, tox, toy, clip) =>
      if self.get_text_input_action(outer_id) is Some(act) {
        let prev = match work_map.get(stable_key(outer_id)) {
          Some(w) => w
          None => act.value.normalized()
        }
        // Clamp drag coordinates to the frozen content clip when pointer leaves box
        let cx = if clip.is_empty() {
          px
        } else {
          px.clamp(min=clip.x, max=clip.x + clip.w)
        }
        let cy = if clip.is_empty() {
          py
        } else {
          py.clamp(min=clip.y, max=clip.y + clip.h)
        }
        if self.hit_test_text_input(
            outer_id,
            prev.text,
            act.multiline,
            cx - tox,
            cy - toy,
            shaper,
          )
          is Some((off, aff)) {
          let proposed = if !prev.has_marked() &&
            self.click_last_target == outer_id &&
            self.click_granularity == 1 {
            let glyph_off = match
              self.hit_test_text_input_glyph(
                outer_id,
                prev.text,
                act.multiline,
                cx - tox,
                cy - toy,
                shaper,
              ) {
              Some(g) => g
              None => off
            }
            let hr = @engine.word_range_at(prev.text, glyph_off)
            prev.apply_pointer_range(self.click_anchor_range, hr)
          } else if !prev.has_marked() &&
            self.click_last_target == outer_id &&
            self.click_granularity == 2 {
            let glyph_off = match
              self.hit_test_text_input_glyph(
                outer_id,
                prev.text,
                act.multiline,
                cx - tox,
                cy - toy,
                shaper,
              ) {
              Some(g) => g
              None => off
            }
            let hr = @engine.paragraph_range_at(prev.text, glyph_off)
            prev.apply_pointer_range(self.click_anchor_range, hr)
          } else {
            prev.apply_pointer_caret(off, aff, extend_selection=true)
          }
          let _ = self.commit_text_edit(
            outer_id,
            act,
            prev,
            proposed,
            proposed.has_marked(),
            work_map,
          )
        }
      }
    Cancelled => {
      self.reset_click_tracker()
      self.captured_msg = None
    }
    NoOp => {
      if phase is Down {
        self.reset_click_tracker()
        self.scene.record_roving_focus()
        self.sync_ime_owner_change(work_map, host)
      }
      if (phase is Down || phase is Up) &&
        !self.scene.captured_pointer().is_present() {
        self.captured_msg = None
      }
    }
  }
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::handle_signal_event(
  self : Runtime[State, Msg],
  sig : @engine.HostSignal,
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  host : H,
) -> Unit {
  match sig {
    WindowOccluded => self.occluded = true
    WindowExposed => {
      self.occluded = false
      self.scene.mark_dirty(@engine.dirty_paint)
    }
    ViewportChanged(w_px, h_px, scale) => {
      let s : Float = if scale > 0.0 { scale } else { 1.0 }
      let _ = self.set_viewport(
        Float::from_int(w_px) / s,
        Float::from_int(h_px) / s,
        s,
      )
    }
    WindowFocusChanged(focused) => {
      self.window_focused = focused
      if !focused {
        self.reset_click_tracker()
      }
      self.sync_ime_owner_change(work_map, host)
    }
    AppearanceChanged(_) | CloseRequested => ()
  }
  if (self.app.on_host)(sig) is Some(msg) {
    self.dispatch_msg(msg)
    self.reconcile_and_check_ime(work_map, list_active_work, host)
  }
}

///|
fn[State, Msg] Runtime::apply_keyed_scroll(
  self : Runtime[State, Msg],
  tid : @engine.StableId,
  tx : Double,
  ty : Double,
) -> Unit {
  let _ = self.scene.apply_scroll_request(tid, tx, ty)
  // Explicit programmatic scroll overrides any pre-layout structural anchor and refreshes pin policy.
  if self.get_var_vl_action(tid) is Some(vact) {
    if self.var_vl_states.get(vact.list_key) is Some(vst) {
      let applied_sy = match self.scene.scroll_offset_d(tid) {
        Some((_, s)) => s
        None => 0.0
      }
      vst.frame_anchor = Some(PixelAnchor(applied_sy))
      if vact.anchor_mode is BottomAnchor {
        let total_h = vst.index.total_h_pt()
        let max_sy = if total_h > vact.viewport_h_pt {
          total_h - vact.viewport_h_pt
        } else {
          0.0
        }
        vst.pinned_bottom = applied_sy >= max_sy - 4.0
      } else {
        vst.pinned_bottom = false
      }
    }
  }
}

///|
fn[State, Msg, T : @engine.TextLayoutPort] Runtime::flush_pending_scroll_requests(
  self : Runtime[State, Msg],
  shaper : T,
) -> Unit {
  if self.pending_scroll_requests.is_empty() {
    return
  }
  for req in self.pending_scroll_requests {
    let (target, tx, ty) = req
    match target {
      ByKey(tkey) => {
        let tid = self.scene.find_unique_by_key(tkey)
        if tid.is_present() {
          self.apply_keyed_scroll(tid, tx, ty)
        }
      }
      ByCommand(cid, tkey) => {
        let tid = self.scene.find_unique_by_key(tkey)
        let found = self.scene.is_scroll_container(tid)
        if found {
          let cur_x = match self.scene.scroll_offset_d(tid) {
            Some((sx, _)) => sx
            None => 0.0
          }
          self.apply_keyed_scroll(tid, cur_x, ty)
        }
        self.finish_command(cid, if found { Done } else { MissingTarget })
      }
      RevealText(id) =>
        if self.get_text_input_action(id) is Some(act) &&
          !act.value.has_marked() {
          let _ = self.scene.apply_text_edit_overlay(
            id,
            act.value,
            act.overlay_style,
            false,
            true,
            self.viewport_w_pt,
            self.viewport_h_pt,
            shaper,
          )
        }
      RevealActive(fid) =>
        if self.scene.focused_id() == fid {
          match self.get_active_descendant_action(fid) {
            Some(fresh_ad) if fresh_ad.total_rows > 0 &&
              fresh_ad.active_row >= 0 => {
              let target_id = self.resolve_ad_target(fid, fresh_ad)
              if target_id.is_present() {
                let eff_row = fresh_ad.active_row.clamp(
                  min=0,
                  max=fresh_ad.total_rows - 1,
                )
                match
                  (
                    self.scene.scroll_offset_d(target_id),
                    self.scene.layout_rect(target_id),
                  ) {
                  (Some((_, sy)), Some(lr)) => {
                    let vh = lr.h.to_double()
                    if self.get_var_vl_action(target_id) is Some(vact) {
                      if self.var_vl_states.get(vact.list_key) is Some(vst) &&
                        vst.index.len() > 0 {
                        let vr = eff_row.clamp(min=0, max=vst.index.len() - 1)
                        let row_top = vst.index.prefix_pt(vr)
                        let row_bot = row_top + vst.index.row_h_pt(vr)
                        if row_top < sy {
                          vst.frame_anchor = Some(RevealRow(vr, true))
                          let _ = self.scene.apply_scroll_request(
                            target_id, 0.0, row_top,
                          )
                        } else if vh > 0.0 && row_bot > sy + vh {
                          vst.frame_anchor = Some(RevealRow(vr, false))
                          let target_y = row_bot - vh
                          let _ = self.scene.apply_scroll_request(
                            target_id,
                            0.0,
                            if target_y > 0.0 {
                              target_y
                            } else {
                              0.0
                            },
                          )
                        }
                      }
                    } else {
                      let eff_row_h = if fresh_ad.row_h > 0.0 {
                        fresh_ad.row_h
                      } else {
                        20.0
                      }
                      // D11: when the scene's own fixed-row window agrees with the action,
                      // the engine owns the reveal formula (`Scene::reveal_virtual_list_row`).
                      // A target whose `vl_*` columns disagree (or carries none) keeps the
                      // action-driven arithmetic.
                      let engine_owned = vh > 0.0 &&
                        self.scene.virtual_list_state(target_id)
                        is Some((vl_row_h, vl_total, _, _, _, _)) &&
                        vl_row_h == eff_row_h &&
                        vl_total == fresh_ad.total_rows
                      if engine_owned {
                        let _ = self.scene.reveal_virtual_list_row(
                          target_id, eff_row,
                        )
                      } else {
                        let row_top = eff_row.to_double() * eff_row_h
                        let row_bot = row_top + eff_row_h
                        if row_top < sy {
                          let _ = self.scene.apply_scroll_request(
                            target_id, 0.0, row_top,
                          )
                        } else if vh > 0.0 && row_bot > sy + vh {
                          let target_y = row_bot - vh
                          let _ = self.scene.apply_scroll_request(
                            target_id,
                            0.0,
                            if target_y > 0.0 {
                              target_y
                            } else {
                              0.0
                            },
                          )
                        }
                      }
                    }
                  }
                  _ => ()
                }
              }
            }
            _ => ()
          }
        }
    }
  }
  self.pending_scroll_requests.clear()
}

///|
/// Reconcile any pending `dirty_view` changes and immediately publish outbound IME model & cursor
/// channels without encoding or submitting a frame (P3.1 cross-window / HostCommand focus barrier).
pub fn[State, Msg, H : HostOutboundPort] Runtime::sync_ime_outbound(
  self : Runtime[State, Msg],
  host : H,
) -> Unit {
  if self.disposed {
    return
  }
  let work_map = self.work_map
  let list_active_work = self.list_active_work
  work_map.clear()
  list_active_work.clear()
  self.reconcile_and_check_ime(work_map, list_active_work, host)
  self.sync_ime_owner_change(work_map, host)
  self.publish_ime_model_channel(host)
  self.sync_cursor(host)
}

///|
/// Ingest a batch of `HostEvent`s, advance state/streams/reconcile, and immediately publish the
/// outbound IME model & cursor channels without encoding or submitting. Line
/// edits may synchronously resolve stale layout (`docs/phase3-spec.md` §2.1).
/// Allows a multi-window coordinator to drain an interleaved `A -> B -> A` ledger in exact arrival
/// order, sync IME across every focus boundary, acknowledge the barrier, and render each dirty
/// window at most once per display tick.
pub fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] Runtime::process_events_with_host(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  host : H,
  clipboard : C,
) -> Unit {
  if self.disposed {
    return
  }
  let work_map = self.work_map
  let list_active_work = self.list_active_work
  work_map.clear()
  list_active_work.clear()
  self.apply_events_and_sync_ime(
    events,
    now_ns,
    shaper,
    host,
    clipboard,
    work_map,
    list_active_work,
    rendering=false,
  )
}

///|
/// Run commands first so an accepted Append arrives in the same batch.
/// Either a clipboard callback or an append handler can dispose the runtime.
fn[State, Msg] Runtime::finish_batch(self : Runtime[State, Msg]) -> Bool {
  self.drive_commands()
  guard !self.disposed else { return false }
  self.drain_streams()
  !self.disposed
}

///|
fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] Runtime::apply_events_and_sync_ime(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  host : H,
  clipboard : C,
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  rendering~ : Bool,
) -> Unit {
  if !events.is_empty() {
    self.unsupported_feature_halted = false
  }

  // 0. If external `dispatch_msg` dirtied the view between frames (e.g. ForceOverrideA / HideA /
  //    DisableA), reconcile authoritative state BEFORE processing incoming events so new edits
  //    never clobber external updates and cross-frame composition overrides immediately discard_ime.
  self.reconcile_and_check_ime(work_map, list_active_work, host)

  if self.sync_tooltip() {
    self.reconcile_and_check_ime(work_map, list_active_work, host)
  }
  // 1. Apply events in strict FIFO order
  for ev in events {
    match ev {
      Pointer(_, ev_now_ns, seq_id, phase, button, modifiers, x_pt, y_pt) =>
        self.handle_pointer_event(
          ev_now_ns, seq_id, phase, button, modifiers, x_pt, y_pt, work_map, list_active_work,
          shaper, host,
        )
      Scroll(_, ev_ns, phase, momentum, precise, _, x_pt, y_pt, dx_pt, dy_pt) =>
        if self.scene.apply_scroll_ext(
            ev_ns, phase, momentum, precise, x_pt, y_pt, dx_pt, dy_pt,
          ) {
          self.scene.clear_hover_latch()
        }
      Key(
        _,
        _,
        keycode,
        modifiers,
        phase,
        composing_before,
        synthetic_ime_only,
        ev_session_id,
        ev_edit_seq,
        unmod_chars,
        interps,
      ) => {
        // Reconcile any prior in-batch state mutation (e.g. an earlier Key's text edit filtering
        // a Command Palette) so L1a ActiveDescendant, L2.5, L3 keymap, and L4 focus always read
        // the up-to-date controlled tree while preserving single-Key interps order intact.
        self.reconcile_and_check_ime(work_map, list_active_work, host)
        // Unified single-owner keyboard arbitration: L0 -> L1a -> L1 -> L2 -> L2.5 -> L3 -> L4
        // (`docs/phase2-batch2-spec.md` §2.2).
        let mut consumed = false
        let chord = @engine.normalize_chord(keycode, modifiers, unmod_chars)
        // Modal autofocus settles after layout. Block input to the old owner
        // immediately, without publishing an extra inactive IME session.
        let fid = self.scene.focused_id()
        let inert = fid.is_present() &&
          !self.scene.is_node_interactive_in_stack(fid)
        let owner = if inert {
          @engine.StableId::invalid()
        } else {
          self.ime_owner
        }
        let stale_session = ev_session_id != 0U &&
          ev_session_id != self.ime_session_id
        // L0: Unfocused window or stale-session IME packets never route to any downstream layer.
        if !self.window_focused ||
          stale_session ||
          (inert && !@engine.is_cancel_chord(chord)) {
          consumed = true
        }
        if !consumed && owner.is_present() {
          match self.get_text_input_action(owner) {
            Some(act) => {
              let dup_seq = ev_edit_seq > 0UL &&
                ev_edit_seq <= self.ime_confirmed_seq
              if dup_seq {
                consumed = true
              } else {
                let mut cur_act = act
                let mut cur_w = match work_map.get(stable_key(owner)) {
                  Some(w) => w
                  None => cur_act.value.normalized()
                }
                // L1a: Independent pre-scan before empty/non-empty interps split (preserves
                // `[Sel(7), InsertText]` trailing-insert order in L1). Routes Combobox
                // ActiveDescendant navigation (`Up/Down/Ctrl+N/P/PageUp/PageDown/Return`)
                // strictly when non-composing, non-synthetic, and zero IME mutations exist.
                let mut pre_has_ime_mutation = false
                for interp in interps {
                  match interp {
                    InsertText(_, _, _)
                    | SetMarkedText(_, _, _, _, _, _)
                    | UnmarkText => {
                      pre_has_ime_mutation = true
                      break
                    }
                    _ => ()
                  }
                }
                if !pre_has_ime_mutation &&
                  !composing_before &&
                  !cur_w.has_marked() &&
                  !synthetic_ime_only &&
                  (phase is Down || phase is Repeat) {
                  if self.get_active_descendant_action(owner) is Some(ad) {
                    if interps.length() == 1 {
                      match interps[0] {
                        Selector(c) if c == @engine.sel_move_up =>
                          consumed = self.apply_ad_step(
                            owner, ad, -1, work_map, list_active_work, host,
                          )
                        Selector(c) if c == @engine.sel_move_down =>
                          consumed = self.apply_ad_step(
                            owner, ad, 1, work_map, list_active_work, host,
                          )
                        Selector(c) if c == @engine.sel_insert_newline &&
                          !cur_act.multiline &&
                          phase is Down =>
                          consumed = self.apply_ad_activate(
                            owner, ad, work_map, list_active_work, host,
                          )
                        _ => ()
                      }
                    } else if interps.is_empty() &&
                      modifiers == 0U &&
                      (
                        keycode == @engine.vk_page_up ||
                        keycode == @engine.vk_page_down
                      ) {
                      let dir = if keycode == @engine.vk_page_up {
                        -1
                      } else {
                        1
                      }
                      let page = self.ad_page_step(owner, ad, direction=dir)
                      let delta = if dir < 0 { -page } else { page }
                      consumed = self.apply_ad_step(
                        owner, ad, delta, work_map, list_active_work, host,
                      )
                    }
                    if consumed &&
                      ev_session_id == self.ime_session_id &&
                      ev_edit_seq > self.ime_confirmed_seq {
                      self.ime_confirmed_seq = ev_edit_seq
                    }
                  }
                }
                // L1 (IME / Cocoa selectors) & L2 (built-in Cmd+A/C/X/V via normalize_chord)
                if !consumed {
                  if !interps.is_empty() {
                    let mut any_interp_consumed = false
                    let mut had_ime_mutation = false
                    let mut all_selectors = true
                    for interp in interps {
                      if !(interp is Selector(_)) {
                        all_selectors = false
                      }
                      match interp {
                        Selector(code) if code == @engine.sel_insert_newline &&
                          !cur_act.multiline =>
                          if composing_before ||
                            had_ime_mutation ||
                            cur_w.has_marked() {
                            // Hardware Return that committed composition in the same Key MUST NEVER
                            // trigger form on_submit!
                            any_interp_consumed = true
                          } else if cur_act.on_submit is Some(sub) {
                            self.dispatch_msg(sub(cur_w.committed_text()))
                            any_interp_consumed = true
                            self.reconcile_and_check_ime(
                              work_map, list_active_work, host,
                            )
                            if self.ime_owner != owner {
                              break
                            }
                            match self.get_text_input_action(owner) {
                              Some(next_act) => {
                                cur_act = next_act
                                cur_w = next_act.value.normalized()
                              }
                              None => break
                            }
                          }
                        Selector(code) if (
                            code == @engine.sel_insert_tab ||
                            code == @engine.sel_insert_backtab
                          ) &&
                          !composing_before &&
                          !cur_w.has_marked() =>
                          if cur_act.multiline &&
                            cur_act.tab_inserts &&
                            (modifiers & @engine.mod_ctrl) == 0U {
                            // Probe 2 empirical catch: macOS Shift+Tab emits `insertTab:` with
                            // `mod_shift` set rather than `insertBacktab:`.
                            let is_dedent = code == @engine.sel_insert_backtab ||
                              (modifiers & @engine.mod_shift) != 0U
                            if is_dedent {
                              match cur_w.apply_dedent() {
                                Some((proposed, bounds)) => {
                                  let (sel_s, sel_e) = cur_w.selection_range()
                                  let kind : @engine.EditOpKind = if sel_s ==
                                    sel_e {
                                    Delete
                                  } else {
                                    Replace
                                  }
                                  cur_w = self.commit_text_edit(
                                    owner,
                                    cur_act,
                                    cur_w,
                                    proposed,
                                    false,
                                    work_map,
                                    op_kind=Some(kind),
                                    edit_bounds=Some(bounds),
                                  )
                                  let sess_before = self.ime_session_id
                                  self.reconcile_and_check_ime(
                                    work_map, list_active_work, host,
                                  )
                                  if self.ime_owner != owner ||
                                    self.ime_session_id != sess_before {
                                    any_interp_consumed = true
                                    break
                                  }
                                  match self.get_text_input_action(owner) {
                                    Some(next_act) => {
                                      cur_act = next_act
                                      cur_w = match
                                        work_map.get(stable_key(owner)) {
                                        Some(w) => w
                                        None => next_act.value.normalized()
                                      }
                                    }
                                    None => {
                                      any_interp_consumed = true
                                      break
                                    }
                                  }
                                }
                                None => ()
                              }
                            } else {
                              let (sel_s, sel_e) = cur_w.selection_range()
                              let (proposed, bounds) = cur_w.apply_indent()
                              let kind : @engine.EditOpKind = if sel_s == sel_e {
                                Insert
                              } else {
                                Replace
                              }
                              cur_w = self.commit_text_edit(
                                owner,
                                cur_act,
                                cur_w,
                                proposed,
                                false,
                                work_map,
                                op_kind=Some(kind),
                                edit_bounds=Some(bounds),
                              )
                              let sess_before = self.ime_session_id
                              self.reconcile_and_check_ime(
                                work_map, list_active_work, host,
                              )
                              if self.ime_owner != owner ||
                                self.ime_session_id != sess_before {
                                any_interp_consumed = true
                                break
                              }
                              match self.get_text_input_action(owner) {
                                Some(next_act) => {
                                  cur_act = next_act
                                  cur_w = match
                                    work_map.get(stable_key(owner)) {
                                    Some(w) => w
                                    None => next_act.value.normalized()
                                  }
                                }
                                None => {
                                  any_interp_consumed = true
                                  break
                                }
                              }
                            }
                            any_interp_consumed = true
                          }
                        _ => {
                          match interp {
                            InsertText(_, _, _)
                            | SetMarkedText(_, _, _, _, _, _)
                            | UnmarkText => had_ime_mutation = true
                            _ => ()
                          }
                          let (proposed, did_consume) = match interp {
                            Selector(code) if !cur_w.has_marked() &&
                              @engine.is_visual_line_selector(code) =>
                              match
                                self.line_edit_shape(owner, cur_w.text, shaper) {
                                Some((shape, size)) =>
                                  cur_w.apply_key_interp(
                                    interp,
                                    shaper,
                                    Some(shape),
                                    size,
                                    multiline=cur_act.multiline,
                                  )
                                None => (cur_w, true)
                              }
                            _ =>
                              cur_w.apply_key_interp(
                                interp,
                                shaper,
                                None,
                                14.0,
                                multiline=cur_act.multiline,
                              )
                          }
                          if did_consume {
                            any_interp_consumed = true
                            // Derive O(delta) EditOpKind & UTF-16 edit bounds for non-composing edits
                            // so 1M-CU documents never pay O(n) scans per keystroke.
                            let (op_k, op_b) : (
                              @engine.EditOpKind?,
                              (Int32, Int32, Int32)?,
                            ) = if !cur_w.has_marked() && !proposed.has_marked() {
                              let (sel_s, sel_e) = cur_w.selection_range()
                              match interp {
                                InsertText(repl_s, repl_l, _s) => {
                                  let (rs, re) = if repl_s >= 0 {
                                    @engine.align_utf16_range_outward(
                                      cur_w.text,
                                      repl_s,
                                      repl_s +
                                      (if repl_l > 0 { repl_l } else { 0 }),
                                    )
                                  } else {
                                    (sel_s, sel_e)
                                  }
                                  let new_e = rs +
                                    (
                                      proposed.text.length() -
                                      cur_w.text.length() +
                                      (re - rs)
                                    )
                                  let k : @engine.EditOpKind = if rs == re {
                                    Insert
                                  } else if new_e == rs {
                                    Delete
                                  } else {
                                    Replace
                                  }
                                  (Some(k), Some((rs, re, new_e)))
                                }
                                Selector(code) =>
                                  if code == @engine.sel_insert_newline {
                                    let k : @engine.EditOpKind = if sel_s ==
                                      sel_e {
                                      Insert
                                    } else {
                                      Replace
                                    }
                                    (Some(k), Some((sel_s, sel_e, sel_s + 1)))
                                  } else if code == @engine.sel_delete_backward ||
                                    code == @engine.sel_delete_forward ||
                                    code == @engine.sel_delete_word_backward ||
                                    code == @engine.sel_delete_word_forward ||
                                    code ==
                                    @engine.sel_delete_to_beginning_of_line {
                                    let delta = cur_w.text.length() -
                                      proposed.text.length()
                                    if delta > 0 {
                                      let del_s = proposed.focus
                                      (
                                        Some(Delete),
                                        Some((del_s, del_s + delta, del_s)),
                                      )
                                    } else {
                                      (None, None)
                                    }
                                  } else {
                                    (None, None)
                                  }
                                _ => (None, None)
                              }
                            } else {
                              (None, None)
                            }
                            // Skip custom filter while composing so TSM mirror never diverges
                            cur_w = self.commit_text_edit(
                              owner,
                              cur_act,
                              cur_w,
                              proposed,
                              proposed.has_marked(),
                              work_map,
                              op_kind=op_k,
                              edit_bounds=op_b,
                            )
                            // Reconcile controlled state between interps so an app override or
                            // owner/session change during an earlier interp is immediately observed
                            // and abandons remaining stale interps in the same Key event.
                            let sess_before = self.ime_session_id
                            self.reconcile_and_check_ime(
                              work_map, list_active_work, host,
                            )
                            if self.ime_owner != owner ||
                              self.ime_session_id != sess_before {
                              break
                            }
                            match self.get_text_input_action(owner) {
                              Some(next_act) => {
                                cur_act = next_act
                                cur_w = match work_map.get(stable_key(owner)) {
                                  Some(w) => w
                                  None => next_act.value.normalized()
                                }
                              }
                              None => break
                            }
                          }
                        }
                      }
                    }
                    if ev_session_id == self.ime_session_id &&
                      ev_edit_seq > self.ime_confirmed_seq {
                      self.ime_confirmed_seq = ev_edit_seq
                    }
                    // F1 bubbling gate: only bubble when EVERY interp is an unconsumed Selector
                    // with zero IME mutations, non-synthetic, and non-composing before & after.
                    let may_bubble = all_selectors &&
                      !any_interp_consumed &&
                      !had_ime_mutation &&
                      !synthetic_ime_only &&
                      !composing_before &&
                      !cur_w.has_marked()
                    consumed = !may_bubble
                  } else {
                    if ev_session_id == self.ime_session_id &&
                      ev_edit_seq > self.ime_confirmed_seq {
                      self.ime_confirmed_seq = ev_edit_seq
                    }
                    if synthetic_ime_only ||
                      composing_before ||
                      cur_w.has_marked() {
                      // Composing or synthetic keys MUST NEVER leak to L2/L2.5/L3/L4
                      // (blocks Cmd+K, Esc, Return, Tab during active IME composition).
                      consumed = true
                    } else if phase is Down || phase is Repeat {
                      // L2: Built-in TextInput primary-mod A/C/X/V via single-source normalize_chord
                      let pmod = self.primary_mod
                      let chord_a = @engine.chord_char(pmod, 'a')
                      let chord_c = @engine.chord_char(pmod, 'c')
                      let chord_x = @engine.chord_char(pmod, 'x')
                      let chord_v = @engine.chord_char(pmod, 'v')
                      if chord == chord_a {
                        let proposed = cur_w.apply_select_all()
                        let _ = self.commit_text_edit(
                          owner, cur_act, cur_w, proposed, true, work_map,
                        )
                        consumed = true
                      } else if chord == chord_c {
                        let sel = cur_w.selected_text()
                        if sel.length() > 0 {
                          let _ = clipboard.set_text(sel)
                        }
                        consumed = true
                      } else if chord == chord_x {
                        let (sel_s, sel_e) = cur_w.selection_range()
                        let (proposed, cut) = cur_w.apply_cut()
                        if cut.length() > 0 && clipboard.set_text(cut) {
                          let _ = self.commit_text_edit(
                            owner,
                            cur_act,
                            cur_w,
                            proposed,
                            false,
                            work_map,
                            op_kind=Some(Cut),
                            edit_bounds=Some((sel_s, sel_e, sel_s)),
                          )
                        }
                        consumed = true
                      } else if chord == chord_v {
                        if (self.shell_caps & shell_cap_sync_clipboard) != 0U {
                          let (sel_s, sel_e) = cur_w.selection_range()
                          let pasted = clipboard.get_text()
                          if pasted.length() > 0 {
                            let proposed = cur_w.apply_paste(
                              pasted,
                              multiline=cur_act.multiline,
                            )
                            let _ = self.commit_text_edit(
                              owner,
                              cur_act,
                              cur_w,
                              proposed,
                              false,
                              work_map,
                              op_kind=Some(Paste),
                              edit_bounds=Some((sel_s, sel_e, proposed.focus)),
                            )
                          }
                        }
                        consumed = true
                      } else if cur_act.multiline &&
                        (
                          keycode == @engine.vk_page_up ||
                          keycode == @engine.vk_page_down
                        ) &&
                        (modifiers & (@engine.mod_ctrl | @engine.mod_meta)) ==
                        0U {
                        // L1/L2 multiline PageUp / PageDown using editor's own
                        // viewport height and preserving sticky `goal_x_pt` (§3.1.3 & Probe 2).
                        let shape = self.line_edit_shape(
                          owner,
                          cur_w.text,
                          shaper,
                        )
                        let vh : Float = match self.scene.layout_rect(owner) {
                          Some(r) if r.h > 0.0 =>
                            if self.viewport_h_pt > 0.0 &&
                              r.h > self.viewport_h_pt {
                              self.viewport_h_pt
                            } else {
                              r.h
                            }
                          _ => self.viewport_h_pt
                        }
                        let dir = if keycode == @engine.vk_page_up {
                          -1
                        } else {
                          1
                        }
                        let expand = (modifiers & @engine.mod_shift) != 0U
                        let proposed = match shape {
                          Some((paragraph, size)) =>
                            cur_w.apply_page_move(
                              dir,
                              vh,
                              expand,
                              shaper,
                              Some(paragraph),
                              size,
                            )
                          None => cur_w
                        }
                        let _ = self.commit_text_edit(
                          owner, cur_act, cur_w, proposed, true, work_map,
                        )
                        consumed = true
                      }
                    }
                  }
                }
              }
            }
            None => ()
          }
        }
        // L2.5: Focused non-TextInput control navigation:
        // (1) ActiveDescendant Up/Down/PageUp/PageDown/Return
        // (2) Roving focus-group arrows / Home / End
        // (3) Space (49) click activation (Return is left for L3 keymap default button)
        if !consumed &&
          !synthetic_ime_only &&
          !composing_before &&
          !inert &&
          !owner.is_present() {
          let fid = self.scene.focused_id()
          if self.scene.is_valid(fid) &&
            (self.scene.control_flags_of(fid) & @engine.ctrl_disabled) == 0U {
            // Select handles Space before generic activation.
            if (
                phase is Down ||
                (
                  phase is Repeat &&
                  (keycode == @engine.vk_up || keycode == @engine.vk_down)
                )
              ) &&
              self.pending_ax_by_pk.get(stable_key(fid)) is Some(data) &&
              data.meta.role() is ComboBox(_) &&
              self.scene.action_ref(fid) is Some((scope, slot)) {
              for binding in data.bindings {
                let (key, cmd) = binding
                if chord == key &&
                  self.pending_actions.dispatch_command(scope, slot, cmd)
                  is Some(msg) {
                  self.dispatch_msg(msg)
                  self.reconcile_and_check_ime(work_map, list_active_work, host)
                  consumed = true
                  break
                }
              }
            }
            if !consumed && self.get_active_descendant_action(fid) is Some(ad) {
              if (phase is Down || phase is Repeat) && modifiers == 0U {
                if keycode == @engine.vk_up {
                  consumed = self.apply_ad_step(
                    fid, ad, -1, work_map, list_active_work, host,
                  )
                } else if keycode == @engine.vk_down {
                  consumed = self.apply_ad_step(
                    fid, ad, 1, work_map, list_active_work, host,
                  )
                } else if keycode == @engine.vk_page_up {
                  let page = self.ad_page_step(fid, ad, direction=-1)
                  consumed = self.apply_ad_step(
                    fid,
                    ad,
                    -page,
                    work_map,
                    list_active_work,
                    host,
                  )
                } else if keycode == @engine.vk_page_down {
                  let page = self.ad_page_step(fid, ad, direction=1)
                  consumed = self.apply_ad_step(
                    fid, ad, page, work_map, list_active_work, host,
                  )
                }
              }
              if !consumed &&
                phase is Down &&
                modifiers == 0U &&
                (
                  keycode == @engine.vk_return ||
                  keycode == @engine.vk_keypad_enter
                ) {
                consumed = self.apply_ad_activate(
                  fid, ad, work_map, list_active_work, host,
                )
              }
            }
            let mut activate = @engine.StableId::invalid()
            if !consumed &&
              (phase is Down || phase is Repeat) &&
              modifiers == 0U &&
              (
                keycode == @engine.vk_home ||
                keycode == @engine.vk_end ||
                keycode == @engine.vk_left ||
                keycode == @engine.vk_right ||
                keycode == @engine.vk_down ||
                keycode == @engine.vk_up
              ) {
              if self.scene.apply_roving_arrow(
                  keycode,
                  self.viewport_w_pt,
                  self.viewport_h_pt,
                ) {
                self.sync_ime_owner_change(work_map, host)
                consumed = true
                let target = self.scene.focused_id()
                if target != fid &&
                  (
                    self.scene.control_flags_of(target) &
                    @engine.ctrl_roving_choice
                  ) !=
                  0U {
                  activate = target
                }
              }
            }
            if !consumed &&
              phase is Down &&
              modifiers == 0U &&
              keycode == @engine.vk_space {
              activate = fid
            }
            if activate.is_present() {
              match self.scene.action_ref(activate) {
                Some((scope, slot)) =>
                  if self.pending_actions.dispatch_click(scope, slot)
                    is Some(msg) {
                    self.dispatch_msg(msg)
                    self.reconcile_and_check_ime(
                      work_map, list_active_work, host,
                    )
                    consumed = true
                  }
                None => ()
              }
            }
          }
        }
        let active_composing = if owner.is_present() {
          match work_map.get(stable_key(owner)) {
            Some(w) => w.has_marked()
            None =>
              match self.get_text_input_action(owner) {
                Some(a) => a.value.has_marked()
                None => false
              }
          }
        } else {
          false
        }
        // L3: Keymap & Cancel/Dismiss bubbling against frozen `accepted_keymap` / `accepted_actions`.
        // Fires on `phase is Down` only (prevents key-repeat storms on modal dismiss / commands).
        if !consumed &&
          !synthetic_ime_only &&
          !composing_before &&
          !active_composing &&
          phase is Down &&
          chord != 0U {
          if @engine.is_cancel_chord(chord) && self.drag is Some(_) {
            // An active drag owns Cancel: end it and its capture before any layer sees Esc.
            let _ = self.cancel_pointer_capture()
            self.reconcile_and_check_ime(work_map, list_active_work, host)
            consumed = true
          } else if @engine.is_cancel_chord(chord) &&
            self.tooltip_visible != 0UL {
            self.tooltip_suppressed.push(self.tooltip_visible)
            consumed = true
          } else if @engine.is_cancel_chord(chord) &&
            self.scene.unpublished_modal_dismiss() is Some((scope, slot)) &&
            self.pending_actions.dispatch_dismiss(scope, slot) is Some(msg) {
            self.dispatch_msg(msg)
            self.reconcile_and_check_ime(work_map, list_active_work, host)
            consumed = true
          } else {
            match self.scene.resolve_keymap_dispatch(chord) {
              Command(_, scope, slot, cmd_id) =>
                if self.accepted_actions.dispatch_command(scope, slot, cmd_id)
                  is Some(msg) {
                  self.dispatch_msg(msg)
                  self.reconcile_and_check_ime(work_map, list_active_work, host)
                  consumed = true
                }
              Dismiss(_, scope, slot) =>
                if self.accepted_actions.dispatch_dismiss(scope, slot)
                  is Some(msg) {
                  self.dispatch_msg(msg)
                  self.reconcile_and_check_ime(work_map, list_active_work, host)
                  consumed = true
                }
              NoMatch => ()
            }
          }
        }
        // L4: Tab / Shift+Tab focus traversal honoring active Trap & Roving single-stop rules,
        // plus Ctrl+Tab / Ctrl+Shift+Tab focus escape from `tab_inserts=true` multiline editors
        // (`docs/phase3-spec.md` §3.1.3 & §6 Probe 2).
        if !consumed &&
          !synthetic_ime_only &&
          !composing_before &&
          !active_composing &&
          (phase is Down || phase is Repeat) &&
          (modifiers & (@engine.mod_alt | @engine.mod_meta)) == 0U &&
          (keycode == @engine.vk_tab || unmod_chars == "\t") {
          // Cancel before traversing, including Ctrl+Tab. A held trigger must
          // not reopen its popup on pointer-up after focus has moved.
          let fid = self.scene.focused_id()
          if fid.is_present() &&
            self.pending_ax_by_pk.get(stable_key(fid)) is Some(data) &&
            data.meta.role() is ComboBox(open) {
            if self.scene.captured_pointer().is_present() {
              let _ = self.cancel_pointer_capture()
            }
            if open &&
              self.scene.action_ref(fid) is Some((scope, slot)) &&
              self.pending_actions.dispatch_click(scope, slot) is Some(close) {
              self.dispatch_msg(close)
              self.reconcile_and_check_ime(work_map, list_active_work, host)
            }
          }
          let backwards = (modifiers & @engine.mod_shift) != 0U
          if self.scene.apply_tab_in_scope(
              backwards,
              self.viewport_w_pt,
              self.viewport_h_pt,
            ) {
            self.sync_ime_owner_change(work_map, host)
          }
        }
      }
      Signal(_, _, sig) =>
        self.handle_signal_event(sig, work_map, list_active_work, host)
    }
    if self.sync_tooltip() {
      self.reconcile_and_check_ime(work_map, list_active_work, host)
    }
  }

  // Advance engine-side discrete scroll inertia (never runs under OS native momentum)
  let _ = self.scene.tick_scroll_inertia(now_ns)

  // Dispatch any M1.2 on_scroll_settled callbacks settled by OS momentum end or engine inertia stop
  for item in self.scene.take_scroll_settled() {
    let (_, scope, slot, sx, sy) = item
    if self.accepted_actions.dispatch_scroll_settled(scope, slot, sx, sy)
      is Some(msg) {
      self.dispatch_msg(msg)
    }
  }

  guard self.finish_batch() else { return }

  // A task is one final batch per render, outside layout and submission retries.
  // Input, command replies and posted streams can all have replaced the task.
  if rendering &&
    !self.occluded &&
    !self.unsupported_feature_halted &&
    self.frame_task is Some(select) &&
    select(self.state) is Some(msg) {
    self.dispatch_msg(msg)
    guard self.finish_batch() else { return }
  }

  // 2. View -> lower -> reconcile (only if DIRTY_VIEW) + post-reconcile IME ownership & override check
  self.reconcile_and_check_ime(work_map, list_active_work, host)

  // Model channel publishes IMMEDIATELY after apply+reconcile (before occluded/idle early return,
  // regardless of SubmitResult so Retry never stalls TSM state).
  self.publish_ime_model_channel(host)
  self.sync_cursor(host)
}

///|
fn var_vl_needs_window(
  index : @engine.VarHeightIndex,
  cur_sy : Double,
  vh : Double,
  overscan_pt : Double,
  cur_s : Int32,
  cur_e : Int32,
  total : Int32,
) -> (Bool, Int32, Int32) {
  let (want_s, want_e) = index.visible_window(cur_sy, vh, overscan_pt~)
  let (inner_s, inner_e) = index.visible_window(
    cur_sy,
    vh,
    overscan_pt=overscan_pt * 0.5,
  )
  let (outer_s, outer_e) = index.visible_window(
    cur_sy,
    vh,
    overscan_pt=overscan_pt * 1.5,
  )
  let needs = (cur_s != want_s || cur_e != want_e) &&
    (
      cur_s > inner_s ||
      cur_e < inner_e ||
      cur_s < outer_s ||
      cur_e > outer_e ||
      cur_e > total ||
      cur_s < 0 ||
      (cur_s == cur_e && want_s < want_e)
    )
  (needs, want_s, want_e)
}

///|
/// Narrowed under-coverage check for `var_vl_unconverged` continuation frames:
/// over-mounted/paged superset windows cover the viewport and MUST NOT keep the runtime awake.
fn var_vl_under_covered(
  index : @engine.VarHeightIndex,
  cur_sy : Double,
  vh : Double,
  overscan_pt : Double,
  cur_s : Int32,
  cur_e : Int32,
  total : Int32,
) -> Bool {
  let (inner_s, inner_e) = index.visible_window(
    cur_sy,
    vh,
    overscan_pt=overscan_pt * 0.5,
  )
  cur_s > inner_s ||
  cur_e < inner_e ||
  cur_e > total ||
  cur_s < 0 ||
  (cur_s == cur_e && inner_s < inner_e)
}

///|
fn clamp_row_anchor_off(off : Double, rh : Double) -> Double {
  if off.is_nan() || off.is_inf() || off <= 0.0 || rh <= 0.0 {
    return 0.0
  }
  if off >= rh {
    if rh > 0.015625 {
      rh - 0.015625
    } else {
      0.0
    }
  } else {
    off
  }
}

///|
fn compute_var_vl_target_sy(
  vst : VarVlRuntimeState,
  anchor_mode : @engine.VarListAnchorMode,
  vh : Double,
  cur_sy : Double,
) -> Double {
  let total = vst.index.len()
  match vst.frame_anchor {
    Some(RestoreRow(rr, ro)) if total > 0 => {
      let r = rr.clamp(min=0, max=total - 1)
      let clamped_off = clamp_row_anchor_off(ro, vst.index.row_h_pt(r))
      vst.index.prefix_pt(r) + clamped_off
    }
    Some(RevealRow(rev_r, align_top)) if total > 0 => {
      let vr = rev_r.clamp(min=0, max=total - 1)
      let rtop = vst.index.prefix_pt(vr)
      let rbot = rtop + vst.index.row_h_pt(vr)
      if align_top {
        rtop
      } else if rbot > vh {
        rbot - vh
      } else {
        0.0
      }
    }
    Some(PixelAnchor(px_sy)) =>
      if anchor_mode is BottomAnchor && vst.pinned_bottom {
        if vst.index.total_h_pt() > vh {
          vst.index.total_h_pt() - vh
        } else {
          0.0
        }
      } else {
        px_sy
      }
    _ =>
      if anchor_mode is BottomAnchor && vst.pinned_bottom {
        if vst.index.total_h_pt() > vh {
          vst.index.total_h_pt() - vh
        } else {
          0.0
        }
      } else {
        match vst.frame_anchor {
          Some(RowAnchor(ar, ao)) if total > 0 => {
            let r = ar.clamp(min=0, max=total - 1)
            let clamped_off = clamp_row_anchor_off(ao, vst.index.row_h_pt(r))
            vst.index.prefix_pt(r) + clamped_off
          }
          _ => cur_sy
        }
      }
  }
}

///|
/// Pre-layout variable-height VirtualList edit-log consumption and anchor remapping
/// (`docs/phase3-spec.md` §3.2.3). Runs strictly once per frame BEFORE `run_layout`.
fn[State, Msg] Runtime::sync_var_vl_edits_before_layout(
  self : Runtime[State, Msg],
) -> Unit {
  if !self.pending_actions.has_var_vl {
    if !self.var_vl_states.is_empty() {
      self.var_vl_states.clear()
      self.var_vl_unconverged = false
    }
    self.scene.prune_var_vl_indexed_heights()
    return
  }
  let live_ids = self.scene.collect_var_vl_ids()
  if live_ids.is_empty() {
    if !self.var_vl_states.is_empty() {
      self.var_vl_states.clear()
      self.var_vl_unconverged = false
    }
    self.scene.prune_var_vl_indexed_heights()
    return
  }
  let live_keys : Map[UInt64, Bool] = Map([])
  for vl_id in live_ids {
    guard self.get_var_vl_action(vl_id) is Some(vact) else { continue }
    live_keys[vact.list_key] = true
    let vh = vact.viewport_h_pt
    let sy_before = match self.scene.scroll_offset_d(vl_id) {
      Some((_, sy)) => sy
      None => 0.0
    }
    let (vst, is_new) = match self.var_vl_states.get(vact.list_key) {
      Some(s) => (s, false)
      None => {
        let idx = @engine.VarHeightIndex::new(
          vact.total_rows,
          initial_est_pt=vact.initial_est_pt,
        )
        let init_max_sy = if idx.total_h_pt() > vh {
          idx.total_h_pt() - vh
        } else {
          0.0
        }
        let s : VarVlRuntimeState = {
          index: idx,
          last_applied_rev: vact.edit_log.rev,
          pinned_bottom: vact.anchor_mode is BottomAnchor &&
          sy_before >= init_max_sy - 4.0,
          last_anchor_row: 0,
          last_anchor_off: 0.0,
          last_anchor_content_key: 0UL,
          frame_anchor: None,
          unconverged: false,
          last_settled_sy: sy_before,
        }
        self.var_vl_states[vact.list_key] = s
        (s, true)
      }
    }
    // Retain per-list anchor across multi-frame convergence unless previous frame already
    // converged or new user scroll/inertia moved `sy_before` away from `last_settled_sy`.
    if !vst.unconverged {
      vst.frame_anchor = None
    } else {
      let sy_delta = if sy_before > vst.last_settled_sy {
        sy_before - vst.last_settled_sy
      } else {
        vst.last_settled_sy - sy_before
      }
      if sy_delta > 0.0001 {
        vst.frame_anchor = None
        vst.unconverged = false
      }
    }

    // Update BottomAnchor pin state with 4.0 pt hysteresis against pre-edit total height
    // (skip while an unconverged non-bottom anchor such as RestoreRow/PixelAnchor is active).
    let pre_total_h = vst.index.total_h_pt()
    let pre_max_sy = if pre_total_h > vh { pre_total_h - vh } else { 0.0 }
    if vact.anchor_mode is BottomAnchor {
      if !vst.unconverged {
        if vst.pinned_bottom {
          if sy_before < pre_max_sy - 4.0 {
            vst.pinned_bottom = false
          }
        } else if sy_before >= pre_max_sy - 4.0 {
          vst.pinned_bottom = true
        }
      }
    } else {
      vst.pinned_bottom = false
    }

    // Capture current pre-edit viewport anchor from `sy_before`.
    let (cur_anchor_row, cur_anchor_off) = if vst.index.len() > 0 {
      let r = vst.index.row_at_y(sy_before)
      let p = vst.index.prefix_pt(r)
      (r, if sy_before > p { sy_before - p } else { 0.0 })
    } else {
      (0, 0.0)
    }

    let mut did_edit = is_new
    let mut remapped : VarVlFrameAnchor? = None
    if !is_new && vact.edit_log.rev != vst.last_applied_rev {
      let missed_u = vact.edit_log.rev - vst.last_applied_rev
      let edits_len = vact.edit_log.edits.length()
      if missed_u > 0U && missed_u <= edits_len.reinterpret_as_uint() {
        let missed = missed_u.reinterpret_as_int()
        let start_i = edits_len - missed
        let mut a_row = cur_anchor_row
        let mut a_off = cur_anchor_off
        let mut anchor_valid = vst.index.len() > 0
        for i = start_i; i < edits_len; i = i + 1 {
          match vact.edit_log.edits[i] {
            Append(cnt) => vst.index.push(cnt)
            Splice(pos, del, ins) => {
              let old_n = vst.index.len()
              let p = pos.clamp(min=0, max=old_n)
              let d = del.clamp(min=0, max=old_n - p)
              let k = if ins > 0 { ins } else { 0 }
              if anchor_valid {
                if a_row < p {
                  ()
                } else if a_row >= p + d {
                  a_row = a_row - d + k
                } else {
                  let next_n = old_n - d + k
                  a_row = if next_n > 0 {
                    p.clamp(min=0, max=next_n - 1)
                  } else {
                    0
                  }
                  a_off = 0.0
                }
              }
              vst.index.splice(p, d, k)
            }
            Reset(tot) => {
              vst.index.reset(tot)
              anchor_valid = false
            }
          }
        }
        vst.last_applied_rev = vact.edit_log.rev
        if vst.index.len() != vact.total_rows {
          vst.index.reset(vact.total_rows)
          anchor_valid = false
        }
        if anchor_valid && vst.index.len() > 0 {
          remapped = Some(
            RowAnchor(a_row.clamp(min=0, max=vst.index.len() - 1), a_off),
          )
        } else {
          remapped = Some(PixelAnchor(sy_before))
        }
        did_edit = true
      } else {
        // Sliding-window gap (rev advanced beyond kept history): rebuild index and
        // re-anchor by content `row_key` if provided, else preserve exact pixel `sy_before`
        // (never re-scaling a provisional index row after remeasurement!).
        let prev_ck = vst.last_anchor_content_key
        let prev_ar = vst.last_anchor_row
        let prev_ao = vst.last_anchor_off
        vst.index.reset(vact.total_rows)
        vst.last_applied_rev = vact.edit_log.rev
        if vact.row_key is Some(rk_fn) && prev_ck != 0UL && vact.total_rows > 0 {
          let mut found = -1
          let lo = (prev_ar - 2048).clamp(min=0, max=vact.total_rows - 1)
          let hi = (prev_ar + 2048).clamp(min=0, max=vact.total_rows - 1)
          for r = lo; r <= hi; r = r + 1 {
            if rk_fn(r) == prev_ck {
              found = r
              break
            }
          }
          if found < 0 {
            for r = 0; r < vact.total_rows; r = r + 1 {
              if rk_fn(r) == prev_ck {
                found = r
                break
              }
            }
          }
          if found >= 0 {
            remapped = Some(RowAnchor(found, prev_ao))
          } else {
            remapped = Some(PixelAnchor(sy_before))
          }
        } else {
          remapped = Some(PixelAnchor(sy_before))
        }
        did_edit = true
      }
    } else if !is_new && vst.index.len() != vact.total_rows {
      vst.index.reset(vact.total_rows)
      remapped = Some(PixelAnchor(sy_before))
      did_edit = true
    }

    let safe_first = vact.window_start.clamp(min=0, max=vst.index.len())
    self.scene.set_var_vl_metrics(
      vl_id,
      vact.total_rows,
      safe_first,
      vst.index.prefix_pt(safe_first),
      vst.index.total_h_pt(),
    )
    if did_edit {
      vst.unconverged = false
      if vact.anchor_mode is BottomAnchor && vst.pinned_bottom {
        vst.frame_anchor = None
        let new_sy = if vst.index.total_h_pt() > vh {
          vst.index.total_h_pt() - vh
        } else {
          0.0
        }
        self.scene.set_scroll_offset_d(vl_id, 0.0, new_sy)
      } else if remapped is Some(anc) {
        vst.frame_anchor = Some(anc)
        let new_sy = compute_var_vl_target_sy(
          vst,
          vact.anchor_mode,
          vh,
          sy_before,
        )
        self.scene.set_scroll_offset_d(vl_id, 0.0, new_sy)
      }
    }
  }
  // Prune unmounted var-VL runtime states and cold audit entries
  let dead_keys : Array[UInt64] = []
  self.var_vl_states.each(fn(k, _) {
    if live_keys.get(k) is None {
      dead_keys.push(k)
    }
  })
  for dk in dead_keys {
    self.var_vl_states.remove(dk)
  }
  self.scene.prune_var_vl_indexed_heights()
}

///|
/// Bounded `<= 2`-pass variable-height VirtualList measurement, scroll compensation,
/// and pixel-overscan window convergence (`docs/phase3-spec.md` §3.2.3).
fn[State, Msg, T : @engine.TextLayoutPort, H : HostOutboundPort] Runtime::converge_var_vl_windows(
  self : Runtime[State, Msg],
  work_map : Map[UInt64, @engine.TextEditState],
  list_active_work : Map[UInt64, Int32],
  shaper : T,
  host : H,
) -> Unit {
  self.var_vl_unconverged = false
  if !self.pending_actions.has_var_vl {
    return
  }
  let initial_ids = self.scene.collect_var_vl_ids()
  if initial_ids.is_empty() {
    return
  }
  // Capture pre-measurement viewport anchors before pass 0 so newly measured rows above
  // the viewport never shift visible content (0 px drift), and refresh BottomAnchor pin
  // state against post-Step-3.5a scroll offsets (without overriding explicit RestoreRow).
  for vl_id in initial_ids {
    guard self.get_var_vl_action(vl_id) is Some(vact) else { continue }
    guard self.var_vl_states.get(vact.list_key) is Some(vst) else { continue }
    let sy = match self.scene.scroll_offset_d(vl_id) {
      Some((_, s)) => s
      None => 0.0
    }
    let vh = vact.viewport_h_pt
    let pre_total_h = vst.index.total_h_pt()
    let pre_max_sy = if pre_total_h > vh { pre_total_h - vh } else { 0.0 }
    if vact.anchor_mode is BottomAnchor && vst.frame_anchor is None {
      vst.pinned_bottom = sy >= pre_max_sy - 4.0
    }
    if vst.frame_anchor is None && vst.index.len() > 0 {
      let ar = vst.index.row_at_y(sy)
      let ap = vst.index.prefix_pt(ar)
      vst.frame_anchor = Some(
        RowAnchor(ar, if sy > ap { sy - ap } else { 0.0 }),
      )
    }
  }

  let stalled_lists : Map[UInt64, Bool] = Map([])
  for pass = 0; pass < 2; pass = pass + 1 {
    let live_ids = self.scene.collect_var_vl_ids()
    let mut dispatched_any = false
    let dispatched_before : Map[UInt64, (Int32, Int32, Int32)] = Map([])
    for vl_id in live_ids {
      guard self.get_var_vl_action(vl_id) is Some(vact) else { continue }
      guard self.var_vl_states.get(vact.list_key) is Some(vst) else { continue }
      let vh = vact.viewport_h_pt
      let total = vst.index.len()
      let mounted_first = vact.window_start.clamp(min=0, max=total)
      let child_hs = self.scene.var_vl_child_heights(vl_id)
      let mut any_h_changed = false
      for i = 0; i < child_hs.length(); i = i + 1 {
        let row = mounted_first + i
        if row < total {
          if vst.index.set_measured(row, child_hs[i].1.to_double()) {
            any_h_changed = true
          }
        }
      }

      // Publish updated origin & total_h before scroll compensation so max_scroll_d is exact.
      self.scene.set_var_vl_metrics(
        vl_id,
        vact.total_rows,
        mounted_first,
        vst.index.prefix_pt(mounted_first),
        vst.index.total_h_pt(),
      )

      let needs_comp = any_h_changed ||
        (
          pass == 0 &&
          (
            vst.frame_anchor is Some(RevealRow(_, _)) ||
            vst.frame_anchor is Some(RestoreRow(_, _)) ||
            vst.frame_anchor is Some(PixelAnchor(_))
          )
        )
      if needs_comp {
        let cur_sy = match self.scene.scroll_offset_d(vl_id) {
          Some((_, s)) => s
          None => 0.0
        }
        let target_sy = compute_var_vl_target_sy(
          vst,
          vact.anchor_mode,
          vh,
          cur_sy,
        )
        self.scene.set_scroll_offset_d(vl_id, 0.0, target_sy)
      }

      let cur_sy = match self.scene.scroll_offset_d(vl_id) {
        Some((_, s)) => s
        None => 0.0
      }
      let (needs_window, want_s, want_e) = var_vl_needs_window(
        vst.index,
        cur_sy,
        vh,
        vact.overscan_pt,
        vact.window_start,
        vact.window_end,
        total,
      )
      if needs_window {
        dispatched_before[vact.list_key] = (
          vact.window_start,
          vact.window_end,
          vact.total_rows,
        )
        self.dispatch_msg((vact.on_window)(want_s, want_e))
        dispatched_any = true
      }
    }
    if dispatched_any {
      self.reconcile_and_check_ime(work_map, list_active_work, host)
      self.publish_ime_model_channel(host)
      self.sync_cursor(host)
      if self.scene.needs_layout() {
        self.run_layout(shaper)
      }
      // Track no-progress windows (e.g., paged/clamped/no-op apps) so they never spin at display rate.
      let after_ids = self.scene.collect_var_vl_ids()
      let mut any_progressed = false
      for vl_id in after_ids {
        guard self.get_var_vl_action(vl_id) is Some(vact) else { continue }
        match dispatched_before.get(vact.list_key) {
          Some((bs, be, bt)) =>
            if vact.window_start == bs &&
              vact.window_end == be &&
              vact.total_rows == bt {
              stalled_lists[vact.list_key] = true
            } else {
              stalled_lists.remove(vact.list_key)
              any_progressed = true
            }
          None => ()
        }
      }
      if !any_progressed {
        break
      }
    } else {
      break
    }
  }

  // Final pass: measure newly mounted rows, perform final single-shot compensation,
  // publish exact origin/total_h and indexed row heights for audit_scene_ext, re-verify
  // under-coverage (retaining per-list `frame_anchor` across multi-frame convergence until
  // coverage stabilizes), recalculate BottomAnchor pin state, and save next frame's anchor.
  let mut any_unconverged = false
  for vl_id in self.scene.collect_var_vl_ids() {
    guard self.get_var_vl_action(vl_id) is Some(vact) else { continue }
    guard self.var_vl_states.get(vact.list_key) is Some(vst) else { continue }
    let vh = vact.viewport_h_pt
    let total = vst.index.len()
    let mounted_first = vact.window_start.clamp(min=0, max=total)
    let child_hs = self.scene.var_vl_child_heights(vl_id)
    let mut any_h_changed = false
    for i = 0; i < child_hs.length(); i = i + 1 {
      let row = mounted_first + i
      if row < total {
        if vst.index.set_measured(row, child_hs[i].1.to_double()) {
          any_h_changed = true
        }
      }
    }
    self.scene.set_var_vl_metrics(
      vl_id,
      vact.total_rows,
      mounted_first,
      vst.index.prefix_pt(mounted_first),
      vst.index.total_h_pt(),
    )
    if any_h_changed {
      let cur_sy = match self.scene.scroll_offset_d(vl_id) {
        Some((_, s)) => s
        None => 0.0
      }
      let target_sy = compute_var_vl_target_sy(
        vst,
        vact.anchor_mode,
        vh,
        cur_sy,
      )
      self.scene.set_scroll_offset_d(vl_id, 0.0, target_sy)
    }
    let idx_hs : Array[Float] = Array(capacity=child_hs.length())
    for i = 0; i < child_hs.length(); i = i + 1 {
      let row = mounted_first + i
      idx_hs.push(Float::from_double(vst.index.row_h_pt(row)))
    }
    self.scene.set_var_vl_indexed_heights(vl_id, idx_hs)

    let final_sy = match self.scene.scroll_offset_d(vl_id) {
      Some((_, s)) => s
      None => 0.0
    }
    vst.last_settled_sy = final_sy
    let still_needs = !stalled_lists.contains(vact.list_key) &&
      var_vl_under_covered(
        vst.index,
        final_sy,
        vh,
        vact.overscan_pt,
        vact.window_start,
        vact.window_end,
        total,
      )
    if still_needs {
      vst.unconverged = true
      any_unconverged = true
    } else {
      vst.unconverged = false
      vst.frame_anchor = None
      // Recalculate BottomAnchor pinning from the settled post-convergence offset.
      if vact.anchor_mode is BottomAnchor {
        let final_total_h = vst.index.total_h_pt()
        let final_max_sy = if final_total_h > vh {
          final_total_h - vh
        } else {
          0.0
        }
        vst.pinned_bottom = final_sy >= final_max_sy - 4.0
      } else {
        vst.pinned_bottom = false
      }
    }
    // Always record the latest post-measurement anchor row/key/offset (including on under-covered
    // frames) so a sliding-window edit gap arriving mid-convergence re-anchors to the live row.
    if total > 0 {
      let ar = vst.index.row_at_y(final_sy)
      let ap = vst.index.prefix_pt(ar)
      vst.last_anchor_row = ar
      vst.last_anchor_off = if final_sy > ap { final_sy - ap } else { 0.0 }
      vst.last_anchor_content_key = match vact.row_key {
        Some(rk_fn) => rk_fn(ar)
        None => 0UL
      }
    } else {
      vst.last_anchor_row = 0
      vst.last_anchor_off = 0.0
      vst.last_anchor_content_key = 0UL
    }
  }
  self.var_vl_unconverged = any_unconverged
}

///|
/// Full Phase 2 frame pipeline with dual-channel `HostOutboundPort` and `ClipboardPort`.
fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] Runtime::frame_prepare_candidate(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  host : H,
  clipboard : C,
) -> (Bool, @engine.CaretGeometry?) {
  // Reuse frame-local working copy maps (keyed by full StableId gen+idx) so multiple edits within
  // the same frame reduce sequentially without allocating two fresh Maps on every tick.
  let work_map = self.work_map
  let list_active_work = self.list_active_work
  work_map.clear()
  list_active_work.clear()

  self.apply_events_and_sync_ime(
    events,
    now_ns,
    shaper,
    host,
    clipboard,
    work_map,
    list_active_work,
    rendering=true,
  )
  // A command callback may have disposed the runtime: no layout, shaping or submit after that.
  if self.disposed {
    return (false, None)
  }
  // P3.3b: Consume VarListEditLog diffs & remap anchors strictly BEFORE layout.
  self.sync_var_vl_edits_before_layout()

  // Guard ALL shaping phases of the frame (layout, VL re-layout, constrained overlay placement,
  // focus-settle re-layout, and text-edit overlay) under one bounded epoch-stability loop.
  // On mid-frame epoch drift, release every post-bump shape exactly once and restart cleanly;
  // if still unstable after 3 attempts, skip submission so the last Accepted frame stays visible.
  let mut geom_candidate : @engine.CaretGeometry? = None
  let mut epoch_attempts = 0
  let mut epoch_stable = false
  while epoch_attempts < 3 {
    epoch_attempts = epoch_attempts + 1
    let ep_before = shaper.font_epoch()
    let guard_shaper : LayoutEpochGuardShaper[T] = {
      inner: shaper,
      ep_before,
      post_bump_allocs: None,
    }

    // Sync shared host font_epoch BEFORE deciding whether layout is needed:
    // if another window triggered a shared font-table reset, a paint-only wake (e.g. WindowExposed)
    // MUST invalidate stale shapes and re-layout instead of submitting dead old-epoch shape_ids.
    if ep_before != self.scene.font_epoch() {
      self.scene.on_submit_result(
        NeedReshape,
        self.viewport_w_pt,
        self.viewport_h_pt,
      )
    }

    // 3. Layout (only if DIRTY_LAYOUT)
    if self.scene.needs_layout() {
      self.run_layout(guard_shaper)
    }

    // 3.5a Post-layout PersistSlice restore & ScrollRequest execution (sees fresh total_rows, lr.h & newly mounted nodes)
    self.step_pending_persist_restore(work_map, host)
    self.flush_pending_scroll_requests(guard_shaper)

    // 3.5b Level-triggered VirtualList window convergence (strictly at most 1 bounded pass,
    // zero while-loop): catches wheel/inertia bucket crosses, programmatic ScrollRequests,
    // total_rows shrinkage clamps, and viewport-height growth within the same frame!
    let mut vl_converged_any = false
    for vl_id in self.scene.collect_virtual_list_ids() {
      match self.scene.virtual_list_needs_bucket(vl_id) {
        Some(target_bucket) =>
          match self.scene.action_ref(vl_id) {
            Some((scope, slot)) =>
              if self.pending_actions.dispatch_scroll_bucket(
                  scope, slot, target_bucket,
                )
                is Some(msg) {
                self.dispatch_msg(msg)
                vl_converged_any = true
              }
            None => ()
          }
        None => ()
      }
    }
    if vl_converged_any {
      self.reconcile_and_check_ime(work_map, list_active_work, host)
      self.publish_ime_model_channel(host)
      self.sync_cursor(host)
      if self.scene.needs_layout() {
        self.run_layout(guard_shaper)
      }
    }
    // P3.3b: Bounded <= 2-pass variable-height VirtualList measurement, compensation & windowing.
    self.converge_var_vl_windows(work_map, list_active_work, guard_shaper, host)

    // 3.5c Post-scroll / post-VL ordered overlay placement (bottom-up, <= 2 passes per layer,
    // runs even on SCROLL/PAINT-only frames so anchored popovers track scroll with zero lag
    // and cascading AnchorLost reaches dependent submenus).
    self.place_overlays_with_anchor_lost(
      work_map, list_active_work, guard_shaper, host,
    )

    // 3.6 Post-layout focus scope settlement (AutoFocus > Restore > Trap containment)
    // followed immediately by IME owner synchronization so newly auto-focused TextInputs
    // publish TSM model & caret geometry in this exact same frame.
    if self.scene.settle_focus_scopes(self.viewport_w_pt, self.viewport_h_pt) {
      ignore(self.sync_tooltip())
      self.sync_ime_owner_change(work_map, host)
      self.reconcile_and_check_ime(work_map, list_active_work, host)
      if self.scene.needs_layout() {
        self.run_layout(guard_shaper)
      }
      self.place_overlays_with_anchor_lost(
        work_map, list_active_work, guard_shaper, host,
      )
      self.publish_ime_model_channel(host)
      self.sync_cursor(host)
    }

    self.scene.clear_all_text_overlays()
    geom_candidate = None
    if self.ime_owner.is_present() {
      match self.get_text_input_action(self.ime_owner) {
        Some(act) => {
          let auto_reveal = self.ime_edit_gen != self.ime_revealed_gen
          geom_candidate = self.scene.apply_text_edit_overlay(
            self.ime_owner,
            act.value,
            act.overlay_style,
            true,
            auto_reveal,
            self.viewport_w_pt,
            self.viewport_h_pt,
            guard_shaper,
          )
          if auto_reveal {
            self.ime_revealed_gen = self.ime_edit_gen
            self.place_overlays_with_anchor_lost(
              work_map, list_active_work, guard_shaper, host,
            )
            // Re-materialize read-only text overlay if AnchorLost triggered reconcile/layout.
            if self.ime_owner.is_present() {
              match self.get_text_input_action(self.ime_owner) {
                Some(final_act) =>
                  geom_candidate = self.scene.apply_text_edit_overlay(
                    self.ime_owner,
                    final_act.value,
                    final_act.overlay_style,
                    true,
                    false,
                    self.viewport_w_pt,
                    self.viewport_h_pt,
                    guard_shaper,
                  )
                None => geom_candidate = None
              }
            } else {
              geom_candidate = None
            }
          }
        }
        None => ()
      }
    }

    if !guard_shaper.discard_if_epoch_changed(self.scene) {
      epoch_stable = true
      break
    }
    self.scene.on_submit_result(
      NeedReshape,
      self.viewport_w_pt,
      self.viewport_h_pt,
    )
  }

  // 3.7 Synchronize logical spring targets (BEFORE occlusion early-return so messages processed
  // while occluded start/retarget at `now_ns` and clear stale `TerminalAwaitingAccept` markers).
  self.scene.sync_spring_targets(now_ns)

  // Skip submission if font_epoch kept drifting across all bounded attempts (keep dirty_layout
  // set so needs_tick() retries on the next tick and the last Accepted frame stays visible).
  if !epoch_stable {
    self.scene.mark_dirty(@engine.dirty_layout)
    return (false, None)
  }

  // 4. Encode -> submit (skip when occluded or halted; keep active springs suspended until WindowExposed)
  if self.occluded || self.unsupported_feature_halted {
    return (false, None)
  }

  // Evaluate closed-form springs & build sparse candidate_paints / candidate_local_xforms
  // (also marks DIRTY_PAINT whenever any Running or TerminalAwaitingAccept channel exists).
  let _ = self.scene.evaluate_springs_and_xforms(now_ns)

  let dirty = self.scene.dirty_flags()
  if (dirty & (@engine.dirty_paint | @engine.dirty_scroll)) == 0U {
    return (false, None)
  }

  // Pure read-only presented caret materialization (`M(text_anchor) + local_caret.origin`, 1.0x size).
  geom_candidate = self.scene.materialize_presented_caret(
    self.ime_owner,
    geom_candidate,
    self.viewport_w_pt,
    self.viewport_h_pt,
  )
  (true, geom_candidate)
}

///|
fn[State, Msg, H : HostOutboundPort] Runtime::frame_settle_final_result(
  self : Runtime[State, Msg],
  res : @engine.SubmitResult,
  base_snapshot : FixedArray[Byte],
  sidecar_snapshot : FixedArray[Byte],
  geom_candidate : @engine.CaretGeometry?,
  host : H,
) -> Unit {
  self.last_submit_rejected = !(res is Accepted)
  if res is Accepted {
    self.accepted_actions = self.pending_actions
    self.accepted_ax_by_pk = self.pending_ax_by_pk
    self.accepted_ax_max_role = self.pending_ax_max_role
    self.accepted_ax_v5 = self.pending_ax_v5
    self.last_accepted_packet = Some(base_snapshot)
    self.last_accepted_sidecar = sidecar_snapshot
  }
  // Single atomic post-submit settlement: commits springs & ext rounded clips, publishes accepted hits
  // & layers ONCE with `accepted_local_xforms`, and refreshes hover ONCE via `refresh_hover_presented()`.
  self.scene.on_submit_result_presented(
    res,
    self.viewport_w_pt,
    self.viewport_h_pt,
  )
  if res is Accepted {
    self.scene.publish_accepted_keymap()
    ignore(self.sync_tooltip())
    // Freeze immutable InspectorSnapshot at the clean Accepted boundary BEFORE on_exit_done can dirty view.
    match self.inspector_capture {
      Some(capture) =>
        self.last_accepted_inspector_snapshot = Some(
          capture(base_snapshot, sidecar_snapshot, self.host_caps),
        )
      None => ()
    }
    if self.ax_capture {
      let (ax_snap, ax_binds) = self.build_ax_snapshot_with_bindings()
      self.last_accepted_ax_snapshot = Some(ax_snap)
      self.accepted_ax_bindings = ax_binds
    }
    // Geometry channel publishes STRICTLY after SubmitResult::Accepted (including visibility-only changes)!
    if self.ime_owner.is_present() {
      match geom_candidate {
        Some(cg) => {
          let next_g = (
            self.ime_session_id,
            cg.caret_utf16,
            cg.rect_pt,
            cg.visible,
          )
          let changed = match self.last_synced_geom {
            Some((prev_s, prev_u, prev_r, prev_v)) =>
              prev_s != self.ime_session_id ||
              prev_u != cg.caret_utf16 ||
              prev_r != cg.rect_pt ||
              prev_v != cg.visible
            None => true
          }
          if changed {
            self.last_synced_geom = Some(next_g)
            host.sync_ime_geometry(
              self.ime_session_id,
              cg.caret_utf16,
              cg.rect_pt,
              cg.visible,
            )
          }
        }
        None =>
          if self.last_synced_geom is Some(_) {
            self.last_synced_geom = None
            host.sync_ime_geometry(
              self.ime_session_id,
              -1,
              @nb.Rect::zero(),
              false,
            )
          }
      }
    }
    // Exact-once single-dispatch `on_exit_done`: scan completed Exiting layers in stable order,
    // skipping None callbacks without breaking, and dispatch at most ONE Some(msg) per Accepted frame.
    for item in self.scene.completed_exit_layers() {
      let (layer_id, scope, slot) = item
      if self.accepted_actions.dispatch_overlay_exit_done(scope, slot)
        is Some(msg) {
        self.scene.mark_exit_done_dispatched(layer_id)
        self.dispatch_msg(msg)
        break
      }
    }
  }
}

///|
fn[State, Msg, P : @engine.IconPort] Runtime::sync_icons_for_frame(
  self : Runtime[State, Msg],
  icon_port : P,
  ep : UInt32,
) -> Unit {
  if ep != self.cached_icon_epoch {
    self.icon_cache.clear()
    self.cached_icon_epoch = ep
  }
  let active = self.scene.active_icon_sources()
  let used_keys : Map[String, Bool] = Map([])
  for pair in active {
    let (_, src) = pair
    used_keys[@engine.icon_source_key(src)] = true
  }
  // Evict unreferenced icon handles with atomic expected_epoch release so host iconTable stays bounded.
  let evict_keys : Array[String] = []
  for k, m in self.icon_cache {
    if !used_keys.contains(k) {
      icon_port.release_icon(m.icon_id, m.icon_epoch)
      evict_keys.push(k)
    }
  }
  for k in evict_keys {
    self.icon_cache.remove(k)
  }

  let resolved : Map[UInt64, UInt32] = Map([])
  for pair in active {
    let (id, src) = pair
    let k = @engine.icon_source_key(src)
    let metrics_opt = match self.icon_cache.get(k) {
      Some(m) if m.icon_epoch == ep => Some(m)
      _ =>
        match icon_port.resolve_icon(src) {
          Some(m) if m.icon_id > 0U && m.icon_epoch == ep => {
            self.icon_cache[k] = m
            Some(m)
          }
          Some(m) => {
            if m.icon_id > 0U {
              icon_port.release_icon(m.icon_id, m.icon_epoch)
            }
            None
          }
          None => None
        }
    }
    match metrics_opt {
      Some(m) => {
        let pk = (id.gen.to_uint64() << 32) |
          id.idx.reinterpret_as_uint().to_uint64()
        resolved[pk] = m.icon_id
      }
      None => ()
    }
  }
  self.scene.set_resolved_icons(resolved, ep)
}

///|
/// Execute one NBFP v1 frame (legacy single-packet submit; automatically renders base-only
/// icon placeholders when `needs_ext_encode()` is true).
pub fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] Runtime::frame_with_host(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  host : H,
  clipboard : C,
  submit : (FixedArray[Byte]) -> @engine.SubmitResult,
) -> @engine.SubmitResult? raise @engine.PacketError {
  if self.disposed {
    return None
  }
  let (should_submit, geom_candidate) = self.frame_prepare_candidate(
    events, now_ns, shaper, host, clipboard,
  )
  if !should_submit {
    return None
  }
  let empty_sc = FixedArray::make(0, b'\x00')
  let pkt = if self.scene.needs_ext_encode() {
    let (base_b, _, _) = self.scene.encode_ext(
      self.viewport_w_pt,
      self.viewport_h_pt,
      self.scale_factor,
      self.clear_color,
      @engine.host_cap_none,
    )
    base_b
  } else {
    self.scene.encode(
      self.viewport_w_pt,
      self.viewport_h_pt,
      self.scale_factor,
      self.clear_color,
    )
  }
  let pkt_snapshot = clone_packet_bytes(pkt)
  self.encode_runs = self.encode_runs + 1
  let res = submit(pkt)
  if res is UnsupportedFeature {
    self.unsupported_feature_halted = true
  }
  self.frame_settle_final_result(
    res, pkt_snapshot, empty_sc, geom_candidate, host,
  )
  Some(res)
}

///|
/// Execute one capability-negotiated NBFP v1 + `NBEX` v1 frame as a single atomic transaction
/// (`docs/phase2-p211-inspector-spec.md` §2.2):
/// - Intermediate `UnsupportedFeature` / `NeedIconRefresh` fallbacks NEVER settle `Scene` early
///   so terminal exiting springs retain `submitted_terminal_keys` onto fallback `Accepted`.
/// - Total in-frame submit attempts are strictly bounded (`<= 3`).
pub fn[
  State,
  Msg,
  T : @engine.TextLayoutPort,
  P : @engine.IconPort,
  H : HostOutboundPort,
  C : ClipboardPort,
] Runtime::frame_with_host_ext(
  self : Runtime[State, Msg],
  events : Array[@engine.HostEvent],
  now_ns : UInt64,
  shaper : T,
  icon_port : P,
  host : H,
  clipboard : C,
  submit : (FixedArray[Byte], FixedArray[Byte]) -> @engine.SubmitResult,
) -> @engine.SubmitResult? raise @engine.PacketError {
  if self.disposed {
    return None
  }
  let (should_submit, geom_candidate) = self.frame_prepare_candidate(
    events, now_ns, shaper, host, clipboard,
  )
  if !should_submit {
    return None
  }
  // Sample host icon_epoch ONCE for both refresh-downgrade restoration and cache sync so an
  // intervening epoch bump cannot be silently consumed by sync before restoration runs.
  let cur_icon_ep = icon_port.icon_epoch()
  if cur_icon_ep != self.cached_icon_epoch &&
    self.icon_cap_downgraded_by_refresh &&
    (self.host_caps & @engine.host_cap_r8_icon_atlas) != 0U {
    self.effective_caps = self.effective_caps | @engine.host_cap_r8_icon_atlas
    self.icon_cap_downgraded_by_refresh = false
  }
  self.sync_icons_for_frame(icon_port, cur_icon_ep)

  let mut attempts = 0
  let mut unsupported_retries = 0
  let mut icon_retries = 0
  let mut final_res : @engine.SubmitResult = Retry
  let mut final_base_snap = FixedArray::make(0, b'\x00')
  let mut final_sidecar_snap = FixedArray::make(0, b'\x00')

  while attempts < 3 {
    attempts = attempts + 1
    let (base_pkt, sidecar_pkt, sc_req_caps) = if self.scene.needs_ext_encode() {
      self.scene.encode_ext(
        self.viewport_w_pt,
        self.viewport_h_pt,
        self.scale_factor,
        self.clear_color,
        self.effective_caps,
      )
    } else {
      (
        self.scene.encode(
          self.viewport_w_pt,
          self.viewport_h_pt,
          self.scale_factor,
          self.clear_color,
        ),
        FixedArray::make(0, b'\x00'),
        0U,
      )
    }
    final_base_snap = clone_packet_bytes(base_pkt)
    final_sidecar_snap = clone_packet_bytes(sidecar_pkt)
    self.encode_runs = self.encode_runs + 1

    let res = submit(base_pkt, sidecar_pkt)
    final_res = res
    match res {
      UnsupportedFeature => {
        let prev_caps = self.effective_caps
        if sc_req_caps != 0U {
          self.effective_caps = self.effective_caps & sc_req_caps.lnot()
          // Clear refresh-recovery cause ONLY if this rejection actually implicated the icon cap
          // (preserve it across an unrelated rounded-only UnsupportedFeature!).
          if (sc_req_caps & @engine.host_cap_r8_icon_atlas) != 0U {
            self.icon_cap_downgraded_by_refresh = false
          }
        } else {
          self.effective_caps = @engine.host_cap_none
          self.icon_cap_downgraded_by_refresh = false
        }
        if self.effective_caps != prev_caps &&
          unsupported_retries < 1 &&
          attempts < 3 {
          unsupported_retries = unsupported_retries + 1
          continue
        }
        if self.effective_caps == @engine.host_cap_none {
          self.unsupported_feature_halted = true
        }
        break
      }
      NeedIconRefresh => {
        if icon_retries == 0 && attempts < 3 {
          icon_retries = 1
          for _, m in self.icon_cache {
            icon_port.release_icon(m.icon_id, m.icon_epoch)
          }
          self.icon_cache.clear()
          let refreshed_ep = icon_port.icon_epoch()
          self.cached_icon_epoch = refreshed_ep
          self.sync_icons_for_frame(icon_port, refreshed_ep)
          continue
        }
        if (self.effective_caps & @engine.host_cap_r8_icon_atlas) != 0U &&
          attempts < 3 {
          self.effective_caps = self.effective_caps &
            @engine.host_cap_r8_icon_atlas.lnot()
          self.icon_cap_downgraded_by_refresh = true
          continue
        }
        break
      }
      _ => break
    }
  }

  self.frame_settle_final_result(
    final_res, final_base_snap, final_sidecar_snap, geom_candidate, host,
  )
  Some(final_res)
}

///|
/// Apply refreshed window metrics after `SubmitResult::NeedFull` (called by host loop).
pub fn[State, Msg] Runtime::apply_need_full_metrics(
  self : Runtime[State, Msg],
  new_w_pt : Float,
  new_h_pt : Float,
  new_scale : Float,
) -> Unit {
  let pt_changed = self.set_viewport(new_w_pt, new_h_pt, new_scale)
  self.scene.on_submit_result_presented(
    NeedFull,
    self.viewport_w_pt,
    self.viewport_h_pt,
    pt_size_changed=pt_changed,
  )
}

///|
/// Synchronously cancel any active pointer capture (`Scene.captured_pointer`,
/// `captured_seq_id`, `captured_msg`, `swallowed_pointer_seq`, and `hovered` / hover-latch)
/// at an outer safe point BEFORE clearing native `activePointerSeqs` and presenting a
/// synchronous `NSMenu` popup (`docs/phase3-spec.md` §2.2.1).
/// Returns the previously captured pointer `seq_id` (or `0U` if none).
pub fn[State, Msg] Runtime::cancel_pointer_capture(
  self : Runtime[State, Msg],
) -> UInt32 {
  self.reset_click_tracker()
  let prev_seq = self.scene.cancel_active_pointer_and_hover()
  self.captured_msg = None
  self.swallowed_pointer_seq = 0U
  let _ = self.cancel_drag()
  prev_seq
}

///|
/// Standard Edit menu commands dispatched to the currently focused `text_input` while keeping
/// keyboard shortcuts (`Cmd+A/C/X/V`) strictly Runtime-owned (`docs/phase3-spec.md` §2.2.1).
#derive(Eq, Debug)
pub(all) enum StandardEditAction {
  Cut
  Copy
  Paste
  SelectAll
}

///|
/// Apply a native Edit menu command (`Cut`, `Copy`, `Paste`, `SelectAll`) to the currently
/// focused non-composing `text_input`, sharing the exact filter/clipboard/IME-sync path as L2.
pub fn[State, Msg, H : HostOutboundPort, C : ClipboardPort] Runtime::apply_standard_edit(
  self : Runtime[State, Msg],
  action : StandardEditAction,
  host : H,
  clipboard : C,
) -> Bool {
  if self.disposed {
    return false
  }
  let work_map = self.work_map
  let list_active_work = self.list_active_work
  work_map.clear()
  list_active_work.clear()
  self.reconcile_and_check_ime(work_map, list_active_work, host)
  let owner = self.ime_owner
  if !owner.is_present() || !self.scene.is_node_interactive_in_stack(owner) {
    return false
  }
  guard self.get_text_input_action(owner) is Some(cur_act) else { return false }
  let cur_w = cur_act.value.normalized()
  if cur_w.has_marked() {
    return false
  }
  let did_act = match action {
    SelectAll => {
      let proposed = cur_w.apply_select_all()
      let _ = self.commit_text_edit(
        owner, cur_act, cur_w, proposed, true, work_map,
      )
      true
    }
    Copy => {
      let sel = cur_w.selected_text()
      if sel.length() > 0 {
        let _ = clipboard.set_text(sel)
        true
      } else {
        false
      }
    }
    Cut => {
      let (sel_s, sel_e) = cur_w.selection_range()
      let (proposed, cut) = cur_w.apply_cut()
      if cut.length() > 0 && clipboard.set_text(cut) {
        let _ = self.commit_text_edit(
          owner,
          cur_act,
          cur_w,
          proposed,
          false,
          work_map,
          op_kind=Some(Cut),
          edit_bounds=Some((sel_s, sel_e, sel_s)),
        )
        true
      } else {
        false
      }
    }
    Paste => {
      let (sel_s, sel_e) = cur_w.selection_range()
      let pasted = clipboard.get_text()
      if pasted.length() > 0 {
        let proposed = cur_w.apply_paste(pasted, multiline=cur_act.multiline)
        let _ = self.commit_text_edit(
          owner,
          cur_act,
          cur_w,
          proposed,
          false,
          work_map,
          op_kind=Some(Paste),
          edit_bounds=Some((sel_s, sel_e, proposed.focus)),
        )
        true
      } else {
        false
      }
    }
  }
  if did_act {
    self.reconcile_and_check_ime(work_map, list_active_work, host)
    self.publish_ime_model_channel(host)
    self.sync_cursor(host)
  }
  did_act
}
