///|
/// The surface `id` shows, `None` when it shows none.
pub fn Scene::node_surface(self : Scene, id : StableId) -> SurfaceSpec? {
  match self.cold {
    Some({ ext: Some(ext), .. }) => ext.surface_specs.get(pack_stable_id(id))
    _ => None
  }
}

///|
/// The size in device pixels a picture filling `id` should have, or `None`
/// while the window shows nothing of the node: it is detached, empty, fully
/// transparent, or outside its clipping ancestors or the viewport.
///
/// The size rounds the node's own width and height, so scrolling it by a
/// fraction of a pixel does not change it. Springs may draw a node away from
/// its layout, so while any runs only an empty or transparent node is hidden.
pub fn Scene::picture_px(
  self : Scene,
  id : StableId,
  scale : Float,
  viewport_w : Float,
  viewport_h : Float,
) -> (Int32, Int32)? {
  guard self.is_valid(id) && self.abs_rect(id) is Some(rect) else {
    return None
  }
  let w = (rect.w * scale).round().to_int()
  let h = (rect.h * scale).round().to_int()
  guard w > 0 && h > 0 else { return None }
  let moved = self.cold is Some({ springs: Some(st), .. }) &&
    !st.candidate_local_xforms.is_empty()
  let mut l = rect.x.max(0.0)
  let mut t = rect.y.max(0.0)
  let mut r = (rect.x + rect.w).min(viewport_w)
  let mut b = (rect.y + rect.h).min(viewport_h)
  let mut top = id.idx
  if !(self.resolved_paints[top].opacity > 0.0) {
    return None
  }
  while self.parents[top] >= 0 {
    top = self.parents[top]
    if !(self.resolved_paints[top].opacity > 0.0) {
      return None
    }
    if self.layouts[top].overflow is Clip &&
      self.abs_rect({ idx: top, gen: self.slot_gen[top], }) is Some(c) {
      if c.w <= 0.0 || c.h <= 0.0 {
        return None
      }
      l = l.max(c.x)
      t = t.max(c.y)
      r = r.min(c.x + c.w)
      b = b.min(c.y + c.h)
    }
  }
  guard top == self.root.idx && (moved || (r > l && b > t)) else { return None }
  Some((w, h))
}
