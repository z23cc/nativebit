///|
/// Six physical invariant checks defined in `docs/phase2-batch2-spec.md` §1.2.
#derive(Eq, Debug)
pub(all) enum AuditCheck {
  ClipStack
  InteractiveGeometry
  TextOverflow
  FocusValidity
  OverlayPenetration
  PacketIntegrity
}

///|
#derive(Eq, Debug)
pub(all) enum AuditSeverity {
  Warn
  Hard
}

///|
#derive(Eq, Debug)
pub(all) enum AuditStatus {
  Pass
  Warn
  Hard
  NotApplicable(String)
}

///|
#derive(Eq, Debug)
pub(all) struct AuditIssue {
  check : AuditCheck
  severity : AuditSeverity
  node : StableId?
  detail : String
}

///|
/// Structured result of `audit_scene` / `audit_packet` (pure MoonBit, zero native deps, R1/R2/R3).
#derive(Eq, Debug)
pub(all) struct AuditReport {
  frame_id : UInt32
  stale : Bool
  clip_status : AuditStatus
  interactive_status : AuditStatus
  text_overflow_status : AuditStatus
  focus_status : AuditStatus
  overlay_status : AuditStatus
  packet_status : AuditStatus
  issues : Array[AuditIssue]
}

///|
pub fn AuditReport::no_accepted_frame() -> AuditReport {
  let na = NotApplicable("no accepted frame")
  {
    frame_id: 0U,
    stale: true,
    clip_status: na,
    interactive_status: na,
    text_overflow_status: na,
    focus_status: na,
    overlay_status: na,
    packet_status: na,
    issues: [],
  }
}

///|
pub fn AuditReport::hard_count(self : AuditReport) -> Int32 {
  let mut n = 0
  for issue in self.issues {
    if issue.severity is Hard {
      n = n + 1
    }
  }
  n
}

///|
pub fn AuditReport::warn_count(self : AuditReport) -> Int32 {
  let mut n = 0
  for issue in self.issues {
    if issue.severity is Warn {
      n = n + 1
    }
  }
  n
}

///|
pub fn AuditReport::has_hard(self : AuditReport) -> Bool {
  self.hard_count() > 0
}

///|
fn audit_status_tag(s : AuditStatus) -> String {
  match s {
    Pass => "pass"
    Warn => "warn"
    Hard => "hard"
    NotApplicable(_) => "na"
  }
}

///|
fn audit_check_tag(c : AuditCheck) -> String {
  match c {
    ClipStack => "clip"
    InteractiveGeometry => "interactive"
    TextOverflow => "text"
    FocusValidity => "focus"
    OverlayPenetration => "overlay"
    PacketIntegrity => "packet"
  }
}

///|
/// Single-line deterministic summary suitable for `--agent-stdio` `query audit` across all 4 targets.
pub fn AuditReport::format_summary(self : AuditReport) -> String {
  let buf = StringBuilder()
  buf.write_string(
    "audit frame=\{self.frame_id} stale=\{self.stale} hard=\{self.hard_count()} warn=\{self.warn_count()}",
  )
  buf.write_string(
    " clip=\{audit_status_tag(self.clip_status)} interactive=\{audit_status_tag(self.interactive_status)} text=\{audit_status_tag(self.text_overflow_status)} focus=\{audit_status_tag(self.focus_status)} overlay=\{audit_status_tag(self.overlay_status)} packet=\{audit_status_tag(self.packet_status)}",
  )
  for issue in self.issues {
    let sev = match issue.severity {
      Hard => "HARD"
      Warn => "WARN"
    }
    buf.write_string(" [\{sev}:\{audit_check_tag(issue.check)}")
    match issue.node {
      Some(id) => buf.write_string("#\{id.idx}@\{id.gen}")
      None => ()
    }
    buf.write_string(" ")
    write_escaped_text(issue.detail, buf)
    buf.write_char(']')
  }
  buf.to_string()
}

