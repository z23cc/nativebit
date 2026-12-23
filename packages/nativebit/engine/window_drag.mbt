///|
/// 使用与指针分发相同的已接受快照，避免重试期间拖动区域提前移动。
pub fn Scene::window_drag_rects(
  self : Scene,
  bounds : @nb.Rect,
  marked : (StableId) -> Bool,
  takes_pointer : (StableId) -> Bool,
) -> Array[@nb.Rect] {
  if self.cold is Some(c) && c.has_layer_stack && c.accepted_layers.length() > 1 {
    return []
  }
  let mut rects = []
  for hit in self.accepted_hits {
    if marked(hit.id) &&
      hit.rect.intersect(hit.clip) is Some(r) &&
      r.intersect(bounds) is Some(region) {
      rects.push(region)
    }
  }
  for hit in self.accepted_hits {
    if rects.is_empty() {
      break
    }
    if !hit.has_action &&
      !hit.scrollable &&
      (
        hit.control_flags &
        (
          ctrl_focusable |
          ctrl_text_input |
          ctrl_pointer_barrier |
          ctrl_scroll_only
        )
      ) ==
      0U &&
      !takes_pointer(hit.id) {
      continue
    }
    guard hit.rect.intersect(hit.clip) is Some(cut) else { continue }
    let next = []
    for r in rects {
      guard r.intersect(cut) is Some(hole) else {
        next.push(r)
        continue
      }
      let bottom = hole.y + hole.h
      let right = hole.x + hole.w
      if r.y < hole.y {
        next.push(@nb.Rect::new(r.x, r.y, r.w, hole.y - r.y))
      }
      if bottom < r.y + r.h {
        next.push(@nb.Rect::new(r.x, bottom, r.w, r.y + r.h - bottom))
      }
      if r.x < hole.x {
        next.push(@nb.Rect::new(r.x, hole.y, hole.x - r.x, hole.h))
      }
      if right < r.x + r.w {
        next.push(@nb.Rect::new(right, hole.y, r.x + r.w - right, hole.h))
      }
    }
    rects = next
  }
  rects
}
