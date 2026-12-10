///|
fn point_in_rect(x : Float, y : Float, r : @nb.Rect) -> Bool {
  !r.is_empty() && x >= r.x && x < r.x + r.w && y >= r.y && y < r.y + r.h
}

///|
#derive(Eq, Debug)
pub(all) enum PointerOutcome {
  NoOp
  Captured(StableId, Int32, Int32)
  ClickCompleted(StableId, Int32, Int32)
  Cancelled
}

///|
pub fn Scene::accepted_frame_id(self : Scene) -> UInt32 {
  self.accepted_frame_id
}

///|
pub fn Scene::hovered_id(self : Scene) -> StableId {
  self.hovered_node
}

///|
pub fn Scene::focused_id(self : Scene) -> StableId {
  self.focused_node
}

///|
pub fn Scene::is_focus_visible(self : Scene) -> Bool {
  self.focus_visible && self.is_valid(self.focused_node)
}

///|
pub fn Scene::node_state_mask(self : Scene, id : StableId) -> StateMask {
  if self.is_valid(id) {
    StateMask(self.state_masks[id.idx])
  } else {
    StateMask::none()
  }
}

///|
pub fn Scene::resolved_paint(self : Scene, id : StableId) -> PaintProps? {
  if self.is_valid(id) {
    Some(self.resolved_paints[id.idx])
  } else {
    None
  }
}

///|
pub fn Scene::style_table_live_count(self : Scene) -> Int32 {
  self.style_table.live_entries
}

///|
/// Drain any pending `on_scroll_settled` notifications `(id, action_scope, action_slot, sx, sy)`.
pub fn Scene::take_scroll_settled(
  self : Scene,
) -> Array[(StableId, Int32, Int32, Float, Float)] {
  if self.settled_scrolls.is_empty() {
    return []
  }
  let out = self.settled_scrolls.copy()
  self.settled_scrolls.clear()
  out
}

///|
fn Scene::is_hover_suppressed(self : Scene) -> Bool {
  self.os_momentum_active || self.has_active_scroll_inertia()
}

///|
fn Scene::is_in_hovered_chain(self : Scene, id : StableId) -> Bool {
  for i = 0; i < self.hovered_chain.length(); i = i + 1 {
    if self.hovered_chain[i] == id {
      return true
    }
  }
  false
}

///|
fn Scene::compute_slot_state_mask(self : Scene, slot : Int32) -> UInt32 {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return state_none
  }
  let flags = self.control_flags[slot]
  // Spec §2.3: DISABLED is the sole behavior gate; never sets HOVER / ACTIVE / FOCUS_VISIBLE.
  if (flags & ctrl_disabled) != 0U {
    return state_disabled
  }
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let mut mask = state_none
  if !self.is_hover_suppressed() && self.is_in_hovered_chain(id) {
    mask = mask | state_hover
  }
  if self.captured_pointer == id && self.pointer_in_captured {
    mask = mask | state_active
  }
  if self.focused_node == id && self.focus_visible {
    mask = mask | state_focus_visible
  }
  mask
}

///|
/// Single O(1) per-slot state resolution entrypoint (`resolve_paint_props`).
/// Returns `true` iff either `state_mask` or `resolved_paints` changed.
fn Scene::sync_slot_state_and_resolve(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  let old_mask = self.state_masks[slot]
  let new_mask = self.compute_slot_state_mask(slot)
  let old_props = self.resolved_paints[slot]
  let new_props = resolve_paint_props(
    self.paints[slot],
    self.style_table.get(self.style_ids[slot]),
    new_mask,
  )
  self.state_masks[slot] = new_mask
  self.resolved_paints[slot] = new_props
  new_mask != old_mask || new_props != old_props
}

///|
fn Scene::sync_id_and_mark_paint(self : Scene, id : StableId) -> Bool {
  if !self.is_valid(id) {
    return false
  }
  if self.sync_slot_state_and_resolve(id.idx) {
    self.mark_dirty(dirty_paint)
    true
  } else {
    false
  }
}