///|
fn upgrade_status(cur : AuditStatus, sev : AuditSeverity) -> AuditStatus {
  match (cur, sev) {
    (Hard, _) => Hard
    (_, Hard) => Hard
    (_, Warn) => Warn
  }
}

///|
/// Check #1 (`ClipStack`): independent decoder-side clip stack guardrail over `DecodedPacket`.
/// `turned` holds the clip that each turned group begins with, under the ordinal of its command.
fn audit_packet_clips(
  decoded : DecodedPacket,
  turned : Map[Int32, @nb.Rect],
  issues : Array[AuditIssue],
) -> AuditStatus {
  let vw = decoded.header.viewport_w_px.to_int64()
  let vh = decoded.header.viewport_h_px.to_int64()
  let stack : Array[(Int64, Int64, Int64, Int64)] = []
  let mut status : AuditStatus = Pass
  for ci = 0; ci < decoded.cmds.length(); ci = ci + 1 {
    match decoded.cmds[ci] {
      PushClip(x, y, w, h, _) => {
        if stack.length() >= max_clip_depth {
          status = upgrade_status(status, Hard)
          issues.push({
            check: ClipStack,
            severity: Hard,
            node: None,
            detail: "cmd=\{ci} clip stack overflow (depth>\{max_clip_depth})",
          })
          continue
        }
        if w < 0 || h < 0 {
          status = upgrade_status(status, Hard)
          issues.push({
            check: ClipStack,
            severity: Hard,
            node: None,
            detail: "cmd=\{ci} negative clip dimensions (\{w},\{h})",
          })
        }
        if turned.get(ci) is Some(r) {
          stack.push(
            (
              r.x.to_int64(),
              r.y.to_int64(),
              (r.x + r.w).to_int64(),
              (r.y + r.h).to_int64(),
            ),
          )
          continue
        }
        let (px0, py0, px1, py1) = if stack.is_empty() {
          (0L, 0L, vw, vh)
        } else {
          stack[stack.length() - 1]
        }
        let cx0 = x.to_int64()
        let cy0 = y.to_int64()
        let cx1 = if w > 0 { cx0 + w.to_int64() } else { cx0 }
        let cy1 = if h > 0 { cy0 + h.to_int64() } else { cy0 }
        let ix0 = if cx0 > px0 { cx0 } else { px0 }
        let iy0 = if cy0 > py0 { cy0 } else { py0 }
        let ix1_raw = if cx1 < px1 { cx1 } else { px1 }
        let iy1_raw = if cy1 < py1 { cy1 } else { py1 }
        let ix1 = if ix1_raw > ix0 { ix1_raw } else { ix0 }
        let iy1 = if iy1_raw > iy0 { iy1_raw } else { iy0 }
        stack.push((ix0, iy0, ix1, iy1))
      }
      PopClip =>
        match stack.pop() {
          Some(_) => ()
          None => {
            status = upgrade_status(status, Hard)
            issues.push({
              check: ClipStack,
              severity: Hard,
              node: None,
              detail: "cmd=\{ci} clip stack underflow",
            })
          }
        }
      DrawQuadRange(_, _) | DrawShape(_, _, _, _, _, _, _, _) => {
        let (ax0, ay0, ax1, ay1) = if stack.is_empty() {
          (0L, 0L, vw, vh)
        } else {
          stack[stack.length() - 1]
        }
        if ax1 <= ax0 || ay1 <= ay0 {
          status = upgrade_status(status, Hard)
          issues.push({
            check: ClipStack,
            severity: Hard,
            node: None,
            detail: "cmd=\{ci} draw inside empty clip",
          })
        }
      }
    }
  }
  if !stack.is_empty() {
    status = upgrade_status(status, Hard)
    issues.push({
      check: ClipStack,
      severity: Hard,
      node: None,
      detail: "unclosed clip stack (depth=\{stack.length()})",
    })
  }
  status
}

