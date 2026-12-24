///|
/// Zoomed subtrees and where transforms put a node in the window.
///
/// There are two frames to ask, and each answers for a node as a whole. `accepted_node` is what the
/// person sees and points at, and so what a pointer is compared with. `Scene::window_rect` is where a
/// node will be once its springs have settled, for what is about to be placed or loaded.

///|
/// A node as one frame shows it.
#derive(Eq, Debug)
pub struct ShownNode {
  /// Its box, and what the clips in its group leave, before the group is turned: in no group both are
  /// the window's.
  priv rect : @nb.Rect
  priv clip : @nb.Rect
  /// `None` when nothing but these two cuts it.
  priv finer : FinerHit?
  /// Its box in the coordinates it was laid out in, and how those became the window's.
  layout_rect : @nb.Rect
  map : NodeMap
}

///|
/// A box of the window where it was laid out.
fn ShownNode::upright(rect : @nb.Rect, clip : @nb.Rect) -> ShownNode {
  { rect, clip, finer: None, layout_rect: rect, map: upright, }
}

///|
/// Its box in the window, the upright one around it when it is turned.
pub fn ShownNode::window_rect(self : ShownNode) -> @nb.Rect {
  match self.map.turn {
    Some(t) => t.window_box(self.rect)
    None => self.rect
  }
}

///|
/// Whether the clips in its group leave any of the node.
fn ShownNode::is_shown(self : ShownNode) -> Bool {
  self.rect.intersect(self.clip) is Some(r) && r.w > 0.0 && r.h > 0.0
}

///|
/// Whether the node is at the window point. Every hit, pick and capture asks here. An edge belongs to
/// one of two nodes beside each other only where neither is turned yet, so nothing may ask the boxes
/// that `window_rect` and `visible_rect` put around a turned node.
pub fn ShownNode::contains(self : ShownNode, x : Float, y : Float) -> Bool {
  if self.finer is Some(finer) {
    return (finer.hit)(self, finer, x, y)
  }
  point_in_rect(x, y, self.clip) && point_in_rect(x, y, self.rect)
}

///|
/// What is asked of a node that round clips cut or that is turned. It brings the function along, so
/// that a Web module without the two need not carry it.
priv struct FinerHit {
  /// The round clips of the frame, eight numbers each, and which of them cut the node in its group:
  /// the first one times 16, plus how many.
  rounds : Array[Float]
  round_at : UInt32
  hit : (ShownNode, FinerHit, Float, Float) -> Bool
}

///|
impl Eq for FinerHit with fn equal(a, b) {
  a.round_at == b.round_at && a.rounds == b.rounds
}

///|
impl Debug for FinerHit with fn to_repr(self) {
  Debug::to_repr((self.rounds, self.round_at))
}

///|
fn FinerHit::of(rounds : (Array[Float], UInt32)?, turn : Turn?) -> FinerHit? {
  match (rounds, turn) {
    (None, None) => None
    (None, _) => Some({ rounds: [], round_at: 0, hit: finer_hit, })
    (Some((rounds, round_at)), _) => Some({ rounds, round_at, hit: finer_hit, })
  }
}

///|
let finer_hit : (ShownNode, FinerHit, Float, Float) -> Bool = (n, finer, x, y) => {
  let (x, y) = match n.map.turn {
    Some(t) => {
      let (x, y) = (x.to_double(), y.to_double())
      guard t.is_open_at(x, y) else { return false }
      let (x, y) = t.flat_point(x, y)
      (Float::from_double(x), Float::from_double(y))
    }
    None => (x, y)
  }
  point_in_rect(x, y, n.clip) &&
  point_in_rect(x, y, n.rect) &&
  point_in_rclip_floats(
    finer.rounds,
    (finer.round_at >> 4).reinterpret_as_int(),
    (finer.round_at & 15U).reinterpret_as_int(),
    x,
    y,
  )
}

///|
/// Its box where the group that `level` is of starts from. That group has to be around the node.
pub fn ShownNode::rect_in(self : ShownNode, level : NodeMap) -> @nb.Rect {
  self.map.within(level).map_rect(self.layout_rect)
}

///|
/// What the clips around the node leave, where `group` starts from. What `group` is of has to be
/// around the node.
pub fn ShownNode::clip_in(self : ShownNode, group : NodeMap) -> @nb.Rect {
  self.map.group().within(group).map_rect(self.clip)
}

///|
/// The window point `(x, y)` from the node's top left corner, in the node's own points.
pub fn ShownNode::local_point(
  self : ShownNode,
  x : Float,
  y : Float,
) -> (Float, Float) {
  let (x, y) = self.map.unmap_point(x, y)
  (x - self.layout_rect.x, y - self.layout_rect.y)
}

///|
/// The window point where the node shows `(x, y)`, counted from its top left corner.
pub fn ShownNode::window_point(
  self : ShownNode,
  x : Float,
  y : Float,
) -> (Float, Float) {
  self.map.map_point(self.layout_rect.x + x, self.layout_rect.y + y)
}

///|
/// The part of its box that no box around it and no edge of the window cuts away, `None` when
/// nothing of it is left. Of a turned node it is the upright box around that part.
pub fn ShownNode::visible_rect(self : ShownNode) -> @nb.Rect? {
  guard self.rect.intersect(self.clip) is Some(r) else { return None }
  match self.map.turn {
    Some(t) => t.window_box(r).intersect(window_clip(t.outer, t.around))
    None => Some(r)
  }
}

