///|
fn takes_window_press(flags : UInt32) -> Bool {
  (flags & (layer_flag_passive | layer_flag_exiting)) == 0U &&
  (flags & (layer_flag_modal | layer_flag_dismiss_outside)) != 0U
}

///|
/// Used for both accepted title-bar regions and pending host placements.
fn takes_window_pointer(
  id : StableId,
  has_action : Bool,
  scrollable : Bool,
  flags : UInt32,
  takes_pointer : (StableId) -> Bool,
) -> Bool {
  let controls = ctrl_focusable |
    ctrl_text_input |
    ctrl_pointer_barrier |
    ctrl_scroll_only
  has_action || scrollable || (flags & controls) != 0U || takes_pointer(id)
}

///|
/// Reads the accepted snapshot that pointer dispatch uses, so that a drag region does not move
/// ahead of what is on screen while a frame is retried.
pub fn[T] Scene::window_regions(
  self : Scene,
  bounds : @nb.Rect,
  caption : @nb.Rect,
  marked : (StableId) -> T?,
  takes_pointer : (StableId) -> Bool,
) -> Array[(T, @nb.Rect)] {
  if self.cold is Some(c) && c.has_layer_stack {
    for layer in c.accepted_layers {
      if takes_window_press(layer.flags) {
        return []
      }
    }
  }
  let mut rects : Array[(T, @nb.Rect)] = []
  for hit in self.accepted_hits {
    let mark = marked(hit.id)
    if mark is None &&
      (
        rects.is_empty() ||
        !takes_window_pointer(
          hit.id,
          hit.has_action,
          hit.scrollable,
          hit.control_flags,
          takes_pointer,
        )
      ) {
      continue
    }
    // Of a turned node this is a box around it: it can take from a region, and not make one.
    let mark = if hit.map.turn is None { mark } else { None }
    guard hit.shown().visible_rect() is Some(visible) &&
      visible.intersect(bounds) is Some(cut) else {
      continue
    }
    let next = []
    for (kind, r) in rects {
      guard r.intersect(cut) is Some(hole) else {
        next.push((kind, r))
        continue
      }
      let bottom = hole.y + hole.h
      let right = hole.x + hole.w
      if r.y < hole.y {
        next.push((kind, @nb.Rect::new(r.x, r.y, r.w, hole.y - r.y)))
      }
      if bottom < r.y + r.h {
        next.push((kind, @nb.Rect::new(r.x, bottom, r.w, r.y + r.h - bottom)))
      }
      if r.x < hole.x {
        next.push((kind, @nb.Rect::new(r.x, hole.y, hole.x - r.x, hole.h)))
      }
      if right < r.x + r.w {
        next.push(
          (kind, @nb.Rect::new(right, hole.y, r.x + r.w - right, hole.h)),
        )
      }
    }
    if mark is Some(kind) {
      if cut.y < caption.h {
        if cut.intersect(caption) is Some(top) {
          next.push((kind, top))
        }
        let rest = cut.y + cut.h - caption.h
        if rest > 0 {
          next.push((kind, @nb.Rect::new(cut.x, caption.h, cut.w, rest)))
        }
      } else {
        next.push((kind, cut))
      }
    }
    rects = next
  }
  rects
}