///|
fn Scene::is_ancestor_slot(
  self : Scene,
  ancestor_slot : Int32,
  descendant_slot : Int32,
) -> Bool {
  if ancestor_slot < 0 ||
    descendant_slot < 0 ||
    ancestor_slot == descendant_slot {
    return false
  }
  let mut cur = self.parents[descendant_slot]
  let mut guard_steps = 0
  let limit = self.alive.length()
  while cur >= 0 && cur < limit && guard_steps < limit {
    if cur == ancestor_slot {
      return true
    }
    cur = self.parents[cur]
    guard_steps = guard_steps + 1
  }
  false
}

///|
priv struct ClippedHitBox {
  id : StableId
  map : NodeMap
  x0 : Float
  y0 : Float
  x1 : Float
  y1 : Float
}

///|
fn Scene::audit_zero_size_interactive(
  self : Scene,
  slot : Int32,
  status_ref : Ref[AuditStatus],
  issues : Array[AuditIssue],
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  let flags = self.control_flags[slot]
  let is_disabled = (flags & ctrl_disabled) != 0U
  let is_scroll_only = (flags & ctrl_scroll_only) != 0U
  let is_interactive = !is_disabled &&
    !is_scroll_only &&
    ((flags & ctrl_focusable) != 0U || self.action_slot[slot] >= 0)
  let r = self.rects[slot]
  if is_interactive && (r.w <= 0.0 || r.h <= 0.0) {
    let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
    let is_focused = self.focused_node == id
    let sev : AuditSeverity = if is_focused { Hard } else { Warn }
    status_ref.val = upgrade_status(status_ref.val, sev)
    issues.push({
      check: InteractiveGeometry,
      severity: sev,
      node: Some(id),
      detail: if is_focused {
        "focused interactive node has zero size"
      } else {
        "interactive node has zero size"
      },
    })
  }
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.audit_zero_size_interactive(c, status_ref, issues)
    c = self.next_sibling[c]
  }
}

///|
fn Scene::audit_interactive_geometry(
  self : Scene,
  issues : Array[AuditIssue],
) -> AuditStatus {
  let status_ref : Ref[AuditStatus] = Ref(Pass)
  if self.is_valid(self.root) {
    self.audit_zero_size_interactive(self.root.idx, status_ref, issues)
  }
  // Same-layer non-ancestor overlap strictly over accepted_hits clipped rects (rect ∩ clip)
  let boxes : Array[ClippedHitBox] = []
  for e in self.accepted_hits {
    let flags = e.control_flags
    let is_disabled = (flags & ctrl_disabled) != 0U
    let is_scroll_only = (flags & ctrl_scroll_only) != 0U
    let is_interactive = !is_disabled &&
      !is_scroll_only &&
      ((flags & ctrl_focusable) != 0U || e.has_action)
    if !is_interactive {
      continue
    }
    match e.at.rect.intersect(e.at.clip) {
      Some(cr) =>
        if cr.w > 0.0 && cr.h > 0.0 {
          boxes.push({
            id: e.id,
            map: e.at.map,
            x0: cr.x,
            y0: cr.y,
            x1: cr.x + cr.w,
            y1: cr.y + cr.h,
          })
        }
      None => ()
    }
  }
  // Deterministic sweep-line along x0: O(n log n + k), consistent across all 4 targets
  boxes.sort_by(fn(a, b) {
    if a.x0 < b.x0 {
      -1
    } else if a.x0 > b.x0 {
      1
    } else if a.y0 < b.y0 {
      -1
    } else if a.y0 > b.y0 {
      1
    } else {
      a.id.idx - b.id.idx
    }
  })
  for i = 0; i < boxes.length(); i = i + 1 {
    let a = boxes[i]
    for j = i + 1; j < boxes.length(); j = j + 1 {
      let b = boxes[j]
      if b.x0 >= a.x1 {
        break
      }
      if a.y0 < b.y1 && b.y0 < a.y1 {
        // The boxes of nodes that turn apart are not in the same points.
        if a.map.same_group(b.map) &&
          !self.is_ancestor_slot(a.id.idx, b.id.idx) &&
          !self.is_ancestor_slot(b.id.idx, a.id.idx) &&
          !self.is_slot_or_ancestor_animating_xform(a.id.idx) &&
          !self.is_slot_or_ancestor_animating_xform(b.id.idx) {
          status_ref.val = upgrade_status(status_ref.val, Warn)
          issues.push({
            check: InteractiveGeometry,
            severity: Warn,
            node: Some(a.id),
            detail: "non-ancestor interactive overlap with #\{b.id.idx}@\{b.id.gen}",
          })
        }
      }
    }
  }
  // Check duplicate non-zero keys (`docs/phase2-batch2-spec.md` §2.3)
  let dup_keys = self.duplicate_key_count()
  if dup_keys > 0 {
    status_ref.val = upgrade_status(status_ref.val, Warn)
    issues.push({
      check: InteractiveGeometry,
      severity: Warn,
      node: None,
      detail: "duplicate non-zero keys detected: " + dup_keys.to_string(),
    })
  }
  status_ref.val
}

