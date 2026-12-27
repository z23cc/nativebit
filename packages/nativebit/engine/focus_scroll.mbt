///|
/// Only scoped navigation can reveal clipped targets. The unscoped
/// apply_key fallback walks the visible clip just like accepted hit testing.
priv struct FocusWalk {
  hidden : (Int32) -> Bool
  reach : (Int32, @nb.Rect) -> @nb.Rect
}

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
pub fn Scene::reveal(self : Scene, id : StableId) -> Unit {
  if self.is_valid(id) {
    self.reveal_focus(id)
  }
}

///|
/// A hidden node keeps the focus, so showing it again gives the focus back. A disabled one loses it.
fn Scene::focus_disabled(self : Scene, id : StableId) -> Bool {
  let mut slot = id.idx
  while slot >= 0 {
    if (self.control_flags[slot] & ctrl_disabled) != 0U {
      return true
    }
    slot = self.parents[slot]
  }
  false
}

///|
fn Scene::reveal_focus(
  self : Scene,
  id : StableId,
  tab~ : Bool = false,
  caret? : @nb.Rect,
) -> Unit {
  let mut id = id
  let mut target = caret
  let mut i = self.parents[id.idx]
  while i >= 0 {
    if self.is_zoomed(i) && self.parents[i] >= 0 {
      // Whoever zooms it pans to the node; from here out the box it is shown in counts.
      i = self.parents[i]
      id = { idx: i, gen: self.slot_gen[i], }
      target = None
      i = self.parents[i]
      continue
    }
    if !(tab && (self.control_flags[i] & ctrl_virtual_list) != 0U) &&
      self.layouts[i].overflow is Clip &&
      self.text_slot[i] != id.idx {
      let parent : StableId = { idx: i, gen: self.slot_gen[i], }
      if self.rect_within(id, parent) is Some(box) {
        let r = match target {
          Some(c) => { ..c, x: box.x + c.x, y: box.y + c.y, }
          None => box
        }
        let dx = focus_shift(r.x, r.w, self.rects[i].w)
        let dy = focus_shift(r.y, r.h, self.rects[i].h)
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
pub fn Scene::set_focus_hidden(
  self : Scene,
  id : StableId,
  hidden : Bool,
) -> Unit {
  let c = self.ensure_cold()
  if hidden {
    let nodes = c.hidden_focus.unwrap_or_else(() => Map([]))
    nodes[pack_stable_id(id)] = true
    c.hidden_focus = Some(nodes)
  } else if c.hidden_focus is Some(nodes) {
    nodes.remove(pack_stable_id(id))
    if nodes.is_empty() {
      c.hidden_focus = None
    }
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
