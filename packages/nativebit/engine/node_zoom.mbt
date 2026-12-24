///|
/// Zoomed subtrees and where transforms put a node in the window.
///
/// There are two frames to ask, and each answers for a node as a whole. `accepted_node` is what the
/// person sees and points at, and so what a pointer is compared with. `window_rect` is where a node
/// will be once its springs have settled, for what is about to be placed or loaded.

///|
/// A node as one frame shows it.
pub struct ShownNode {
  /// Its box in the window, and what the clips around it leave of the window.
  window_rect : @nb.Rect
  window_clip : @nb.Rect
  /// Its box in the coordinates it was laid out in, and how those became the window's.
  layout_rect : @nb.Rect
  map : Affine2D
}

///|
/// The window point `(x, y)` from the node's top left corner, in the node's own points.
pub fn ShownNode::local_point(
  self : ShownNode,
  x : Float,
  y : Float,
) -> (Float, Float) {
  (
    (x - self.window_rect.x) / Float::from_double(self.map.sx),
    (y - self.window_rect.y) / Float::from_double(self.map.sy),
  )
}

///|
/// The transforms a node's place is worked out with.
priv enum FrameXforms {
  /// None: as laid out.
  Laid
  /// Those a frame was, or is about to be, drawn with.
  Frame(Map[UInt64, TransformStyle])
  /// Those the springs are going to, state deltas included.
  Settled(SpringState)
}

///|
fn Scene::xform_in(
  self : Scene,
  frame : FrameXforms,
  slot : Int32,
) -> TransformStyle? {
  match frame {
    Laid => None
    Frame(xforms) => xforms.get(self.slot_pack(slot))
    Settled(st) =>
      Some(self.effective_logical_xform(st, slot, self.slot_pack(slot)))
  }
}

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
  let s = Float::from_double(sanitize_local_scale_d(scale))
  self.set_node_transform(
    id,
    {
      translate_x_pt: Float::from_double(sanitize_double(x)),
      translate_y_pt: Float::from_double(sanitize_double(y)),
      scale_x: s,
      scale_y: s,
      pivot_x: 0.0,
      pivot_y: 0.0,
      zooms_text: true,
    },
    [],
  )
}

///|
/// Whether `slot` is zoomed. What is around it moves it about, so everything in it can be brought
/// into view, wherever it was laid out.
fn Scene::is_zoomed(self : Scene, slot : Int32) -> Bool {
  self.cold is Some({ springs: Some(st), .. }) &&
  st.base_xforms.get(self.slot_pack(slot)) is Some({ zooms_text: true, .. })
}

///|
/// `id` as the last accepted frame shows it, `None` before there is one. A node that frame clipped
/// away is worked out here from its transforms, so what was laid out or scrolled since counts.
pub fn Scene::accepted_node(self : Scene, id : StableId) -> ShownNode? {
  guard self.is_valid(id) && self.accepted_frame_id != 0U else { return None }
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if e.id == id {
      return Some({
        window_rect: e.rect,
        window_clip: e.clip,
        layout_rect: e.layout_rect,
        map: e.map,
      })
    }
  }
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    self.accepted_viewport_w_pt,
    self.accepted_viewport_h_pt,
  )
  Some(
    match self.cold {
      Some({ springs: Some(st), .. }) =>
        match st.accepted_extra.get(pack_stable_id(id)) {
          Some(n) => n
          None => self.shown_in(id.idx, Frame(st.accepted_local_xforms), vp)
        }
      _ => self.shown_in(id.idx, Laid, vp)
    },
  )
}

///|
/// Where one accepted frame drew the text of a field: its origin in the window and how much larger
/// than laid out.
pub struct ShownText {
  window_x : Float
  window_y : Float
  zoom : Float
}

///|
/// The window point `(x, y)` from the text's origin, in the points it was laid out in.
pub fn ShownText::local_point(
  self : ShownText,
  x : Float,
  y : Float,
) -> (Float, Float) {
  ((x - self.window_x) / self.zoom, (y - self.window_y) / self.zoom)
}

///|
pub fn Scene::accepted_text(self : Scene, id : StableId) -> ShownText? {
  guard self.accepted_text_origin(id) is Some((window_x, window_y)) &&
    self.accepted_node(id) is Some(n) else {
    return None
  }
  let zoom = Float::from_double(shape_zoom(n.map.text))
  Some({ window_x, window_y, zoom, })
}

///|
fn laid_out_rect(x : Double, y : Double, r : LayoutRect) -> @nb.Rect {
  @nb.Rect::new(Float::from_double(x), Float::from_double(y), r.w, r.h)
}

///|
fn Scene::shown_in(
  self : Scene,
  slot : Int32,
  frame : FrameXforms,
  vp : @nb.Rect,
) -> ShownNode {
  let (x, y, map, window_clip) = self.compose_chain_for_slot(slot, frame, vp)
  let r = self.rects[slot]
  let (wx, wy, ww, wh) = map.map_rect_d(x, y, r.w.to_double(), r.h.to_double())
  {
    window_rect: @nb.Rect::new(
      Float::from_double(wx),
      Float::from_double(wy),
      Float::from_double(ww),
      Float::from_double(wh),
    ),
    window_clip,
    layout_rect: laid_out_rect(x, y, r),
    map,
  }
}

///|
/// `slot` once every spring has settled.
fn Scene::settled(self : Scene, slot : Int32, vp : @nb.Rect) -> ShownNode {
  let frame : FrameXforms = match self.cold {
    Some({ springs: Some(st), .. }) => Settled(st)
    _ => Laid
  }
  self.shown_in(slot, frame, vp)
}

///|
/// Where `id` is in the window once every spring has settled, clipped or not: `abs_rect` with the
/// transforms around it.
pub fn Scene::window_rect(self : Scene, id : StableId) -> @nb.Rect? {
  guard self.is_valid(id) else { return None }
  Some(self.settled(id.idx, @nb.Rect::zero()).window_rect)
}

///|
/// How the layout points of `id` map to the window once every spring has settled: `accepted_map` as
/// it will be with what has moved since.
pub fn Scene::window_map(self : Scene, id : StableId) -> Affine2D {
  guard self.is_valid(id) else { return Affine2D::identity() }
  self.settled_map(id.idx, @nb.Rect::zero()).0
}

///|
/// The map of `slot` to the window, and what the clips around it leave of the window `vp`.
fn Scene::settled_map(
  self : Scene,
  slot : Int32,
  vp : @nb.Rect,
) -> (Affine2D, @nb.Rect) {
  let xforms = match self.cold {
    Some({ springs: Some(st), .. }) => Some(st.base_xforms)
    _ => None
  }
  let (_, _, m, clip) = self.compose_chain_for_slot(slot, xforms, vp)
  (m, clip)
}

///|
/// The part of `id` that is drawn in the window once every spring has settled: `window_rect` without
/// what a box around it or an edge of the viewport cuts away, `None` when nothing of it is left.
pub fn Scene::visible_rect(
  self : Scene,
  id : StableId,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> @nb.Rect? {
  guard self.is_valid(id) else { return None }
  let (rect, clip) = self.settled_rect(
    id.idx,
    @nb.Rect::new(0.0, 0.0, viewport_w_pt, viewport_h_pt),
  )
  rect.intersect(clip)
}