///|
/// Check #5 (`OverlayPenetration`, activated in P2.8):
/// Independently recomputes `inert_floor` from layer flags and verifies BOTH:
/// (1) no node from an `Exiting` layer or layer `< inert_floor` leaked into `accepted_hits`;
/// (2) live `focused_node` has not escaped below `inert_floor` or into an `Exiting` layer.
fn Scene::audit_overlay_penetration(
  self : Scene,
  issues : Array[AuditIssue],
) -> AuditStatus {
  let scold = match self.cold {
    Some(c) if c.has_layer_stack => c
    _ => return NotApplicable("no layer_stack")
  }
  // Independently recompute inert_floor from live layer flags
  let mut floor = 0
  for li = 1; li < scold.layers.length(); li = li + 1 {
    let lf = scold.layers[li].flags
    if (lf & layer_flag_modal) != 0U && (lf & layer_flag_exiting) == 0U {
      floor = li
    }
  }
  let mut status : AuditStatus = Pass
  // Path 1: check accepted_hits for any inert (< floor) or Exiting layer leak
  for e in self.accepted_hits {
    let li = self.layer_index_of(e.id)
    if li < 0 {
      continue
    }
    if self.is_layer_idx_exiting(li) {
      status = upgrade_status(status, Hard)
      issues.push({
        check: OverlayPenetration,
        severity: Hard,
        node: Some(e.id),
        detail: "exiting overlay layer leaked into accepted_hits",
      })
    } else if floor > 0 && li < floor {
      status = upgrade_status(status, Hard)
      issues.push({
        check: OverlayPenetration,
        severity: Hard,
        node: Some(e.id),
        detail: "inert layer below active modal leaked into accepted_hits",
      })
    }
  }
  // Path 2: check focused_node for escape below floor or into Exiting layer
  if self.is_valid(self.focused_node) {
    let fli = self.layer_index_of(self.focused_node)
    if fli >= 0 &&
      (self.is_layer_idx_exiting(fli) || (floor > 0 && fli < floor)) {
      status = upgrade_status(status, Hard)
      issues.push({
        check: OverlayPenetration,
        severity: Hard,
        node: Some(self.focused_node),
        detail: "focused node escaped into inert or exiting overlay layer",
      })
    }
  }
  status
}

///|
fn rect_has_positive_intersection(a : @nb.Rect, b : @nb.Rect) -> Bool {
  match a.intersect(b) {
    Some(r) => r.w > 0.0 && r.h > 0.0
    None => false
  }
}

