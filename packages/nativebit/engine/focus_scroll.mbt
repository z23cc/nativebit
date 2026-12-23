///|
/// The union of the visible clip at every legal offset, in current coordinates.
fn Scene::reachable_clip(self : Scene, slot : Int32, r : @nb.Rect) -> @nb.Rect {
  if r.is_empty() {
    return r
  }
  let (x, y) = self.max_scroll_d(slot)
  @nb.Rect::new(
    r.x - Float::from_double(self.scroll_x[slot]),
    r.y - Float::from_double(self.scroll_y[slot]),
    r.w + Float::from_double(x),
    r.h + Float::from_double(y),
  )
}

///|
fn focus_shift(a : Float, size : Float, view : Float) -> Double {
  let pad = ((view - size) * 0.5).clamp(min=0.0, max=4.0)
  let start = a - pad
  let end = a + size + pad - view
  if start < 0.0 && end < 0.0 {
    start.max(end).to_double()
  } else if start > 0.0 && end > 0.0 {
    start.min(end).to_double()
  } else {
    0.0
  }
}

///|
fn Scene::reveal_focus(self : Scene, id : StableId) -> Unit {
  let mut i = self.parents[id.idx]
  while i >= 0 {
    if self.layouts[i].overflow is Clip && self.text_slot[i] != id.idx {
      let parent : StableId = { idx: i, gen: self.slot_gen[i], }
      if self.abs_rect(id) is Some(r) && self.abs_rect(parent) is Some(p) {
        let dx = focus_shift(r.x - p.x, r.w, p.w)
        let dy = focus_shift(r.y - p.y, r.h, p.h)
        if dx != 0.0 || dy != 0.0 {
          self.apply_scroll_request(
            parent,
            self.scroll_x[i] + dx,
            self.scroll_y[i] + dy,
          )
          |> ignore
        }
      }
    }
    i = self.parents[i]
  }
}

///|
/// The accepted tree still contains the old path even when a whole subtree
/// was detached. Keep generations so reused slots never inherit the stop.
fn Scene::remember_focus(self : Scene) -> Unit {
  guard self.cold is Some(c) && c.accepted_keymap is Some(s) else { return }
  let at = acc_km_entry_for(s, self.focused_node)
  if at >= 0 {
    c.tab_anchor = Some((s.nodes.copy(), at))
  }
}

///|
pub fn Scene::set_focus_hidden(
  self : Scene,
  id : StableId,
  hidden : Bool,
) -> Unit {
  let c = self.ensure_cold()
  if hidden {
    c.hidden_focus[pack_stable_id(id)] = true
  } else {
    c.hidden_focus.remove(pack_stable_id(id))
  }
  self.mark_dirty(dirty_hit)
}

///|
/// A pending layout may expose the requested node. Recheck once at settlement.
pub fn Scene::focus_id(
  self : Scene,
  id : StableId,
  w : Float,
  h : Float,
) -> Bool {
  if self.try_restore_focus(id, w, h) {
    return true
  }
  guard self.is_valid(id) &&
    (self.control_flags[id.idx] & (ctrl_focusable | ctrl_disabled)) ==
    ctrl_focusable &&
    (self.dirty & dirty_layout) != 0U &&
    self.is_node_interactive_in_stack(id) else {
    return false
  }
  self.ensure_cold().pending_focus = id
  self.mark_dirty(dirty_hit)
  true
}