///|
fn Scene::build_hover_chain(self : Scene, leaf : StableId) -> Array[StableId] {
  let chain : Array[StableId] = []
  if !self.is_valid(leaf) {
    return chain
  }
  let mut cur = leaf.idx
  let mut guard_steps = 0
  while cur >= 0 &&
        cur < self.alive.length() &&
        self.alive[cur] &&
        guard_steps < 128 {
    if (self.control_flags[cur] & ctrl_disabled) == 0U {
      chain.push({ idx: cur, gen: self.slot_gen[cur], })
    }
    cur = self.parents[cur]
    guard_steps = guard_steps + 1
  }
  chain
}

///|
fn hover_chains_equal(a : Array[StableId], b : Array[StableId]) -> Bool {
  if a.length() != b.length() {
    return false
  }
  for i = 0; i < a.length(); i = i + 1 {
    if a[i] != b[i] {
      return false
    }
  }
  true
}

///|
fn Scene::set_hovered(self : Scene, next : StableId) -> Bool {
  let next_chain = self.build_hover_chain(next)
  if self.hovered_node == next &&
    hover_chains_equal(self.hovered_chain, next_chain) {
    return false
  }
  let old_chain = self.hovered_chain
  self.hovered_node = next
  self.hovered_chain = next_chain
  let mut changed = false
  for i = 0; i < old_chain.length(); i = i + 1 {
    if self.sync_id_and_mark_paint(old_chain[i]) {
      changed = true
    }
  }
  for i = 0; i < next_chain.length(); i = i + 1 {
    if self.sync_id_and_mark_paint(next_chain[i]) {
      changed = true
    }
  }
  changed
}

///|
fn Scene::set_focused(self : Scene, next : StableId, visible : Bool) -> Bool {
  if self.focused_node == next && self.focus_visible == visible {
    return false
  }
  let prev = self.focused_node
  self.focused_node = next
  self.focus_visible = visible && next.is_present()
  let c1 = self.sync_id_and_mark_paint(prev)
  let c2 = self.sync_id_and_mark_paint(next)
  c1 || c2
}

///|
/// Refresh hover state from the last known pointer position against the frozen last-Accepted
/// snapshot (suppressing hover during active scroll inertia or OS native momentum).
/// Never sets `DIRTY_VIEW` or `DIRTY_LAYOUT`; marks `DIRTY_PAINT` only if a visual state flips.
pub fn Scene::refresh_hover(self : Scene) -> Bool {
  if self.is_hover_suppressed() || !self.has_pointer_pos {
    return self.set_hovered(StableId::invalid())
  }
  match
    self.hit_test_interactive_accepted(self.last_pointer_x, self.last_pointer_y) {
    Some(e) =>
      if (e.control_flags & ctrl_disabled) == 0U && self.is_valid(e.id) {
        self.set_hovered(e.id)
      } else {
        self.set_hovered(StableId::invalid())
      }
    None => self.set_hovered(StableId::invalid())
  }
}

///|
fn Scene::collect_focusable_slots(
  self : Scene,
  slot : Int32,
  parent_origin_x : Float,
  parent_origin_y : Float,
  clip_opt : @nb.Rect?,
  out : Array[Int32],
) -> Unit {
  if slot < 0 || !self.alive[slot] {
    return
  }
  match clip_opt {
    Some(c) if c.is_empty() => return
    _ => ()
  }
  let r = self.rects[slot]
  let abs_x = parent_origin_x + r.x
  let abs_y = parent_origin_y + r.y
  let node_rect = @nb.Rect::new(abs_x, abs_y, r.w, r.h)
  let visible = match clip_opt {
    Some(c) => node_rect.intersect(c) is Some(_)
    None => !node_rect.is_empty()
  }
  let flags = self.control_flags[slot]
  if visible && (flags & ctrl_focusable) != 0U && (flags & ctrl_disabled) == 0U {
    out.push(slot)
  }
  let st = self.layouts[slot]
  let bw = max_f(0.0, @nb.sanitize_float(st.border_width))
  let child_clip_opt : @nb.Rect? = if st.overflow is Clip {
    let inner = @nb.Rect::new(
      abs_x + bw,
      abs_y + bw,
      max_f(0.0, r.w - bw * 2.0),
      max_f(0.0, r.h - bw * 2.0),
    )
    match clip_opt {
      Some(c) =>
        match c.intersect(inner) {
          Some(ic) => Some(ic)
          None => Some(@nb.Rect::zero())
        }
      None => Some(inner)
    }
  } else {
    clip_opt
  }
  match child_clip_opt {
    Some(c) if c.is_empty() => return
    _ => ()
  }
  let (sx, sy) = self.effective_scroll(slot)
  let child_ox = abs_x - sx
  let child_oy = abs_y - sy
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.collect_focusable_slots(c, child_ox, child_oy, child_clip_opt, out)
    c = self.next_sibling[c]
  }
}