///|
/// The transforms a node's place is worked out with.
priv enum FrameXforms {
  /// None: as laid out.
  Laid
  /// Those a frame was, or is about to be, drawn with.
  Frame(Map[UInt64, TransformStyle], FrameTurns)
  /// Those the springs are going to, state deltas included.
  Settled(SpringState, FrameTurns)
}

///|
/// Those of the last accepted frame.
fn Scene::accepted_xforms(self : Scene) -> FrameXforms {
  match self.cold {
    Some({ springs: Some(st), accepted_turns, .. }) =>
      Frame(st.accepted_local_xforms, accepted_turns)
    _ => Laid
  }
}

///|
/// Those of the frame encoded last or next.
fn Scene::next_xforms(self : Scene) -> FrameXforms {
  match self.cold {
    Some({ springs: Some(st), turns, .. }) =>
      Frame(st.candidate_local_xforms, turns)
    _ => Laid
  }
}

///|
fn Scene::xform_in(
  self : Scene,
  frame : FrameXforms,
  slot : Int32,
) -> TransformStyle? {
  match frame {
    Laid => None
    Frame(xforms, _) => xforms.get(self.slot_pack(slot))
    Settled(st, _) =>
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
      ..TransformStyle::default(),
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
      return Some(e.at)
    }
  }
  if self.cold is Some({ springs: Some(st), .. }) &&
    st.accepted_extra.get(pack_stable_id(id)) is Some(n) {
    return Some(n)
  }
  let vp = @nb.Rect::new(
    0.0,
    0.0,
    self.accepted_viewport_w_pt,
    self.accepted_viewport_h_pt,
  )
  Some(self.shown_accepted(id, vp))
}

///|
/// `id` in the last accepted frame, worked out from what that frame kept.
fn Scene::shown_accepted(
  self : Scene,
  id : StableId,
  vp : @nb.Rect,
) -> ShownNode {
  let shown = self.shown_in(id.idx, self.accepted_xforms(), vp)
  { ..shown, finer: FinerHit::of(self.accepted_rounds(id), shown.map.turn), }
}

///|
/// Where the last accepted frame drew the text of a field: a map from the points of the text, which
/// begin where its first line does. A selection can leave the field, so ask for the id it began in.
pub fn Scene::accepted_text(self : Scene, id : StableId) -> NodeMap? {
  for i = self.accepted_hits.length() - 1; i >= 0; i = i - 1 {
    let e = self.accepted_hits[i]
    if e.id == id && e.text is Some(_) {
      return e.text
    }
  }
  None
}

///|
/// How `frame` shows the text of `slot`: a map from the points of the text, and the clip around the
/// node, both in the group it is in.
fn Scene::text_in(
  self : Scene,
  slot : Int32,
  frame : FrameXforms,
  vp : @nb.Rect,
) -> (NodeMap, @nb.Rect) {
  let (x, y, m, clip, turn) = self.compose_chain_for_slot(slot, frame, vp)
  let (x, y) = self.text_start_d(slot, x, y)
  let (tx, ty) = m.map_point(x, y)
  let zoom = shape_zoom(m.text)
  ({ flat: { tx, ty, sx: zoom, sy: zoom, text: m.text, }, turn, }, clip)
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
  let (x, y, flat, clip, turn) = self.compose_chain_for_slot(slot, frame, vp)
  let r = self.rects[slot]
  let (fx, fy, fw, fh) = flat.map_rect_d(x, y, r.w.to_double(), r.h.to_double())
  let rect = @nb.Rect::new(
    Float::from_double(fx),
    Float::from_double(fy),
    Float::from_double(fw),
    Float::from_double(fh),
  )
  {
    rect,
    clip,
    finer: FinerHit::of(None, turn),
    layout_rect: laid_out_rect(x, y, r),
    map: { flat, turn, },
  }
}

///|
/// `slot` once every spring has settled.
fn Scene::settled(self : Scene, slot : Int32, vp : @nb.Rect) -> ShownNode {
  let frame : FrameXforms = match self.cold {
    Some({ springs: Some(st), turns, .. }) => Settled(st, turns)
    _ => Laid
  }
  self.shown_in(slot, frame, vp)
}

///|
/// The box of `id` from the top left corner of `around`, a node around it, in the points of `around`,
/// once every spring has settled. Turns between the two make it larger, and those further out do not
/// count: this is what a scroller has to move by.
pub fn Scene::rect_within(
  self : Scene,
  id : StableId,
  around : StableId,
) -> @nb.Rect? {
  guard self.is_valid(id) && self.is_valid(around) else { return None }
  let n = self.settled(id.idx, @nb.Rect::zero())
  let at = self.settled(around.idx, @nb.Rect::zero())
  let r = at.map.unmap_from(n.map, n.layout_rect)
  Some({ ..r, x: r.x - at.layout_rect.x, y: r.y - at.layout_rect.y, })
}

///|
/// Where `id` is in the window once every spring has settled, clipped or not: `abs_rect` with the
/// transforms around it.
pub fn Scene::window_rect(self : Scene, id : StableId) -> @nb.Rect? {
  guard self.is_valid(id) else { return None }
  Some(self.settled(id.idx, @nb.Rect::zero()).window_rect())
}

///|
/// `id` once every spring has settled: `accepted_node` as it will be with what has moved since.
pub fn Scene::settled_node(
  self : Scene,
  id : StableId,
  viewport_w_pt : Float,
  viewport_h_pt : Float,
) -> ShownNode? {
  guard self.is_valid(id) else { return None }
  let vp = @nb.Rect::new(0.0, 0.0, viewport_w_pt, viewport_h_pt)
  Some(self.settled(id.idx, vp))
}
