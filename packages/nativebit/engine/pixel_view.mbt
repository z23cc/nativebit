///|
/// The surface `id` shows, `None` when it shows none.
pub fn Scene::node_surface(self : Scene, id : StableId) -> SurfaceSpec? {
  match self.cold {
    Some({ ext: Some(ext), .. }) => ext.surface_specs.get(pack_stable_id(id))
    _ => None
  }
}

///|
/// Whether the node at `idx` is drawn away from its layout rectangle.
fn Scene::is_moved(self : Scene, idx : Int32) -> Bool {
  guard self.cold is Some({ springs: Some(st), .. }) else { return false }
  let pk = pack_stable_id({ idx, gen: self.slot_gen[idx], })
  st.base_xforms.contains(pk) ||
  st.xform_deltas.contains(pk) ||
  st.candidate_local_xforms.contains(pk)
}

///|
/// Whether a window of `viewport_w` by `viewport_h` points shows any of `id`:
/// it is attached, not empty, not fully transparent, and inside its clipping
/// ancestors and the viewport.
///
/// A transform draws a node away from its layout, together with everything
/// under it. From the first transformed node up, the layout no longer says what
/// is clipped, so only the clips below it count.
pub fn Scene::in_view(
  self : Scene,
  id : StableId,
  viewport_w : Float,
  viewport_h : Float,
) -> Bool {
  guard self.is_valid(id) && self.abs_rect(id) is Some(rect) else {
    return false
  }
  let mut l = rect.x
  let mut t = rect.y
  let mut r = rect.x + rect.w
  let mut b = rect.y + rect.h
  let mut at = id.idx
  let mut moved = false
  while true {
    guard self.resolved_paints[at].opacity > 0.0 else { return false }
    if !moved &&
      at != id.idx &&
      self.layouts[at].overflow is Clip &&
      self.abs_rect({ idx: at, gen: self.slot_gen[at], }) is Some(c) {
      l = l.max(c.x)
      t = t.max(c.y)
      r = r.min(c.x + c.w)
      b = b.min(c.y + c.h)
    }
    guard r > l && b > t else { return false }
    moved = moved || self.is_moved(at)
    guard self.parents[at] >= 0 else { break }
    at = self.parents[at]
  }
  at == self.root.idx &&
  (moved || (r > 0.0 && b > 0.0 && l < viewport_w && t < viewport_h))
}

///|
/// The size in device pixels a picture filling `id` should have, or `None`
/// while the window shows nothing of the node (`in_view`).
///
/// The size rounds the node's own width and height, so scrolling it by a
/// fraction of a pixel does not change it.
pub fn Scene::picture_px(
  self : Scene,
  id : StableId,
  scale : Float,
  viewport_w : Float,
  viewport_h : Float,
) -> (Int32, Int32)? {
  guard self.in_view(id, viewport_w, viewport_h) &&
    self.abs_rect(id) is Some(rect) else {
    return None
  }
  let w = (rect.w * scale).round().to_int()
  let h = (rect.h * scale).round().to_int()
  if w > 0 && h > 0 {
    Some((w, h))
  } else {
    None
  }
}