///|
/// Consume M1.2 keyboard `HostEvent::Key.chord` (`Tab` / `Shift+Tab` focus traversal in tree order).
/// Strictly respects `composing_before` (IME protection), skips `DISABLED` nodes, and filters out
/// zero-sized or completely clipped/off-screen nodes.
/// Returns `true` iff the key chord was consumed; marks `DIRTY_PAINT` only (zero `view` / `layout`).
pub fn Scene::apply_key(
  self : Scene,
  keycode : UInt32,
  modifiers : UInt32,
  phase : KeyPhase,
  composing_before : Bool,
  unmod_chars : String,
) -> Bool {
  if phase is Up || composing_before {
    return false
  }
  if (modifiers & (mod_ctrl | mod_alt | mod_meta)) != 0U {
    return false
  }
  // Tab chord: macOS virtual keycode 48 or logical "\t"
  if keycode != 48U && unmod_chars != "\t" {
    return false
  }
  guard self.is_valid(self.root) else { return false }
  let order : Array[Int32] = []
  if self.accepted_frame_id != 0U {
    // Prefer the frozen last-Accepted paint-order snapshot (viewport + ancestor clips already baked).
    for i = 0; i < self.accepted_hits.length(); i = i + 1 {
      let e = self.accepted_hits[i]
      if !self.is_valid(e.id) {
        continue
      }
      let live_flags = self.control_flags[e.id.idx]
      if (e.control_flags & ctrl_focusable) != 0U &&
        (e.control_flags & ctrl_disabled) == 0U &&
        (live_flags & ctrl_focusable) != 0U &&
        (live_flags & ctrl_disabled) == 0U &&
        e.rect.intersect(e.clip) is Some(_) {
        order.push(e.id.idx)
      }
    }
  } else {
    self.collect_focusable_slots(self.root.idx, 0.0, 0.0, None, order)
  }
  if order.is_empty() {
    let _ = self.set_focused(StableId::invalid(), false)
    return false
  }
  let reverse = (modifiers & mod_shift) != 0U
  let mut cur_pos = -1
  if self.is_valid(self.focused_node) {
    for i = 0; i < order.length(); i = i + 1 {
      if order[i] == self.focused_node.idx {
        cur_pos = i
        break
      }
    }
  }
  let next_pos = if cur_pos < 0 {
    if reverse {
      order.length() - 1
    } else {
      0
    }
  } else if reverse {
    (cur_pos + order.length() - 1) % order.length()
  } else {
    (cur_pos + 1) % order.length()
  }
  let next_slot = order[next_pos]
  let next_id : StableId = { idx: next_slot, gen: self.slot_gen[next_slot], }
  let _ = self.set_focused(next_id, true)
  true
}

///|
/// Publish a completely self-contained, frozen flat paint-order hit-test list.
/// Called ONLY when `SubmitResult::Accepted` is returned (spec §2.4).
/// Subsequent `reconcile` mutations during `Retry` CANNOT corrupt hit-testing.
let precise_settle_grace_ns : UInt64 = 32_000_000UL

///|
priv enum HitProbe {
  Hit(AcceptedHitEntry)
  BlockedDisabled
  Miss
}