///|
fn Scene::audit_text_overflow_node(
  self : Scene,
  slot : Int32,
  parent_origin_x : Double,
  parent_origin_y : Double,
  clip : @nb.Rect,
  status_ref : Ref[AuditStatus],
  issues : Array[AuditIssue],
) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  if clip.is_empty() {
    return
  }
  let r = self.rects[slot]
  let abs_x_d = parent_origin_x + r.x.to_double()
  let abs_y_d = parent_origin_y + r.y.to_double()
  let abs_x = Float::from_double(abs_x_d)
  let abs_y = Float::from_double(abs_y_d)
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]

  if self.kinds[slot] is Text &&
    st.overflow is Visible &&
    (flags & ctrl_editable_text) == 0U {
    let epoch_ok = match self.shaped[slot] {
      Some(sp) => sp.font_epoch == self.font_epoch
      None => true
    }
    if epoch_ok {
      let eps : Float = 0.5
      let ov_x = r.content_w > r.w + eps
      let ov_y = r.content_h > r.h + eps
      if ov_x || ov_y {
        let mut visible_overflow = false
        if ov_x {
          let strip_x = @nb.Rect::new(
            abs_x + r.w,
            abs_y,
            r.content_w - r.w,
            max_f(r.h, r.content_h),
          )
          if rect_has_positive_intersection(strip_x, clip) {
            visible_overflow = true
          }
        }
        if !visible_overflow && ov_y {
          let strip_y = @nb.Rect::new(
            abs_x,
            abs_y + r.h,
            max_f(r.w, r.content_w),
            r.content_h - r.h,
          )
          if rect_has_positive_intersection(strip_y, clip) {
            visible_overflow = true
          }
        }
        if visible_overflow {
          let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
          status_ref.val = upgrade_status(status_ref.val, Warn)
          issues.push({
            check: TextOverflow,
            severity: Warn,
            node: Some(id),
            detail: "visible text overflows box into visible clip",
          })
        }
      }
    }
  }

  let bw = max_f(0.0, @nb.sanitize_float(st.border_width))
  let child_clip = if st.overflow is Clip {
    let inner = @nb.Rect::new(
      abs_x + bw,
      abs_y + bw,
      max_f(0.0, r.w - bw * 2.0),
      max_f(0.0, r.h - bw * 2.0),
    )
    match clip.intersect(inner) {
      Some(c) => c
      None => @nb.Rect::zero()
    }
  } else {
    clip
  }
  if child_clip.is_empty() {
    return
  }
  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x_d, abs_y_d)
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.audit_text_overflow_node(
      c, child_ox, child_oy, child_clip, status_ref, issues,
    )
    c = self.next_sibling[c]
  }
}

///|
fn Scene::audit_focus_validity(
  self : Scene,
  vp : @nb.Rect,
  issues : Array[AuditIssue],
) -> AuditStatus {
  if !self.focused_node.is_present() {
    return Pass
  }
  if !self.is_valid(self.focused_node) {
    issues.push({
      check: FocusValidity,
      severity: Hard,
      node: Some(self.focused_node),
      detail: "orphaned focused_node (stale generation or freed slot)",
    })
    return Hard
  }
  let slot = self.focused_node.idx
  let flags = self.control_flags[slot]
  if (flags & ctrl_disabled) != 0U || (flags & ctrl_focusable) == 0U {
    issues.push({
      check: FocusValidity,
      severity: Hard,
      node: Some(self.focused_node),
      detail: "focused_node is disabled or not focusable",
    })
    return Hard
  }
  if !self.is_slot_or_ancestor_animating_xform(slot) {
    let focus_rect = match self.presented_rect(self.focused_node) {
      Some(pr) => Some(pr)
      None => self.abs_rect(self.focused_node)
    }
    match focus_rect {
      Some(ar) =>
        if !rect_has_positive_intersection(ar, vp) {
          issues.push({
            check: FocusValidity,
            severity: Warn,
            node: Some(self.focused_node),
            detail: "focused_node rect does not intersect viewport",
          })
          return Warn
        }
      None => ()
    }
  }
  Pass
}

