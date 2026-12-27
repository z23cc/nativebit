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
  /// The field, and where the pointer is in the points of its text (`Scene::accepted_text`).
  TextInputDown(StableId, Float, Float)
  TextInputDrag(StableId, Float, Float)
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
  let out = []
  let mut at = self.settled_scrolls
  self.settled_scrolls = None
  while at is Some(s) {
    out.push((s.id, s.action_scope, s.action_slot, s.x, s.y))
    at = s.before
  }
  out.rev_in_place()
  out
}

///|
/// A scroll that came to rest, and the ones before it. A chain, so that only an app that asks for
/// them links an array of them.
priv struct SettledScroll {
  id : StableId
  action_scope : Int32
  action_slot : Int32
  x : Float
  y : Float
  before : SettledScroll?
}

///|
fn Scene::is_hover_suppressed(self : Scene) -> Bool {
  self.os_momentum_active || self.has_active_scroll_inertia()
}

///|
fn Scene::is_in_hovered_chain(self : Scene, id : StableId) -> Bool {
  for cur in self.hovered_chain {
    if cur == id {
      return true
    }
  }
  false
}

///|
fn Scene::compute_slot_state_mask(self : Scene, id : StableId) -> UInt32 {
  let flags = self.control_flags[id.idx]
  // Spec §2.3: DISABLED is the sole behavior gate; never sets HOVER / ACTIVE / FOCUS_VISIBLE.
  if (flags & ctrl_disabled) != 0U {
    return state_disabled
  }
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
/// Returns `true` iff the node looks different: its `resolved_paints`, or a transform its state sets.
fn Scene::sync_slot_state_and_resolve(self : Scene, slot : Int32) -> Bool {
  if slot < 0 || slot >= self.alive.length() || !self.alive[slot] {
    return false
  }
  let old_mask = self.state_masks[slot]
  let id : StableId = { idx: slot, gen: self.slot_gen[slot], }
  let new_mask = self.compute_slot_state_mask(id)
  let old_props = self.resolved_paints[slot]
  let new_props = resolve_paint_props(
    self.paints[slot],
    self.style_table.get(self.style_ids[slot]),
    new_mask,
  )
  self.state_masks[slot] = new_mask
  self.resolved_paints[slot] = new_props
  // ADR-3: the only non-default writer of `resolved_paints`, so growing the reach here
  // covers `set_paint`, `set_style_deltas`, theme hotswap and every hover / active /
  // focus-visible outline or shadow that a state mask can switch on.
  self.grow_cull_reach(paint_reach_pt(new_props))
  new_props != old_props ||
  (
    new_mask != old_mask &&
    self.cold is Some({ springs: Some(st), .. }) &&
    (st.has_state_transform)(id)
  )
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
  for id in old_chain {
    if self.sync_id_and_mark_paint(id) {
      changed = true
    }
  }
  for id in next_chain {
    if self.sync_id_and_mark_paint(id) {
      changed = true
    }
  }
  changed
}

///|
fn Scene::set_focused(self : Scene, next : StableId, visible : Bool) -> Bool {
  let present = next.is_present()
  let show = present && visible
  // An accepted pointer hit can predate a disable in the same event batch.
  if present &&
    (
      !self.is_valid(next) ||
      (self.control_flags[next.idx] & (ctrl_disabled | ctrl_focusable)) !=
      ctrl_focusable
    ) {
    return false
  }
  if present {
    if self.cold is Some(c) {
      c.tab_anchor = None
      c.last_focus = next
      c.pending_focus = StableId::invalid()
    }
  }
  let prev = self.focused_node
  let moved = prev != next
  if !moved && self.focus_visible == show {
    return false
  }
  if prev.is_present() && !present && self.cold is Some(c) {
    c.last_focus = StableId::invalid()
  }
  if moved {
    self.mutated_since_accept = true
  }
  // The ring coming, going or moving is a change of the window's own, even where nothing is drawn
  // for it: the host reads the new focus with the frame.
  if self.focus_visible || show {
    self.mark_dirty(dirty_paint)
  }
  self.focused_node = next
  self.focus_visible = show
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
  parent_origin_x : Double,
  parent_origin_y : Double,
  clip_opt : @nb.Rect?,
  out : Array[Int32],
  accepted_gens : Array[UInt32]?,
  walk : FocusWalk?,
) -> Unit {
  if slot < 0 || !self.alive[slot] {
    return
  }
  match clip_opt {
    Some(c) if c.is_empty() => return
    _ => ()
  }
  let r = self.rects[slot]
  let abs_x_d = parent_origin_x + r.x.to_double()
  let abs_y_d = parent_origin_y + r.y.to_double()
  let abs_x = Float::from_double(abs_x_d)
  let abs_y = Float::from_double(abs_y_d)
  let node_rect = @nb.Rect::new(abs_x, abs_y, r.w, r.h)
  let visible = match clip_opt {
    Some(c) => node_rect.intersect(c) is Some(_)
    None => !node_rect.is_empty()
  }
  let flags = self.control_flags[slot]
  let st = self.layouts[slot]
  if (flags & ctrl_disabled) != 0U || (walk is Some(w) && (w.hidden)(slot)) {
    return
  }
  if (flags & (ctrl_focusable | ctrl_disabled)) == ctrl_focusable {
    // New rows have no bounds between reconciliation and the next layout.
    // Only keyboard navigation can use declared size in that interval.
    if visible ||
      (
        r.w == 0.0 &&
        r.h == 0.0 &&
        accepted_gens is Some(gens) &&
        (slot >= gens.length() || gens[slot] != self.slot_gen[slot]) &&
        st.h() is Pt(h) &&
        h > 0.0 &&
        (st.w() is Auto || st.w_val > 0.0)
      ) {
      out.push(slot)
    }
  }
  let bw = max_f(0.0, @nb.sanitize_float(st.border_width))
  let child_clip_opt : @nb.Rect? = if st.overflow is Clip {
    let inner = @nb.Rect::new(
      abs_x + bw,
      abs_y + bw,
      max_f(0.0, r.w - bw * 2.0),
      max_f(0.0, r.h - bw * 2.0),
    )
    let clip = match clip_opt {
      Some(c) =>
        match c.intersect(inner) {
          Some(ic) => ic
          None => return
        }
      None => inner
    }
    Some(if walk is Some(w) { (w.reach)(slot, clip) } else { clip })
  } else {
    clip_opt
  }
  match child_clip_opt {
    Some(c) if c.is_empty() => return
    _ => ()
  }
  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x_d, abs_y_d)
  let mut c = self.first_child[slot]
  while c >= 0 {
    self.collect_focusable_slots(
      c, child_ox, child_oy, child_clip_opt, out, accepted_gens, walk,
    )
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
  // Tab chord: NB virtual key `vk_tab` or logical "\t"
  if keycode != vk_tab && unmod_chars != "\t" {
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
        e.is_shown() {
        order.push(e.id.idx)
      }
    }
  } else {
    self.focus_walks += 1U
    self.collect_focusable_slots(
      self.root.idx,
      0.0,
      0.0,
      None,
      order,
      None,
      None,
    )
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
let precise_settle_grace_ns : UInt64 = 32_000_000UL

///|
priv enum HitProbe {
  Hit(AcceptedHitEntry)
  BlockedDisabled
  Miss
}

///|
/// Publish a completely self-contained, frozen flat paint-order hit-test list.
/// Called ONLY when `SubmitResult::Accepted` is returned (spec §2.4).
/// Subsequent `reconcile` mutations during `Retry` CANNOT corrupt hit-testing.
pub fn Scene::publish_accepted_snapshot(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Unit {
  let vw = max_f(0.0, @nb.sanitize_float(viewport_w_pt))
  let vh = max_f(0.0, @nb.sanitize_float(viewport_h_pt))
  if self.cold is Some({ accept_presented: Some(accept), .. }) {
    accept(self, vw, vh)
    return
  }
  // ADR-1: nothing frozen inside `AcceptedHitEntry` can have moved unless `dirty_hit` was
  // set or the viewport resized, so the existing snapshot is still exact. The accepted
  // generation, viewport and pending scroll-action table are promoted either way; only the
  // paint-order walk is skipped. A `Retry` frame never reaches here, so `dirty_hit` survives
  // it and the next `Accepted` frame republishes.
  let rebuild = self.accepted_frame_id == 0U ||
    (self.dirty & dirty_hit) != 0U ||
    self.accepted_viewport_w_pt != vw ||
    self.accepted_viewport_h_pt != vh
  if rebuild {
    // A staged frame may share the entries.
    self.accepted_hits = []
    self.accepted_hits_rebuilds = self.accepted_hits_rebuilds + 1U
  }
  self.dirty = self.dirty & dirty_hit.lnot()
  self.accepted_frame_id = self.frame_id
  self.accepted_viewport_w_pt = vw
  self.accepted_viewport_h_pt = vh
  self.mutated_since_accept = false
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
  guard rebuild && self.is_valid(self.root) else { return }
  self.publish_node_snapshot(
    self.root.idx,
    0.0,
    0.0,
    @nb.Rect::new(0.0, 0.0, vw, vh),
  )
  self.count_hits(self)
}

///|
/// Counts the entries just made for the frame `shown`.
fn Scene::count_hits(self : Scene, shown : Scene) -> Unit {
  self.hit_nodes_made += shown.accepted_hits.length().to_uint64()
}

///|
fn Scene::publish_node_snapshot(
  self : Scene,
  slot : Int32,
  parent_origin_x : Double,
  parent_origin_y : Double,
  clip : @nb.Rect,
) -> Unit {
  if clip.is_empty() {
    return
  }
  let r = self.rects[slot]
  let abs_x_d = parent_origin_x + r.x.to_double()
  let abs_y_d = parent_origin_y + r.y.to_double()
  let abs_x = Float::from_double(abs_x_d)
  let abs_y = Float::from_double(abs_y_d)
  let node_rect = @nb.Rect::new(abs_x, abs_y, r.w, r.h)
  let st = self.layouts[slot]
  let flags = self.control_flags[slot]
  let has_action = self.action_slot[slot] >= 0 &&
    (flags & ctrl_scroll_only) == 0U
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  let scrollable = st.overflow is Clip && (max_sx > 0.0 || max_sy > 0.0)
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
  let (child_ox, child_oy) = self.child_origin_d(slot, abs_x_d, abs_y_d)
  // C4: Freeze exact text origin (abs + border + pad - scroll) for ctrl_text_input drag-selection.
  let text : NodeMap? = if (flags & ctrl_text_input) != 0U {
    let ts = self.text_slot[slot]
    let (tx, ty) = if ts >= 0 && ts < self.alive.length() && self.alive[ts] {
      let tr = self.rects[ts]
      self.text_start_d(
        ts,
        child_ox + tr.x.to_double(),
        child_oy + tr.y.to_double(),
      )
    } else {
      self.text_start_d(slot, abs_x_d, abs_y_d)
    }
    Some({ ..upright, flat: { ..laid_out, tx, ty, }, })
  } else {
    None
  }
  self.accepted_hits.push({
    parent: self.parents[slot],
    press: self.layouts[slot].grid.press,
    id: { idx: slot, gen: self.slot_gen[slot], },
    rect: node_rect,
    clip,
    finer: None,
    layout_rect: node_rect,
    map: upright,
    has_action,
    action_scope: self.action_scope[slot],
    action_slot: self.action_slot[slot],
    scrollable,
    control_flags: flags,
    has_style_deltas: self.style_ids[slot] >= 0,
    text,
  })
  if child_clip.is_empty() {
    return
  }
  let order = self.measure_cache[slot].order
  let mut pos = 0
  let mut c = if order is Some(ids) { ids[0] } else { self.first_child[slot] }
  while c >= 0 {
    self.publish_node_snapshot(c, child_ox, child_oy, child_clip)
    c = if order is Some(ids) {
      pos += 1
      if pos < ids.length() {
        ids[pos]
      } else {
        -1
      }
    } else {
      self.next_sibling[c]
    }
  }
}

///|
/// Where the first line of the text of `slot` begins, laid out at `(x, y)`: inside its border and
/// padding, and scrolled.
fn Scene::text_start_d(
  self : Scene,
  slot : Int32,
  x : Double,
  y : Double,
) -> (Double, Double) {
  let st = self.layouts[slot]
  let (x, y) = self.child_origin_d(slot, x, y)
  let edge = max_f(0.0, @nb.sanitize_float(st.border_width)).to_double()
  (
    x + max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() + edge,
    y + max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() + edge,
  )
}

///|
/// Hit-test the last accepted frame. Action queries respect press insets.
pub fn Scene::hit_test_accepted(
  self : Scene,
  x_pt : Float,
  y_pt : Float,
  require_action~ : Bool = false,
) -> StableId {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  // Signal asks for an action on both Down and Up. Hover and focus use the actual box.
  if require_action {
    if self.down_target(x, y, false) is Hit(e) {
      return e.id
    }
  } else {
    for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
      let e = self.accepted_hits[i]
      if e.contains(x, y) {
        return e.id
      }
    }
  }
  StableId::invalid()
}

///|
fn Scene::down_target(
  self : Scene,
  x : Float,
  y : Float,
  focus : Bool,
) -> HitProbe {
  // A retired winner still shields the surface below it. Resolve identity
  // only after real boxes and expanded press areas have competed.
  match self.probe_down(x, y, focus) {
    Hit(e) if !self.is_valid(e.id) => BlockedDisabled
    result => result
  }
}

///|
fn Scene::probe_down(
  self : Scene,
  x : Float,
  y : Float,
  focus : Bool,
) -> HitProbe {
  // Keep only the topmost inset hit and continue looking for an actual box.
  let mut fallback = Miss
  let mut parent = -1
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    // Reverse preorder passes each frozen parent once, including noninteractive wrappers.
    let ancestor = e.id.idx == parent
    if ancestor {
      parent = e.parent
    }
    let blocked = (e.control_flags & (ctrl_disabled | ctrl_pointer_barrier)) !=
      0U
    let target = if focus {
      (e.control_flags & ctrl_focusable) != 0U
    } else {
      e.has_action
    }
    if !blocked && !target {
      continue
    }
    if e.contains(x, y) {
      return if ancestor {
        fallback
      } else if blocked {
        BlockedDisabled
      } else {
        Hit(e)
      }
    } else if !focus &&
      fallback is Miss &&
      !blocked &&
      e.press is Some(_) &&
      e.contains(x, y, press=true) {
      fallback = Hit(e)
      parent = e.parent
    }
  }
  fallback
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
      (
        e.control_flags &
        (ctrl_focusable | ctrl_disabled | ctrl_pointer_barrier)
      ) !=
      0U ||
      e.has_style_deltas
    if !interactive {
      continue
    }
    if e.contains(x, y) {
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
  self.route_pointer(seq_id, phase, x_pt, y_pt, false, true)
}

///|
/// `apply_pointer` and `apply_pointer_ext`.
fn Scene::route_pointer(
  self : Scene,
  seq_id : UInt32,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
  preserve_focus : Bool,
  hover : Bool,
) -> PointerOutcome {
  let x = @nb.sanitize_float(x_pt)
  let y = @nb.sanitize_float(y_pt)
  if hover && !(phase is Cancel) {
    self.last_pointer_x = x
    self.last_pointer_y = y
    self.has_pointer_pos = true
  }
  let outcome = match phase {
    Down => {
      // 1. Focus target (independent of click target; Disabled or a barrier blocks focus-through)
      if !preserve_focus {
        match self.down_target(x, y, true) {
          Hit(fe) => self.set_focused(fe.id, false) |> ignore
          BlockedDisabled => ()
          Miss => {
            let _ = self.set_focused(StableId::invalid(), false)
          }
        }
      }
      // 2. Click / capture target (skips style-only / focusable-only children; the same two block)
      match self.down_target(x, y, false) {
        BlockedDisabled => {
          self.clear_pointer_capture()
          if hover {
            let _ = self.set_hovered(StableId::invalid())
          }
          return NoOp
        }
        Hit(e) => self.capture_hit(e, seq_id, x, y)
        Miss =>
          // No clickable ancestor; allow ctrl_text_input or pure style-delta target to capture
          match self.hit_test_interactive_accepted(x, y) {
            Some(se) if self.is_valid(se.id) &&
              (se.control_flags & ctrl_disabled) == 0U &&
              (
                (se.control_flags & ctrl_text_input) != 0U ||
                se.has_style_deltas
              ) => self.capture_hit(se, seq_id, x, y)
            _ => {
              self.clear_pointer_capture()
              self.captured_seq_id = seq_id
              NoOp
            }
          }
      }
    }
    Move => self.move_captured(x, y)
    Up =>
      if seq_id != 0U && seq_id == self.captured_seq_id {
        self.release_captured(x, y)
      } else {
        NoOp
      }
    Cancel =>
      return if seq_id != 0U && seq_id == self.captured_seq_id {
        self.clear_pointer_capture()
        Cancelled
      } else {
        NoOp
      }
  }
  if hover {
    self.refresh_hover() |> ignore
  }
  outcome
}

///|
/// Gives the press `seq_id` at a window point to `e`, until its end.
fn Scene::capture_hit(
  self : Scene,
  e : AcceptedHitEntry,
  seq_id : UInt32,
  x : Float,
  y : Float,
) -> PointerOutcome {
  let prev = self.captured_pointer
  self.captured_pointer = e.id
  self.captured_seq_id = seq_id
  self.captured_hit = Some(e)
  self.pointer_in_captured = true
  let _ = self.sync_id_and_mark_paint(prev)
  let _ = self.sync_id_and_mark_paint(e.id)
  match e.text {
    Some(text) => {
      let (x, y) = e.text_point(text, x, y)
      TextInputDown(e.id, x, y)
    }
    None if e.has_action => Captured(e.id, e.action_scope, e.action_slot)
    None => NoOp
  }
}

///|
fn Scene::move_captured(self : Scene, x : Float, y : Float) -> PointerOutcome {
  guard self.captured_pointer.is_present() && self.captured_hit is Some(e) else {
    return NoOp
  }
  guard self.is_valid(e.id) else {
    self.clear_pointer_capture()
    return NoOp
  }
  let inside = e.contains(x, y, press=true)
  if inside != self.pointer_in_captured {
    self.pointer_in_captured = inside
    let _ = self.sync_id_and_mark_paint(e.id)
  }
  guard e.text is Some(text) else { return NoOp }
  let (x, y) = e.text_point(text, x, y)
  TextInputDrag(e.id, x, y)
}

///|
fn Scene::release_captured(
  self : Scene,
  x : Float,
  y : Float,
) -> PointerOutcome {
  let captured = self.captured_pointer
  let hit = self.captured_hit
  self.clear_pointer_capture()
  if captured.is_present() &&
    hit is Some(e) &&
    e.text is None &&
    e.has_action &&
    self.is_valid(e.id) &&
    (self.control_flags[e.id.idx] & ctrl_disabled) == 0U &&
    e.contains(x, y, press=true) {
    ClickCompleted(e.id, e.action_scope, e.action_slot)
  } else {
    NoOp
  }
}

///|
fn Scene::clear_pointer_capture(self : Scene) -> Unit {
  let prev = self.captured_pointer
  self.captured_pointer = StableId::invalid()
  self.captured_seq_id = 0U
  self.captured_hit = None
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
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  let old_x = self.scroll_x[slot]
  let old_y = self.scroll_y[slot]
  let new_x = (old_x + @nb.sanitize_float(dx_pt).to_double()).clamp(
    min=0.0,
    max=max_sx,
  )
  let new_y = (old_y + @nb.sanitize_float(dy_pt).to_double()).clamp(
    min=0.0,
    max=max_sy,
  )
  if new_x != old_x || new_y != old_y {
    self.scroll_x[slot] = new_x
    self.scroll_y[slot] = new_y
    self.scroll_pending_settle[slot] = true
    self.last_scrolled_slot = slot
    self.dirty = self.dirty | dirty_scroll | dirty_paint | dirty_hit
    self.mutated_since_accept = true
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
    self.settled_scrolls = Some({
      id: { idx: slot, gen: self.slot_gen[slot], },
      action_scope: act_scope,
      action_slot: act_slot,
      x: Float::from_double(self.scroll_x[slot]),
      y: Float::from_double(self.scroll_y[slot]),
      before: self.settled_scrolls,
    })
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
    self.settle_scroll(now_ns, phase, Ended, precise, false, 0.0, 0.0)
    let _ = self.refresh_hover()
    return false
  }

  let slot = self.wheel_target(x_pt, y_pt, dx_pt, dy_pt)
  let moved = self.scroll_by_wheel(slot, dx_pt, dy_pt)
  self.settle_scroll(
    now_ns, phase, momentum_phase, precise, moved, dx_pt, dy_pt,
  )
  let _ = self.refresh_hover()
  moved
}

///|
/// Names the one owner a scroll event leaves, if any, and settles every other container. `moved` says
/// whether the event moved what it scrolled, by the distances in the points of that. A cancelled
/// scroll settles as momentum does at its end.
fn Scene::settle_scroll(
  self : Scene,
  now_ns : UInt64,
  phase : ScrollPhase,
  momentum_phase : MomentumPhase,
  precise : Bool,
  moved : Bool,
  dx_pt : Float,
  dy_pt : Float,
) -> Unit {
  self.precise_settle_slot = -1
  self.precise_settle_deadline_ns = 0UL
  self.os_momentum_active = momentum_phase is (Began | Changed)
  // A gesture belongs to what it scrolled last: an event that ends it has no direction, so what is
  // under the pointer does not say.
  let last_slot = self.last_scrolled_slot
  let owner_slot = match momentum_phase {
    Began | Changed => {
      self.inertia_target = StableId::invalid()
      last_slot
    }
    Ended => {
      self.inertia_target = StableId::invalid()
      -1
    }
    None if precise => {
      self.inertia_target = StableId::invalid()
      if phase is (Began | Changed) {
        // Active trackpad finger drag (will terminate with Ended or Cancelled)
        last_slot
      } else if last_slot >= 0 &&
        last_slot < self.scroll_pending_settle.length() &&
        self.scroll_pending_settle[last_slot] {
        // Either trackpad finger-lift (`Ended`) OR phaseless pixel-unit mouse wheel (`None`,
        // e.g. kCGScrollEventUnitPixel with no trailing Ended): arm/renew the 32ms grace timer
        // so flick momentum cancels it cleanly and phaseless pixel scrolling settles once idle.
        self.precise_settle_slot = last_slot
        self.precise_settle_deadline_ns = now_ns + precise_settle_grace_ns
        last_slot
      } else {
        -1
      }
    }
    // Discrete mouse wheel (never an OS trackpad momentum continuation)
    None =>
      if moved {
        let vx = @nb.sanitize_float(dx_pt) * (8.0 : Float)
        let vy = @nb.sanitize_float(dy_pt) * (8.0 : Float)
        if vx.abs() >= (0.5 : Float) || vy.abs() >= (0.5 : Float) {
          self.inertia_target = {
            idx: last_slot,
            gen: self.slot_gen[last_slot],
          }
          self.inertia_vx = vx
          self.inertia_vy = vy
          self.inertia_last_ns = now_ns
          last_slot
        } else {
          self.inertia_target = StableId::invalid()
          -1
        }
      } else if self.has_active_scroll_inertia() {
        self.inertia_target.idx
      } else {
        // Zero-delta discrete wheel (e.g. already at scroll boundary) with no active inertia:
        // do not strand any previously pending container — flush immediately!
        -1
      }
  }
  // No other container may be stranded by a change of target, an event without a distance or the end
  // of momentum.
  for s = 0; s < self.scroll_pending_settle.length(); s = s + 1 {
    if s != owner_slot {
      self.flush_scroll_settled(s)
    }
  }
}

///|
/// Returns true iff a deferred trackpad finger-lift settle grace timer is pending.
pub fn Scene::has_pending_scroll_settle(self : Scene) -> Bool {
  self.precise_settle_deadline_ns > 0UL && self.precise_settle_slot >= 0
}

///|
/// Whether a wheel or trackpad scroll moved `id` and has not come to rest there.
pub fn Scene::is_scroll_unsettled(self : Scene, id : StableId) -> Bool {
  self.is_valid(id) && self.scroll_pending_settle[id.idx]
}

///|
/// The node a wheel, trackpad or its momentum moved last; invalid before that and once it is gone.
pub fn Scene::last_scrolled(self : Scene) -> StableId {
  let slot = self.last_scrolled_slot
  if slot >= 0 {
    { idx: slot, gen: self.slot_gen[slot], }
  } else {
    StableId::invalid()
  }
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
/// - `Retry`, `NeedFull`: the next frame is encoded again from the scene as it is then. Marks
///   `DIRTY_LAYOUT | DIRTY_PAINT` iff logical `pt` size changed, else `DIRTY_PAINT` only.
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
    Retry | NeedFull =>
      if pt_size_changed {
        self.invalidate_all_measure_caches()
        self.mark_dirty(dirty_layout | dirty_paint)
      } else {
        self.mark_dirty(dirty_paint)
      }
    NeedReshape => {
      self.font_epoch = 0U
      self.mutated_since_accept = true
      // Host already invalidated old-epoch shape_ids: clear without calling release_shape!
      self.stale_shape_ids.clear()
      self.fresh_shape_ids.clear()
      self.text_overlays.clear()
      for i = 0; i < self.shaped.length(); i = i + 1 {
        self.shaped[i] = None
        self.measure_cache[i] = MeasureCache2::empty()
      }
      self.mark_dirty(dirty_layout | dirty_paint)
    }
    UnsupportedFeature => {
      self.clear_dirty(dirty_paint | dirty_scroll)
      self.mutated_since_accept = true
    }
    NeedIconRefresh => {
      self.mark_dirty(dirty_paint)
      self.mutated_since_accept = true
    }
  }
}

///|
fn Scene::invalidate_all_measure_caches(self : Scene) -> Unit {
  for i = 0; i < self.measure_cache.length(); i = i + 1 {
    self.measure_cache[i] = MeasureCache2::empty()
  }
}

///|
pub fn Scene::control_flags_of(self : Scene, id : StableId) -> UInt32 {
  if self.is_valid(id) {
    self.control_flags[id.idx]
  } else {
    0U
  }
}

///|
pub fn Scene::text_slot_of(self : Scene, outer_id : StableId) -> StableId {
  guard self.is_valid(outer_id) else { return StableId::invalid() }
  let ts = self.text_slot[outer_id.idx]
  if ts >= 0 && ts < self.alive.length() && self.alive[ts] {
    { idx: ts, gen: self.slot_gen[ts], }
  } else {
    StableId::invalid()
  }
}

///|
pub fn Scene::shaped_of(self : Scene, id : StableId) -> ShapedParagraph? {
  guard self.is_valid(id) else { return None }
  match self.shaped[id.idx] {
    Some(sp) if sp.font_epoch == self.font_epoch => Some(sp)
    _ => None
  }
}

///|
/// Returns the current layout's paragraph for this text and font epoch.
pub fn Scene::laid_out_text_shape(
  self : Scene,
  id : StableId,
  text : String,
  font_epoch : UInt32,
) -> (ShapedParagraph, Float)? {
  guard self.is_valid(id) && self.kinds[id.idx] is Text else { return None }
  let slot = id.idx
  guard self.texts[slot] == text &&
    self.shaped_text[slot] == text &&
    self.shaped[slot] is Some(shape) &&
    shape.font_epoch == font_epoch &&
    shape.font_epoch == self.font_epoch else {
    return None
  }
  Some((shape, self.text_styles[slot].font_size_pt))
}

///|
pub fn Scene::text_of(self : Scene, id : StableId) -> (String, TextStyle)? {
  guard self.is_valid(id) && self.kinds[id.idx] is Text else { return None }
  Some((self.texts[id.idx], self.text_styles[id.idx]))
}

///|
pub fn Scene::find_by_key(self : Scene, key : UInt64) -> StableId {
  if key == 0UL {
    return StableId::invalid()
  }
  for i = 0; i < self.alive.length(); i = i + 1 {
    if self.alive[i] && self.keys[i] == key {
      return { idx: i, gen: self.slot_gen[i], }
    }
  }
  StableId::invalid()
}

///|
pub fn Scene::clear_text_overlay(self : Scene, outer_id : StableId) -> Unit {
  let tid = self.text_slot_of(outer_id)
  if tid.is_present() {
    self.text_overlays.remove(tid.idx)
  }
}

///|
pub fn Scene::clear_all_text_overlays(self : Scene) -> Unit {
  self.text_overlays.clear()
}

///|
/// Programmatic one-shot `ScrollRequest` (`docs/phase2-spec.md` §3.2):
/// clamps `(target_x_pt, target_y_pt)` in `Double` against the latest layout bounds and
/// interrupts any active inertia or pending settle timer on that container.
pub fn Scene::apply_scroll_request(
  self : Scene,
  id : StableId,
  target_x_pt : Double,
  target_y_pt : Double,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let slot = id.idx
  guard self.layouts[slot].overflow is Clip else { return false }
  let (max_sx, max_sy) = self.max_scroll_d(slot)
  let new_x = sanitize_double(target_x_pt).clamp(min=0.0, max=max_sx)
  let new_y = sanitize_double(target_y_pt).clamp(min=0.0, max=max_sy)
  // Interrupt inertia & pending settle on this container
  if self.inertia_target == id {
    self.inertia_target = StableId::invalid()
  }
  if self.precise_settle_slot == slot {
    self.precise_settle_slot = -1
    self.precise_settle_deadline_ns = 0UL
  }
  self.scroll_pending_settle[slot] = false
  self.scroll_pending_scope[slot] = -1
  self.scroll_pending_slot[slot] = -1
  if new_x != self.scroll_x[slot] || new_y != self.scroll_y[slot] {
    self.scroll_x[slot] = new_x
    self.scroll_y[slot] = new_y
    self.dirty = self.dirty | dirty_scroll | dirty_paint | dirty_hit
    self.mutated_since_accept = true
    true
  } else {
    false
  }
}

///|
/// Compute the exact Double-precision viewport origin `(tx, ty)` and ancestor-intersected clip
/// rect for a `Text` node (matching `Scene::encode_node` down to the bit).
fn Scene::text_viewport_origin_and_clip(
  self : Scene,
  text_slot : Int32,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> (Double, Double, @nb.Rect) {
  // Build ancestor chain from root down to text_slot
  let chain : Array[Int32] = []
  let mut cur = text_slot
  while cur >= 0 {
    chain.push(cur)
    cur = self.parents[cur]
  }
  let mut ox = 0.0
  let mut oy = 0.0
  let mut clip = @nb.Rect::new(
    0.0,
    0.0,
    max_f(0.0, @nb.sanitize_float(viewport_w_pt)),
    max_f(0.0, @nb.sanitize_float(viewport_h_pt)),
  )
  for k = chain.length() - 1; k >= 0; k = k - 1 {
    let s = chain[k]
    let r = self.rects[s]
    let st = self.layouts[s]
    let bw = max_f(0.0, @nb.sanitize_float(st.border_width))
    let ax = ox + r.x.to_double()
    let ay = oy + r.y.to_double()
    if st.overflow is Clip {
      let inner = @nb.Rect::new(
        Float::from_double(ax) + bw,
        Float::from_double(ay) + bw,
        max_f(0.0, r.w - bw * 2.0),
        max_f(0.0, r.h - bw * 2.0),
      )
      clip = match clip.intersect(inner) {
        Some(ic) => ic
        None => @nb.Rect::zero()
      }
    }
    if k == 0 {
      let (sx, sy) = self.effective_scroll(s)
      let pad_l = max_f(0.0, @nb.sanitize_float(st.pad_l)).to_double() +
        bw.to_double()
      let pad_t = max_f(0.0, @nb.sanitize_float(st.pad_t)).to_double() +
        bw.to_double()
      ox = ax + pad_l - sx
      oy = ay + pad_t - sy
    } else {
      let (cox, coy) = self.child_origin_d(s, ax, ay)
      ox = cox
      oy = coy
    }
  }
  (ox, oy, clip)
}

///|
/// Adds `[left, right)` to stretches sorted from left to right, joining those that touch.
fn add_span(out : Array[(Float, Float)], left : Float, right : Float) -> Unit {
  guard left < right else { return }
  let slack : Float = 0.015625
  let mut left = left
  let mut right = right
  let mut i = 0
  while i < out.length() && out[i].0 <= right + slack {
    let (a, b) = out[i]
    if b + slack < left {
      i += 1
    } else {
      left = min_f(left, a)
      right = max_f(right, b)
      out.remove(i) |> ignore
    }
  }
  out.insert(i, (left, right))
}

///|
/// Where `[start, end)` is on line `li`, from left to right. A line break inside it adds
/// `newline_w` where the line ends for a reader.
fn[T : TextLayoutPort] visual_line_spans(
  shaper : T,
  sp : ShapedParagraph,
  lines : Array[ShapedLine],
  li : Int32,
  text : String,
  start : Int32,
  end : Int32,
  newline_w : Float,
) -> Array[(Float, Float)] {
  let ln = lines[li]
  let lo = ln.utf16_start
  let hi = lo + ln.utf16_len
  let a = start.max(lo)
  let b = end.min(hi)
  let out = []
  if a < b {
    for s in shaper.line_spans(SpanQuery::new(sp.shape_id, li, a, b)) {
      add_span(out, s.0 + ln.x_pt, s.1 + ln.x_pt)
    }
    // A port that has no answer still has two carets. The range is never dropped.
    if out.is_empty() &&
      caret_x_on_visual_line(shaper, sp, lines, li, a) is Some(x) &&
      caret_x_on_visual_line(shaper, sp, lines, li, b) is Some(y) {
      add_span(out, min_f(x, y), max_f(x, y))
    }
  }
  if hi < text.length() &&
    text[hi] == 0x0A &&
    start <= hi &&
    end > hi &&
    caret_x_on_visual_line(shaper, sp, lines, li, hi) is Some(x) {
    if (x - ln.x_pt) * 2.0 < ln.width_pt {
      add_span(out, x - newline_w, x)
    } else {
      add_span(out, x, x + newline_w)
    }
  }
  out
}

///|
/// Step 3.5 `text_post_layout` (called AFTER `Scene::layout`, BEFORE `Scene::encode`):
/// Builds pure-data `TextOverlay` (selection rects, marked underlines, caret rect) from the
/// current shaped paragraph, optionally auto-reveals the caret via `apply_scroll_request`
/// (ONLY when `auto_reveal == true`, never fighting user scrolling), stores the overlay on
/// `Scene.text_overlays`, and returns single-source viewport-space `CaretGeometry`.
/// Auto-reveal stays inside the field unless the caller also requests ancestor scrolling.
pub fn[T : TextLayoutPort] Scene::apply_text_edit_overlay(
  self : Scene,
  outer_id : StableId,
  edit : TextEditState,
  style : TextOverlayStyle,
  show_caret : Bool,
  auto_reveal : Bool,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
  shaper : T,
  reveal_ancestors~ : Bool = false,
) -> CaretGeometry? {
  guard self.is_valid(outer_id) else { return None }
  let tid = if self.kinds[outer_id.idx] is Text &&
    (self.control_flags[outer_id.idx] & ctrl_editable_text) != 0U {
    outer_id
  } else {
    self.text_slot_of(outer_id)
  }
  guard tid.is_present() else { return None }
  let text_slot = tid.idx
  guard self.shaped_of(tid) is Some(sp) else {
    self.text_overlays.remove(text_slot)
    return None
  }
  let text = self.texts[text_slot]
  let font_size_pt = self.text_styles[text_slot].font_size_pt
  let clean_size = @nb.sanitize_float(font_size_pt)
  let size : Float = if clean_size > 0.0 { clean_size } else { 14.0 }
  let lines = editable_visual_lines(text, sp, size)
  if lines.length() == 0 {
    self.text_overlays.remove(text_slot)
    return None
  }

  let norm = edit.normalized()
  let (sel_s, sel_e) = norm.selection_range()
  let newline_w : Float = size * (0.35 : Float)

  // 1. Selection highlight rectangles (per visual line band, discarding 0-width rects)
  let selection_rects : Array[OverlayQuad] = []
  if sel_s < sel_e {
    for li = 0; li < lines.length(); li = li + 1 {
      let (top, bottom) = visual_line_band(lines, li)
      for
        s in visual_line_spans(
          shaper, sp, lines, li, text, sel_s, sel_e, newline_w,
        ) {
        selection_rects.push({
          rect: @nb.Rect::new(s.0, top, s.1 - s.0, max_f(1.0, bottom - top)),
          color: style.selection_bg,
        })
      }
    }
  }

  // 2. IME marked underlines (1pt unselected, 2pt selected) per clause across wrapped lines
  let marked_underlines : Array[OverlayQuad] = []
  if norm.has_marked() {
    let ms = norm.marked_start
    let clauses : Array[MarkedClause] = if norm.marked_clauses.length() > 0 {
      norm.marked_clauses
    } else {
      [
        {
          start: 0U,
          len: norm.marked_len.reinterpret_as_uint(),
          style: clause_style_unselected,
        },
      ]
    }
    for cl in clauses {
      let cs = ms + cl.start.reinterpret_as_int()
      let ce = cs + cl.len.reinterpret_as_int()
      if cs >= ce {
        continue
      }
      let is_sel = cl.style == clause_style_selected
      let u_h : Float = if is_sel { 2.0 } else { 1.0 }
      let u_col = if is_sel {
        style.underline_selected
      } else {
        style.underline_unselected
      }
      for li = 0; li < lines.length(); li = li + 1 {
        let ln = lines[li]
        let uy = ln.baseline_y_pt + max_f(1.0, ln.descent_pt * (0.5 : Float))
        for s in visual_line_spans(shaper, sp, lines, li, text, cs, ce, 0.0) {
          marked_underlines.push({
            rect: @nb.Rect::new(s.0, uy, s.1 - s.0, u_h),
            color: u_col,
          })
        }
      }
    }
  }

  // 3. Caret local rectangle (computed even when text == "")
  let (caret_line, _) = resolve_caret_visual_line(
    lines,
    norm.focus,
    norm.affinity,
  )
  let caret_x = match
    self.caret_x_in_box(
      shaper,
      text_slot,
      sp,
      lines,
      caret_line,
      norm.focus,
      norm.affinity,
    ) {
    Some(v) => v
    None => {
      self.text_overlays.remove(text_slot)
      return None
    }
  }
  let (c_top, c_bot) = visual_line_band(lines, caret_line)
  let caret_w = max_f(1.0, @nb.sanitize_float(style.caret_w_pt))
  let caret_h = max_f(1.0, c_bot - c_top)
  let local_caret = @nb.Rect::new(caret_x, c_top, caret_w, caret_h)

  // 4. Optional one-shot auto-reveal scroll (triggered ONLY when edit_gen changed)
  if auto_reveal && self.layouts[outer_id.idx].overflow is Clip {
    let outer_slot = outer_id.idx
    let or = self.rects[outer_slot]
    let ost = self.layouts[outer_slot]
    let obw = max_f(0.0, @nb.sanitize_float(ost.border_width))
    let (opl, opr, opt, opb, _, _) = box_edges(ost)
    let tr = self.rects[text_slot]
    let tst = self.layouts[text_slot]
    let tbw = max_f(0.0, @nb.sanitize_float(tst.border_width))
    let tpad_l = max_f(0.0, @nb.sanitize_float(tst.pad_l)) + tbw
    let tpad_t = max_f(0.0, @nb.sanitize_float(tst.pad_t)) + tbw
    // Caret in outer container's content coordinates
    let text_x : Float = if tid == outer_id { 0.0 } else { tr.x }
    let text_y : Float = if tid == outer_id { 0.0 } else { tr.y }
    let cx0 = (text_x + tpad_l + local_caret.x).to_double()
    let cy0 = (text_y + tpad_t + local_caret.y).to_double()
    let cx1 = cx0 + local_caret.w.to_double()
    let cy1 = cy0 + local_caret.h.to_double()
    let vis_w = max_f(0.0, or.w - obw * 2.0).to_double()
    let vis_h = max_f(0.0, or.h - obw * 2.0).to_double()
    let pad_margin_x = max_f(0.0, max_f(opl, opr) - obw).to_double()
    let pad_margin_y = max_f(0.0, max_f(opt, opb) - obw).to_double()
    let mut sx = self.scroll_x[outer_slot]
    let mut sy = self.scroll_y[outer_slot]
    let view_x0 = sx + obw.to_double()
    let view_x1 = sx + obw.to_double() + vis_w
    if cx0 < view_x0 {
      sx = max_d(0.0, cx0 - obw.to_double() - pad_margin_x)
    } else if cx1 > view_x1 {
      sx = cx1 - obw.to_double() - vis_w + pad_margin_x
    }
    let view_y0 = sy + obw.to_double()
    let view_y1 = sy + obw.to_double() + vis_h
    if cy0 < view_y0 {
      sy = max_d(0.0, cy0 - obw.to_double() - pad_margin_y)
    } else if cy1 > view_y1 {
      sy = cy1 - obw.to_double() - vis_h + pad_margin_y
    }
    let _ = self.apply_scroll_request(outer_id, sx, sy)
    // A soft keyboard can clip the list around a field that already fits
    // its own caret. Reveal the line, even when the field exceeds the list.
    if reveal_ancestors && tid == outer_id {
      let (x, y) = self.effective_scroll(outer_slot)
      self.reveal_focus(outer_id, caret={
        ..local_caret,
        x: Float::from_double(cx0 - x),
        y: Float::from_double(cy0 - y),
      })
    }
  }

  // 5. Store pure-data TextOverlay for encode_node
  self.text_overlays[text_slot] = {
    shape_id: sp.shape_id,
    font_epoch: sp.font_epoch,
    selection_rects,
    marked_underlines,
    caret_rect: if show_caret {
      Some(local_caret)
    } else {
      None
    },
    caret_color: style.caret_color,
  }
  // ADR-3: overlay rects are anchored to the same text origin as the glyphs, and the caret
  // may sit one column past the last one, so they extend the node's reach too. Measured
  // four-way through the shared helper: a line whose baseline sits above its ascent puts
  // these rects at a negative offset from the anchor.
  self.refresh_slot_text_reach(text_slot)

  // 6. Compute viewport-space CaretGeometry from the exact same post-scroll origin
  let (tx, ty, clip) = self.text_viewport_origin_and_clip(
    text_slot, viewport_w_pt, viewport_h_pt,
  )
  let vp_caret = @nb.Rect::new(
    Float::from_double(tx + local_caret.x.to_double()),
    Float::from_double(ty + local_caret.y.to_double()),
    local_caret.w,
    local_caret.h,
  )
  let visible = vp_caret.intersect(clip) is Some(_)
  Some({ caret_utf16: norm.focus, rect_pt: vp_caret, visible, })
}

///|
fn max_d(a : Double, b : Double) -> Double {
  if a >= b {
    a
  } else {
    b
  }
}

///|
/// Plain frames have only a text origin. Presented frames carry the inverse of the group.
fn AcceptedHitEntry::text_point(
  self : AcceptedHitEntry,
  text : NodeMap,
  x : Float,
  y : Float,
) -> (Float, Float) {
  if self.finer is Some(f) {
    return (f.unmap)(text, x, y)
  }
  (
    Float::from_double((x.to_double() - text.flat.tx) / text.flat.sx),
    Float::from_double((y.to_double() - text.flat.ty) / text.flat.sy),
  )
}