///|
pub fn Scene::publish_accepted_snapshot(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Unit {
  self.accepted_hits.clear()
  self.accepted_frame_id = self.frame_id
  // Keep every pending scroll-settled action reference strictly synchronized with the
  // newly promoted `accepted_actions` table (never drifts when a background Msg shifts DFS slots).
  for i = 0; i < self.scroll_pending_settle.length(); i = i + 1 {
    if self.scroll_pending_settle[i] {
      if self.alive[i] {
        self.scroll_pending_scope[i] = self.action_scope[i]
        self.scroll_pending_slot[i] = self.action_slot[i]
      } else {
        self.scroll_pending_settle[i] = false
        self.scroll_pending_scope[i] = -1
        self.scroll_pending_slot[i] = -1
      }
    }
  }
  guard self.is_valid(self.root) else { return }
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    max_f(0.0, @nb.sanitize_float(viewport_w_pt)),
    max_f(0.0, @nb.sanitize_float(viewport_h_pt)),
  )
  self.publish_node_snapshot(self.root.idx, 0.0, 0.0, vp)
}

///|
fn Scene::publish_node_snapshot(
  self : Scene,
  slot : Int32,
  parent_origin_x : Float,
  parent_origin_y : Float,
  clip : @nb.Rect,
) -> Unit {
  if clip.is_empty() {
    return
  }
  let r = self.rects[slot]
  let abs_x = parent_origin_x + r.x
  let abs_y = parent_origin_y + r.y
  let node_rect = @nb.Rect::new(abs_x, abs_y, r.w, r.h)
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]
  let has_action = self.action_slot[slot] >= 0 &&
    (flags & ctrl_scroll_only) == 0U
  let scrollable = st.overflow is Clip &&
    (r.content_w > r.w || r.content_h > r.h)
  self.accepted_hits.push({
    id: { idx: slot, gen: self.slot_gen[slot], },
    rect: node_rect,
    clip,
    has_action,
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    scrollable,
    control_flags: flags,
    has_style_deltas: self.style_ids[slot] >= 0,
  })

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
  let (sx, sy) = self.effective_scroll(slot)
  let child_ox = abs_x - sx
  let child_oy = abs_y - sy
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.publish_node_snapshot(c, child_ox, child_oy, child_clip)
    c = self.next_sibling[c]
  }
}

///|
fn Scene::hit_test_entry_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action : Bool,
  require_scrollable : Bool,
) -> AcceptedHitEntry? {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  // Reverse paint order over the frozen snapshot — zero live tree reads!
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if require_action && !e.has_action {
      continue
    }
    if require_scrollable && !e.scrollable {
      continue
    }
    if point_in_rect(x, y, e.clip) && point_in_rect(x, y, e.rect) {
      return Some(e)
    }
  }
  None
}

///|
/// Hit-test the frozen last-`Accepted` snapshot in reverse paint order.
pub fn Scene::hit_test_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action~ : Bool = false,
) -> StableId {
  match self.hit_test_entry_accepted(x_pt, y_pt, require_action, false) {
    Some(e) => e.id
    None => StableId::invalid()
  }
}

///|
fn Scene::hit_test_click_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> HitProbe {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !point_in_rect(x, y, e.clip) || !point_in_rect(x, y, e.rect) {
      continue
    }
    if (e.control_flags & ctrl_disabled) != 0U {
      return BlockedDisabled
    }
    if e.has_action {
      return Hit(e)
    }
  }
  Miss
}

///|
fn Scene::hit_test_focus_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> HitProbe {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if !point_in_rect(x, y, e.clip) || !point_in_rect(x, y, e.rect) {
      continue
    }
    if (e.control_flags & ctrl_disabled) != 0U {
      return BlockedDisabled
    }
    if (e.control_flags & ctrl_focusable) != 0U {
      return Hit(e)
    }
  }
  Miss
}

///|
fn Scene::hit_test_interactive_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
) -> AcceptedHitEntry? {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    let interactive = e.has_action ||
      (e.control_flags & (ctrl_focusable | ctrl_disabled)) != 0U ||
      e.has_style_deltas
    if !interactive {
      continue
    }
    if point_in_rect(x, y, e.clip) && point_in_rect(x, y, e.rect) {
      return Some(e)
    }
  }
  None
}