///|
pub fn PacketDecodeError::describe(self : PacketDecodeError) -> String {
  match self {
    TruncatedHeader(n) => "truncated_header(\{n})"
    BadMagic(m) => "bad_magic(\{m})"
    UnsupportedVersion(v) => "unsupported_version(\{v})"
    InvalidHeaderFlags(f) => "invalid_header_flags(\{f})"
    InvalidViewport(w, h) => "invalid_viewport(\{w},\{h})"
    InvalidScaleFactor(b) => "invalid_scale_bits(\{b})"
    InvalidOffsets(co, qo, tb) => "invalid_offsets(\{co},\{qo},\{tb})"
    LengthMismatch(a, e) => "length_mismatch(\{a},\{e})"
    NonZeroAuxOrReserved => "non_zero_aux_or_reserved"
    UnknownCommandTag(ci, tag) => "unknown_cmd_tag(\{ci},\{tag})"
    NonZeroCommandReserved(ci, v) => "non_zero_cmd_reserved(\{ci},\{v})"
    InvalidQuadRange(ci, f, c) => "invalid_quad_range(\{ci},\{f},\{c})"
    NonFiniteFloat(idx, fld) => "non_finite_float(\{idx},\{fld})"
    NonZeroQuadReserved(qi, v) => "non_zero_quad_reserved(\{qi},\{v})"
    InvalidClipStack(pe) =>
      match pe {
        ClipStackOverflow(d) => "clip_overflow(\{d})"
        ClipStackUnderflow => "clip_underflow"
        UnclosedClipStack(d) => "unclosed_clip(\{d})"
      }
  }
}

///|
/// Run the 6 physical invariant checks against a `Scene` and its paired NBFP v1 packet
/// (`docs/phase2-batch2-spec.md` §1.2).
/// Checks #6 (`PacketIntegrity`) and #1 (`ClipStack`) run directly on the packet bytes.
/// Checks #2–#5 require strict same-frame `Accepted` freshness (`header.frame_id == scene.accepted_frame_id`
/// and no post-accept reconcile/layout/scroll mutation), returning `NotApplicable("stale: ...")` otherwise.
pub fn audit_scene(scene : Scene, packet : FixedArray[Byte]) -> AuditReport {
  audit_scene_in(scene, packet, Map([]))
}

///|
fn audit_scene_in(
  scene : Scene,
  packet : FixedArray[Byte],
  turned : Map[Int32, @nb.Rect],
) -> AuditReport {
  let issues : Array[AuditIssue] = []
  let decoded = decode_packet(packet) catch {
    err => {
      issues.push({
        check: PacketIntegrity,
        severity: Hard,
        node: None,
        detail: "decode failed: " + err.describe(),
      })
      let na = NotApplicable("packet decode failed")
      return {
        frame_id: 0U,
        stale: true,
        clip_status: na,
        interactive_status: na,
        text_overflow_status: na,
        focus_status: na,
        overlay_status: na,
        packet_status: Hard,
        issues,
      }
    }
  }
  let fid = decoded.header.frame_id
  let clip_status = audit_packet_clips(decoded, turned, issues)
  if scene.accepted_frame_id == 0U ||
    fid != scene.accepted_frame_id ||
    scene.mutated_since_accept {
    let stale_na = NotApplicable("stale: scene diverged from accepted packet")
    return {
      frame_id: fid,
      stale: true,
      clip_status,
      interactive_status: stale_na,
      text_overflow_status: stale_na,
      focus_status: stale_na,
      overlay_status: stale_na,
      packet_status: Pass,
      issues,
    }
  }
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    scene.accepted_viewport_w_pt,
    scene.accepted_viewport_h_pt,
  )
  let interactive_status = scene.audit_interactive_geometry(issues)
  let text_status_ref : Ref[AuditStatus] = Ref(Pass)
  if scene.is_valid(scene.root) {
    scene.audit_text_overflow_node(
      scene.root.idx,
      0.0,
      0.0,
      vp,
      text_status_ref,
      issues,
    )
  }
  let focus_status = scene.audit_focus_validity(vp, issues)
  let overlay_status = scene.audit_overlay_penetration(issues)
  {
    frame_id: fid,
    stale: false,
    clip_status,
    interactive_status,
    text_overflow_status: text_status_ref.val,
    focus_status,
    overlay_status,
    packet_status: Pass,
    issues,
  }
}

