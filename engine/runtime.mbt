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
/// Publish a completely self-contained, frozen flat paint-order hit-test list.
/// Called ONLY when `SubmitResult::Accepted` is returned (spec §2.4).
/// Subsequent `reconcile` mutations during `Retry` CANNOT corrupt hit-testing.
pub fn Scene::publish_accepted_snapshot(
  self : Scene,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> Unit {
  self.accepted_hits.clear()
  self.accepted_frame_id = self.frame_id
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
  let has_action = self.action_slot[slot] >= 0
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
/// Apply a pointer event using M1.1 internal `Down/Move/Up/Cancel` capture.
/// Captures the frozen `Down`-time hit geometry and action `(scope, slot)` so
/// background state updates or `Retry` frames never drop or misroute clicks.
pub fn Scene::apply_pointer(
  self : Scene,
  seq_id : UInt32,
  phase : PointerPhase,
  x_pt : Float,
  y_pt : Float,
) -> PointerOutcome {
  match phase {
    Down =>
      match self.hit_test_entry_accepted(x_pt, y_pt, true, false) {
        Some(e) => {
          self.captured_pointer = e.id
          self.captured_seq_id = seq_id
          self.captured_rect = e.rect
          self.captured_clip = e.clip
          self.captured_action_scope = e.action_scope
          self.captured_action_slot = e.action_slot
          Captured(e.id, e.action_scope, e.action_slot)
        }
        None => {
          self.captured_pointer = StableId::invalid()
          self.captured_seq_id = seq_id
          self.captured_rect = @nb.Rect::zero()
          self.captured_clip = @nb.Rect::zero()
          self.captured_action_scope = -1
          self.captured_action_slot = -1
          NoOp
        }
      }
    Move => NoOp
    Up => {
      if seq_id == 0U || seq_id != self.captured_seq_id {
        return NoOp
      }
      let cap = self.captured_pointer
      let cap_rect = self.captured_rect
      let cap_clip = self.captured_clip
      let cap_scope = self.captured_action_scope
      let cap_slot = self.captured_action_slot
      self.clear_pointer_capture()
      guard cap.is_present() && cap_slot >= 0 else { return NoOp }
      let x = @nb.sanitize_float(x_pt)
      let y = @nb.sanitize_float(y_pt)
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
  self.captured_pointer = StableId::invalid()
  self.captured_seq_id = 0U
  self.captured_rect = @nb.Rect::zero()
  self.captured_clip = @nb.Rect::zero()
  self.captured_action_scope = -1
  self.captured_action_slot = -1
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
    self.dirty = self.dirty | dirty_scroll | dirty_paint
    true
  } else {
    false
  }
}

///|
/// Apply a scroll event with the double-inertia guard (`docs/phase1-spec.md` §2.4):
/// - `ScrollPhase::Cancelled`: stops inertia without integrating `dx/dy`.
/// - OS native momentum (`momentum_phase != None` or `precise == true`):
///   integrates OS deltas directly (including any final delta on `Ended`) and
///   NEVER activates engine-side inertia simulation on top.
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
    self.os_momentum_active = false
    self.inertia_vx = 0.0
    self.inertia_vy = 0.0
    self.inertia_target = StableId::invalid()
    return false
  }
  let mut stop_os_momentum_after = false
  match momentum_phase {
    Began | Changed => {
      self.os_momentum_active = true
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
    }
    Ended => {
      self.os_momentum_active = true
      self.inertia_vx = 0.0
      self.inertia_vy = 0.0
      self.inertia_target = StableId::invalid()
      stop_os_momentum_after = true
    }
    None => {
      self.os_momentum_active = false
      if precise {
        self.inertia_vx = 0.0
        self.inertia_vy = 0.0
        self.inertia_target = StableId::invalid()
      }
    }
  }
  let moved = match self.hit_test_entry_accepted(x_pt, y_pt, false, true) {
    Some(e) =>
      if self.is_valid(e.id) {
        let m = self.scroll_slot_by(e.id.idx, dx_pt, dy_pt)
        if !precise && !self.os_momentum_active && m {
          self.inertia_target = e.id
          self.inertia_vx = @nb.sanitize_float(dx_pt) * (8.0 : Float)
          self.inertia_vy = @nb.sanitize_float(dy_pt) * (8.0 : Float)
          self.inertia_last_ns = now_ns
        }
        m
      } else {
        false
      }
    None => false
  }
  if stop_os_momentum_after {
    self.os_momentum_active = false
  }
  moved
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
/// Advance engine-side discrete scroll inertia (stops automatically when velocity decays to zero).
/// Never runs while OS native momentum is active.
pub fn Scene::tick_scroll_inertia(self : Scene, now_ns : UInt64) -> Bool {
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
  let moved = self.scroll_slot_by(
    self.inertia_target.idx,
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