///|
/// Apply a pointer event using M1.1/M1.2 `Down/Move/Up/Cancel` capture and instantaneous
/// `Hover`/`Active`/`Focus`/`Disabled` state updates (zero `view` / `layout` reruns).
/// Separates click target, focus target, and hover/style target cleanly so purely styled or
/// focusable children never swallow a parent button's click, while `DISABLED` blocks click-through.
pub fn Scene::apply_pointer(
  self : Scene,
  seq_id : UInt32,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
) -> PointerOutcome {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  match phase {
    Down => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      // 1. Focus target (independent of click target; Disabled blocks focus-through)
      match self.hit_test_focus_accepted(x, y) {
        Hit(fe) =>
          if self.is_valid(fe.id) {
            let _ = self.set_focused(fe.id, false)
          }
        BlockedDisabled => ()
        Miss => {
          let _ = self.set_focused(StableId::invalid(), false)
        }
      }
      // 2. Click / capture target (skips style-only / focusable-only children; Disabled blocks)
      match self.hit_test_click_accepted(x, y) {
        BlockedDisabled => {
          self.clear_pointer_capture()
          let _ = self.set_hovered(StableId::invalid())
          NoOp
        }
        Hit(e) => {
          let prev_cap = self.captured_pointer
          self.captured_pointer = e.id
          self.captured_seq_id = seq_id
          self.captured_rect = e.rect
          self.captured_clip = e.clip
          self.captured_action_scope = e.action_scope
          self.captured_action_slot = e.action_slot
          self.pointer_in_captured = true
          let _ = self.sync_id_and_mark_paint(prev_cap)
          let _ = self.sync_id_and_mark_paint(e.id)
          let _ = self.refresh_hover()
          Captured(e.id, e.action_scope, e.action_slot)
        }
        Miss =>
          // No clickable ancestor; allow pure style-delta target to show visual ACTIVE state
          match self.hit_test_interactive_accepted(x, y) {
            Some(se) if (se.control_flags & ctrl_disabled) == 0U &&
              se.has_style_deltas => {
              let prev_cap = self.captured_pointer
              self.captured_pointer = se.id
              self.captured_seq_id = seq_id
              self.captured_rect = se.rect
              self.captured_clip = se.clip
              self.captured_action_scope = -1
              self.captured_action_slot = -1
              self.pointer_in_captured = true
              let _ = self.sync_id_and_mark_paint(prev_cap)
              let _ = self.sync_id_and_mark_paint(se.id)
              let _ = self.refresh_hover()
              NoOp
            }
            _ => {
              self.clear_pointer_capture()
              self.captured_seq_id = seq_id
              let _ = self.refresh_hover()
              NoOp
            }
          }
      }
    }
    Move => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if self.captured_pointer.is_present() {
        let inside = point_in_rect(x, y, self.captured_rect) &&
          point_in_rect(x, y, self.captured_clip)
        if inside != self.pointer_in_captured {
          self.pointer_in_captured = inside
          let _ = self.sync_id_and_mark_paint(self.captured_pointer)
        }
      }
      let _ = self.refresh_hover()
      NoOp
    }
    Up => {
      self.last_pointer_x = x
      self.last_pointer_y = y
      self.has_pointer_pos = true
      if seq_id == 0U || seq_id != self.captured_seq_id {
        let _ = self.refresh_hover()
        return NoOp
      }
      let cap = self.captured_pointer
      let cap_rect = self.captured_rect
      let cap_clip = self.captured_clip
      let cap_scope = self.captured_action_scope
      let cap_slot = self.captured_action_slot
      self.clear_pointer_capture()
      let _ = self.refresh_hover()
      guard cap.is_present() && cap_slot >= 0 else { return NoOp }
      if self.is_valid(cap) &&
        (self.control_flags[cap.idx] & ctrl_disabled) != 0U {
        return NoOp
      }
      if point_in_rect(x, y, cap_rect) && point_in_rect(x, y, cap_clip) {
        ClickCompleted(cap, cap_scope, cap_slot)
      } else {
        NoOp
      }
    }
    Cancel =>
      if seq_id != 0U && seq_id == self.captured_seq_id {
        self.clear_pointer_capture()
        Cancelled
      } else {
        NoOp
      }
  }
}