///|
/// Capability-aware 6-check scene audit validating both `base_packet` and `NBEX` v1 `sidecar_bytes`
/// (`docs/phase2-p211-inspector-spec.md` §3.3). Leaves `audit_scene` untouched for `web_preview.wasm`.
pub fn audit_scene_ext(
  scene : Scene,
  base_packet : FixedArray[Byte],
  sidecar_bytes : FixedArray[Byte],
  host_caps : UInt32,
) -> AuditReport {
  let (_, sidecar) = decode_sidecar_ext(base_packet, sidecar_bytes, host_caps) catch {
    err => {
      let issues : Array[AuditIssue] = [
        {
          check: PacketIntegrity,
          severity: Hard,
          node: None,
          detail: "ext decode failed: " + err.describe(),
        },
      ]
      let na = NotApplicable("ext packet decode failed")
      return {
        frame_id: 0U,
        stale: true,
        clip_status: na,
        interactive_status: na,
        text_overflow_status: na,
        focus_status: na,
        overlay_status: na,
        packet_status: Hard,
        issues,
      }
    }
  }
  let turned : Map[Int32, @nb.Rect] = Map([])
  if sidecar is Some({ entries, .. }) {
    for entry in entries {
      if entry is Turn(ord, turn) {
        turned[ord.reinterpret_as_int()] = turn.clip
      }
    }
  }
  let base_rep = audit_scene_in(scene, base_packet, turned)
  // P3.3b: Check mounted variable-height VirtualList row heights against indexed heights (> 0.5 pt -> Warn).
  let issues = base_rep.issues.copy()
  let mut clip_status = base_rep.clip_status
  let mut packet_status = base_rep.packet_status
  if !base_rep.stale &&
    scene.accepted_strokes() is Some({ beyond: n, .. }) &&
    n > 0L {
    packet_status = upgrade_status(packet_status, Warn)
    issues.push({
      check: PacketIntegrity,
      severity: Warn,
      node: None,
      detail: "\{n} strokes left out: a frame has \{max_frame_strokes} at most",
    })
  }
  if scene.cold is Some({ ext: Some(ext), .. }) {
    for _, watch in ext.drawn {
      if watch.fault is Some(detail) {
        packet_status = upgrade_status(packet_status, Warn)
        issues.push({
          check: PacketIntegrity,
          severity: Warn,
          node: Some(watch.id),
          detail,
        })
      }
    }
  }
  if !base_rep.stale {
    for id in scene.unmade_turns() {
      packet_status = upgrade_status(packet_status, Warn)
      issues.push({
        check: PacketIntegrity,
        severity: Warn,
        node: Some(id),
        detail: "not turned: past \{max_turn_depth} turned nodes or \{max_clip_depth} clips in each other, or stretched too far",
      })
    }
  }
  match scene.cold {
    Some(cold) =>
      if !cold.var_vl_indexed_heights.is_empty() {
        for vl_id in scene.collect_var_vl_ids() {
          match cold.var_vl_indexed_heights.get(pack_stable_id(vl_id)) {
            Some(idx_hs) => {
              let child_hs = scene.var_vl_child_heights(vl_id)
              let n = if child_hs.length() < idx_hs.length() {
                child_hs.length()
              } else {
                idx_hs.length()
              }
              if child_hs.length() != idx_hs.length() {
                issues.push({
                  check: ClipStack,
                  severity: Warn,
                  node: Some(vl_id),
                  detail: "var-height VL mounted row count (\{child_hs.length()}) != indexed count (\{idx_hs.length()})",
                })
                if clip_status is Pass {
                  clip_status = Warn
                }
              }
              for i = 0; i < n; i = i + 1 {
                let (cid, actual_h) = child_hs[i]
                let expected_h = idx_hs[i]
                let diff = if actual_h > expected_h {
                  actual_h - expected_h
                } else {
                  expected_h - actual_h
                }
                if diff > (0.5 : Float) {
                  issues.push({
                    check: ClipStack,
                    severity: Warn,
                    node: Some(cid),
                    detail: "var-height VL row height diverged from index by \{diff}pt (> 0.5pt)",
                  })
                  if clip_status is Pass {
                    clip_status = Warn
                  }
                }
              }
            }
            None => ()
          }
        }
      }
    None => ()
  }
  { ..base_rep, clip_status, packet_status, issues, }
}
