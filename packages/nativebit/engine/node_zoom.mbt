///|
/// Zoomed subtrees and where transforms put a node in the window.
///
/// There are two frames to ask. `accepted_map` is what the person sees and points at, frozen with
/// the hit table. `window_rect` is where the transforms written now put a node once its springs
/// have settled, for what is about to be placed or loaded.

///|
/// Draws `id` and all of its subtree `scale` times as large, text included, its top left corner
/// moved by `x` and `y` points: a transform with `zooms_text`, in place of the one the node had.
/// Whether anything changed.
pub fn Scene::set_node_zoom(
  self : Scene,
  id : StableId,
  scale : Double,
  x : Double,
  y : Double,
) -> Bool {
  guard self.is_valid(id) else { return false }
  let s = Float::from_double(sanitize_local_scale_d(scale))
  let style : TransformStyle = {
    translate_x_pt: Float::from_double(sanitize_double(x)),
    translate_y_pt: Float::from_double(sanitize_double(y)),
    scale_x: s,
    scale_y: s,
    pivot_x: 0.0,
    pivot_y: 0.0,
    zooms_text: true,
  }
  if self.cold is Some({ springs: Some(st), .. }) &&
    st.base_xforms.get(pack_stable_id(id)) is Some(old) &&
    old == style.sanitize() {
    return false
  }
  self.set_node_transform(id, style, [])
}

///|
/// Whether `slot` is zoomed. What is around it moves it about, so everything in it can be brought
/// into view, wherever it was laid out.
fn Scene::is_zoomed(self : Scene, slot : Int32) -> Bool {
  self.cold is Some({ springs: Some(st), .. }) &&
  st.base_xforms.get(self.slot_pack(slot)) is Some({ zooms_text: true, .. })
}

///|
/// How the accepted frame mapped the layout points of `id` to the window, every transform around
/// it included.
pub fn Scene::accepted_map(self : Scene, id : StableId) -> Affine2D {
  match self.cold {
    Some({ springs: Some(st), .. }) =>
      st.accepted_maps
      .get(pack_stable_id(id))
      .unwrap_or_else(() => Affine2D::identity())
    _ => Affine2D::identity()
  }
}

///|
/// The window point `(x, y)` in the text of field `id` as the accepted frame drew it: from the
/// text's origin, in the points it was laid out in.
pub fn Scene::accepted_text_point(
  self : Scene,
  id : StableId,
  x : Float,
  y : Float,
) -> (Float, Float)? {
  guard self.accepted_text_origin(id) is Some((ox, oy)) else { return None }
  let zoom = Float::from_double(shape_zoom(self.accepted_map(id).text))
  Some(((x - ox) / zoom, (y - oy) / zoom))
}

///|
/// Where `slot` is drawn once every spring has settled, and what the clips around it leave of
/// the window `vp`.
fn Scene::settled_rect(
  self : Scene,
  slot : Int32,
  vp : @nb.Rect,
) -> (@nb.Rect, @nb.Rect) {
  let xforms = match self.cold {
    Some({ springs: Some(st), .. }) => Some(st.base_xforms)
    _ => None
  }
  self.shown_rect(slot, xforms, vp)
}

///|
fn Scene::shown_rect(
  self : Scene,
  slot : Int32,
  xforms : Map[UInt64, TransformStyle]?,
  vp : @nb.Rect,
) -> (@nb.Rect, @nb.Rect) {
  let (x, y, m, clip) = self.compose_chain_for_slot(slot, xforms, vp)
  let r = self.rects[slot]
  let (x, y, w, h) = m.map_rect_d(x, y, r.w.to_double(), r.h.to_double())
  (
    @nb.Rect::new(
      Float::from_double(x),
      Float::from_double(y),
      Float::from_double(w),
      Float::from_double(h),
    ),
    clip,
  )
}

///|
/// Where `id` is in the window once every spring has settled, clipped or not: `abs_rect` with the
/// transforms around it.
pub fn Scene::window_rect(self : Scene, id : StableId) -> @nb.Rect? {
  guard self.is_valid(id) else { return None }
  Some(self.settled_rect(id.idx, @nb.Rect::zero()).0)
}