///|
fn Scene::clear_pointer_capture(self : Scene) -> Unit {
  let prev = self.captured_pointer
  self.captured_pointer = StableId::invalid()
  self.captured_seq_id = 0U
  self.captured_rect = @nb.Rect::zero()
  self.captured_clip = @nb.Rect::zero()
  self.captured_action_scope = -1
  self.captured_action_slot = -1
  self.pointer_in_captured = false
  let _ = self.sync_id_and_mark_paint(prev)
}

///|
fn Scene::scroll_slot_by(
  self : Scene,
  slot : Int32,
  dx_pt : Float,
  dy_pt : Float,
) -> Bool {
  if !(self.layouts[slot].overflow is Clip) {
    return false
  }
  let r = self.rects[slot]
  let max_sx = max_f(0.0, r.content_w - r.w)
  let max_sy = max_f(0.0, r.content_h - r.h)
  let old_x = self.scroll_x[slot]
  let old_y = self.scroll_y[slot]
  let new_x = (old_x + @nb.sanitize_float(dx_pt)).clamp(min=0.0, max=max_sx)
  let new_y = (old_y + @nb.sanitize_float(dy_pt)).clamp(min=0.0, max=max_sy)
  if new_x != old_x || new_y != old_y {
    self.scroll_x[slot] = new_x
    self.scroll_y[slot] = new_y
    self.scroll_pending_settle[slot] = true
    self.last_scrolled_slot = slot
    self.dirty = self.dirty | dirty_scroll | dirty_paint
    true
  } else {
    false
  }
}

///|
fn Scene::flush_scroll_settled(self : Scene, slot : Int32) -> Unit {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return
  }
  if !self.scroll_pending_settle[slot] {
    return
  }
  self.scroll_pending_settle[slot] = false
  let act_scope = self.scroll_pending_scope[slot]
  let act_slot = self.scroll_pending_slot[slot]
  self.scroll_pending_scope[slot] = -1
  self.scroll_pending_slot[slot] = -1
  if act_slot >= 0 {
    self.settled_scrolls.push(
      (
        { idx: slot, gen: self.slot_gen[slot], },
        act_scope,
        act_slot,
        self.scroll_x[slot],
        self.scroll_y[slot],
      ),
    )
  }
}

///|
/// Flush every slot with `scroll_pending_settle[s] == true` except `keep_slot` (pass `-1` to flush all).
/// Enforces the single-owner invariant so no pending scroll container can ever be stranded across
/// target switches, zero-delta events, or OS momentum transitions.
fn Scene::flush_other_scroll_settled(self : Scene, keep_slot : Int32) -> Unit {
  for s = 0; s < self.scroll_pending_settle.length(); s = s + 1 {
    if s != keep_slot && self.scroll_pending_settle[s] {
      self.flush_scroll_settled(s)
    }
  }
}

