///|
/// The surface `id` shows, `None` when it shows none.
pub fn Scene::node_surface(self : Scene, id : StableId) -> SurfaceSpec? {
  match self.cold {
    Some({ ext: Some(ext), .. }) => ext.surface_specs.get(pack_stable_id(id))
    _ => None
  }
}

///|
/// Whether a window of `viewport_w` by `viewport_h` points shows any of `id`:
/// it is attached, not empty, not fully transparent, and what its transforms
/// make of it is inside its clipping ancestors and the viewport. While a
/// spring moves things, both where it is now and where it goes count.
pub fn Scene::in_view(
  self : Scene,
  id : StableId,
  viewport_w : Float,
  viewport_h : Float,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let mut at = id.idx
  while true {
    guard self.resolved_paints[at].opacity > 0.0 else { return false }
    guard self.parents[at] >= 0 else { break }
    at = self.parents[at]
  }
  guard at == self.root.idx else { return false }
  let vp = @nb.Rect::new(0.0, 0.0, viewport_w, viewport_h)
  let shows = (n : ShownNode) => {
    let r = n.window_rect
    r.w > 0.0 &&
    r.h > 0.0 &&
    r.intersect(n.window_clip) is Some(c) &&
    !c.is_empty()
  }
  shows(self.settled(id.idx, vp)) ||
  (
    self.cold is Some({ springs: Some(st), .. }) &&
    !st.channels.is_empty() &&
    shows(self.shown_in(id.idx, Frame(st.candidate_local_xforms), vp))
  )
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