///|
/// Apply a scroll event with the double-inertia guard (`docs/phase1-spec.md` §2.4) and
/// strict single-owner `on_scroll_settled` invariant:
/// - `ScrollPhase::Cancelled`: stops inertia without integrating `dx/dy` and flushes all pending settles.
/// - OS native momentum (`momentum_phase != None` or `precise == true`):
///   integrates OS deltas directly (including any final delta on `Ended`) and
///   NEVER activates engine-side inertia simulation on top.
/// - At exit, at most ONE active owner (`inertia_target`, `os_momentum_active` target, active
///   precise drag target, or `precise_settle_slot`) retains `scroll_pending_settle`; every other
///   pending container is flushed immediately so no `on_scroll_settled` can ever be dropped.
pub fn Scene::apply_scroll(
  self : Scene,
  now_ns : UInt64,
  phase : ScrollPhase,
  momentum_phase : MomentumPhase,
  precise : Bool,
  x_pt : Float,
  y_pt : Float,
  dx_pt : Float,
  dy_pt : Float,
) -> Bool {
  if phase is Cancelled {
    self.precise_settle_slot = -1
    self.precise_settle_deadline_ns = 0UL
    self.os_momentum_active = false
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_target = StableId::invalid()
    self.flush_other_scroll_settled(-1)
    let _ = self.refresh_hover()
    return false
  }

  let hit_entry = self.hit_test_entry_accepted(x_pt, y_pt, false, true)
  let hit_slot = match hit_entry {
    Some(e) => if self.is_valid(e.id) { e.id.idx } else { -1 }
    None => -1
  }

  let moved = match hit_entry {
    Some(e) =>
      if self.is_valid(e.id) {
        let m = self.scroll_slot_by(e.id.idx, dx_pt, dy_pt)
        if m {
          // Freeze the Accepted-snapshot action ref (also refreshed on any later Accepted snapshot)
          self.scroll_pending_scope[e.id.idx] = e.action_scope
          self.scroll_pending_slot[e.id.idx] = e.action_slot
        }
        m
      } else {
        false
      }
    None => false
  }

  // Determine the single active owner (if any) responsible for settling after this event.
  // Every other slot with `scroll_pending_settle == true` is flushed immediately at exit.
  let mut owner_slot = -1
  match momentum_phase {
    Began | Changed => {
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.os_momentum_active = true
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      owner_slot = if hit_slot >= 0 {
        hit_slot
      } else {
        self.last_scrolled_slot
      }
    }
    Ended => {
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.os_momentum_active = false
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      owner_slot = -1 // Momentum ended: flush all pending containers immediately
    }
    None => {
      self.os_momentum_active = false
      if precise {
        self.inertia_vx = 0.0
        self.inertia_vy = 0.0
        self.inertia_target = StableId::invalid()
        if phase is Began || phase is Changed {
          // Active trackpad finger drag (will terminate with Ended or Cancelled)
          self.precise_settle_slot = -1
          self.precise_settle_deadline_ns = 0UL
          owner_slot = hit_slot
        } else {
          // Either trackpad finger-lift (`Ended`) OR phaseless pixel-unit mouse wheel (`None`,
          // e.g. kCGScrollEventUnitPixel with no trailing Ended): arm/renew the 32ms grace timer
          // so flick momentum cancels it cleanly and phaseless pixel scrolling settles once idle.
          let settle_slot = if hit_slot >= 0 {
            hit_slot
          } else {
            self.last_scrolled_slot
          }
          if settle_slot >= 0 &&
            settle_slot < self.scroll_pending_settle.length() &&
            self.scroll_pending_settle[settle_slot] {
            self.precise_settle_slot = settle_slot
            self.precise_settle_deadline_ns = now_ns + precise_settle_grace_ns
            owner_slot = settle_slot
          } else {
            self.precise_settle_slot = -1
            self.precise_settle_deadline_ns = 0UL
            owner_slot = -1
          }
        }
      } else {
        // Discrete mouse wheel (never an OS trackpad momentum continuation)
        self.precise_settle_slot = -1
        self.precise_settle_deadline_ns = 0UL
        if moved && hit_slot >= 0 {
          let vx = @nb.sanitize_float(dx_pt) * (8.0 : Float)
          let vy = @nb.sanitize_float(dy_pt) * (8.0 : Float)
          if vx.abs() >= (0.5 : Float) || vy.abs() >= (0.5 : Float) {
            self.inertia_target = {
              idx: hit_slot,
              gen: self.slot_gen[hit_slot],
            }
            self.inertia_vx = vx
            self.inertia_vy = vy
            self.inertia_last_ns = now_ns
            owner_slot = hit_slot
          } else {
            self.inertia_vx = 0.0
            self.inertia_vy = 0.0
            self.inertia_target = StableId::invalid()
            owner_slot = -1
          }
        } else if self.has_active_scroll_inertia() {
          owner_slot = self.inertia_target.idx
        } else {
          // Zero-delta discrete wheel (e.g. already at scroll boundary) with no active inertia:
          // do not strand any previously pending container — flush immediately!
          owner_slot = -1
        }
      }
    }
  }

  self.flush_other_scroll_settled(owner_slot)
  let _ = self.refresh_hover()
  moved
}

///|
/// Returns true iff a deferred trackpad finger-lift settle grace timer is pending.
pub fn Scene::has_pending_scroll_settle(self : Scene) -> Bool {
  self.precise_settle_deadline_ns > 0UL && self.precise_settle_slot >= 0
}

///|
/// Returns true iff engine-side scroll inertia is currently active (DisplayLink should stay awake).
pub fn Scene::has_active_scroll_inertia(self : Scene) -> Bool {
  !self.os_momentum_active &&
  self.is_valid(self.inertia_target) &&
  (
    self.inertia_vx.abs() >= (0.5 : Float) ||
    self.inertia_vy.abs() >= (0.5 : Float)
  )
}

///|
/// Advance engine-side discrete scroll inertia and any deferred trackpad finger-lift settle window.
/// Never runs engine inertia while OS native momentum is active.
pub fn Scene::tick_scroll_inertia(self : Scene, now_ns : UInt64) -> Bool {
  if self.precise_settle_deadline_ns > 0UL && self.precise_settle_slot >= 0 {
    if now_ns >= self.precise_settle_deadline_ns {
      let s = self.precise_settle_slot
      self.precise_settle_slot = -1
      self.precise_settle_deadline_ns = 0UL
      self.flush_scroll_settled(s)
    }
  }
  if !self.has_active_scroll_inertia() {
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_target = StableId::invalid()
    return false
  }
  let dt_ns = if now_ns > self.inertia_last_ns {
    now_ns - self.inertia_last_ns
  } else {
    0UL
  }
  self.inertia_last_ns = now_ns
  let raw_dt = Float::from_double(dt_ns.to_double() / 1_000_000_000.0)
  let dt = raw_dt.clamp(min=0.0, max=0.05)
  if dt <= 0.0 {
    return true
  }
  let target_slot = self.inertia_target.idx
  let moved = self.scroll_slot_by(
    target_slot,
    self.inertia_vx * dt,
    self.inertia_vy * dt,
  )
  let damp : Float = max_f(0.0, (1.0 : Float) - dt * (8.0 : Float))
  self.inertia_vx = self.inertia_vx * damp
  self.inertia_vy = self.inertia_vy * damp
  if !moved || !self.has_active_scroll_inertia() {
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_target = StableId::invalid()
    self.flush_scroll_settled(target_slot)
    let _ = self.refresh_hover()
    false
  } else {
    true
  }
}

///|
/// Handle `SubmitResult` state transitions strictly per `docs/phase1-spec.md` §2.4:
/// - `Accepted`: clears paint/scroll dirty flags and publishes frozen hit-test snapshot.
/// - `Retry`: keeps dirty flags (`DIRTY_PAINT`), never reruns `view`/`layout`, never publishes snapshot.
/// - `NeedFull`: marks `DIRTY_LAYOUT | DIRTY_PAINT` iff logical `pt` size changed, else `DIRTY_PAINT` only.
/// - `NeedReshape`: invalidates all cached `shape_id`s WITHOUT calling `release_shape`,
///   clears measure caches, sets `font_epoch = 0` so next `layout()` syncs the host's new epoch,
///   and marks `DIRTY_LAYOUT | DIRTY_PAINT` (never `DIRTY_VIEW`).
pub fn Scene::on_submit_result(
  self : Scene,
  res : SubmitResult,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  pt_size_changed~ : Bool = false,
) -> Unit {
  match res {
    Accepted => {
      self.clear_dirty(dirty_paint | dirty_scroll)
      self.publish_accepted_snapshot(viewport_w_pt, viewport_h_pt)
      let _ = self.refresh_hover()
    }
    Retry => self.mark_dirty(dirty_paint)
    NeedFull =>
      if pt_size_changed {
        self.invalidate_all_measure_caches()
        self.mark_dirty(dirty_layout | dirty_paint)
      } else {
        self.mark_dirty(dirty_paint)
      }
    NeedReshape => {
      self.font_epoch = 0U
      // Host already invalidated old-epoch shape_ids: clear without calling release_shape!
      self.stale_shape_ids.clear()
      for i = 0; i < self.shaped.length(); i = i + 1 {
        self.shaped[i] = None
        self.shaped_wrapped[i] = false
        self.measure_cache[i] = MeasureCache2::empty()
      }
      self.mark_dirty(dirty_layout | dirty_paint)
    }
  }
}

///|
fn Scene::invalidate_all_measure_caches(self : Scene) -> Unit {
  for i = 0; i < self.measure_cache.length(); i = i + 1 {
    self.measure_cache[i] = MeasureCache2::empty()
  }
}
