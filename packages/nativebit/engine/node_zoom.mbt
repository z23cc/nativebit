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
  priv id : StableId
  /// Its box, and what the clips in its group leave, before the group is turned: in no group both are
  /// the window's.
  priv rect : @nb.Rect
  priv clip : @nb.Rect
  /// `None` when nothing but these two can cut it.
  priv finer : FrameRounds?
  /// Its box in the coordinates it was laid out in, and how those became the window's.
  layout_rect : @nb.Rect
  map : NodeMap
}

///|
/// A box of the window where it was laid out.
fn ShownNode::upright(rect : @nb.Rect, clip : @nb.Rect) -> ShownNode {
  {
    id: StableId::invalid(),
    rect,
    clip,
    finer: None,
    layout_rect: rect,
    map: upright,
  }
}

///|
fn AcceptedHitEntry::shown(self : AcceptedHitEntry) -> ShownNode {
  let { id, rect, clip, finer, layout_rect, map, .. } = self
  { id, rect, clip, finer, layout_rect, map, }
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
/// Whether the clips around the node leave any of it.
fn AcceptedHitEntry::is_shown(self : AcceptedHitEntry) -> Bool {
  match self.finer {
    None => self.rect.intersect(self.clip) is Some(_)
    Some(finer) => (finer.shows)(self)
  }
}

///|
/// Whether the node is at the window point. Every hit, pick and capture asks here. An edge belongs to
/// one of two nodes beside each other only where neither is turned yet, so nothing may ask the boxes
/// that `window_rect` and `visible_rect` put around a turned node.
pub fn ShownNode::contains(self : ShownNode, x : Float, y : Float) -> Bool {
  match self.finer {
    None => point_in_rect(x, y, self.clip) && point_in_rect(x, y, self.rect)
    Some(finer) =>
      finer.let_through(self.id, self.rect, self.clip, self.map.turn, x, y)
  }
}

///|
/// `ShownNode::contains`, without a node to make for each one of a scan.
fn AcceptedHitEntry::contains(
  self : AcceptedHitEntry,
  x : Float,
  y : Float,
  press~ : Bool = false,
) -> Bool {
  let self = if press && self.press is Some(insets) {
    (insets.expand)(self)
  } else {
    self
  }
  match self.finer {
    None => point_in_rect(x, y, self.clip) && point_in_rect(x, y, self.rect)
    Some(finer) => self.contains_finer(finer, x, y)
  }
}

///|
/// Out of line, or a scan over nodes that nothing cuts pays for it too. Most of those that are cut are
/// missed by their upright boxes already.
#inline(never)
fn AcceptedHitEntry::contains_finer(
  self : AcceptedHitEntry,
  finer : FrameRounds,
  x : Float,
  y : Float,
) -> Bool {
  (
    self.map.turn is Some(_) ||
    (point_in_rect(x, y, self.clip) && point_in_rect(x, y, self.rect))
  ) &&
  (finer.hit)(finer, self, x, y)
}

///|
/// The round clips of one frame. They bring along the function that asks them, and that knows turns
/// too, so that a Web module without the two need not carry it.
priv struct FrameRounds {
  mut paths : Map[UInt64, (Float, Float) -> Bool]?
  inside : ((Float, Float) -> Bool)?
  /// Nine numbers each, ending in corner smoothing.
  shapes : Array[Float]
  /// Which of them cut a node in its group: the first one times 16, plus how many.
  of : Map[UInt64, UInt32]
  /// What a node with one leaves of the clip around it.
  inner : Map[UInt64, @nb.Rect]
  hit : (FrameRounds, AcceptedHitEntry, Float, Float) -> Bool
  /// `AcceptedHitEntry::is_shown`.
  shows : (AcceptedHitEntry) -> Bool
  unmap : (NodeMap, Float, Float) -> (Float, Float)
}

///|
/// Whether the frame cut no node round.
fn FrameRounds::is_none(self : FrameRounds) -> Bool {
  self.of.is_empty() && self.inner.is_empty() && self.paths is None
}

///|
fn FrameRounds::new() -> FrameRounds {
  {
    paths: None,
    inside: None,
    unmap: NodeMap::unmap_point,
    shapes: [],
    of: Map([]),
    inner: Map([]),
    hit: (finer, e, x, y) => {
      finer.let_through(e.id, e.rect, e.clip, e.map.turn, x, y)
    },
    shows: e => {
      e.rect.intersect(e.clip) is Some(r) &&
      e.map.turn.map_or(true, t => t.shows(r))
    },
  }
}

///|
/// For what is turned in a frame without any.
let no_rounds : FrameRounds? = Some(FrameRounds::new())

///|
impl Eq for FrameRounds with fn equal(a, b) {
  physical_equal(a, b) ||
  (a.paths is None && b.paths is None && a.of == b.of && a.shapes == b.shapes)
}

///|
impl Debug for FrameRounds with fn to_repr(self) {
  Debug::to_repr(self.shapes)
}

///|
fn FrameRounds::let_through(
  self : FrameRounds,
  id : StableId,
  rect : @nb.Rect,
  clip : @nb.Rect,
  turn : Turn?,
  x : Float,
  y : Float,
) -> Bool {
  if self.inside is Some(check) && !check(x, y) {
    return false
  }
  let (x, y) = match turn {
    Some(t) => {
      let (x, y) = (x.to_double(), y.to_double())
      guard t.is_open_at(x, y) else { return false }
      let (x, y) = t.flat_point(x, y)
      (Float::from_double(x), Float::from_double(y))
    }
    None => (x, y)
  }
  point_in_rect(x, y, clip) &&
  point_in_rect(x, y, rect) &&
  (match self.of.get(pack_stable_id(id)) {
    Some(at) =>
      point_in_rclip_floats(
        self.shapes,
        (at >> 4).reinterpret_as_int(),
        (at & 15U).reinterpret_as_int(),
        x,
        y,
      )
    None => true
  })
}

///|
/// Its box where the group that `level` is of starts from. That group has to be around the node.
pub fn ShownNode::rect_in(self : ShownNode, level : NodeMap) -> @nb.Rect {
  self.map.rect_to(level, self.rect)
}

///|
/// What the clips around the node leave, where `group` starts from. What `group` is of has to be
/// around the node.
pub fn ShownNode::clip_in(self : ShownNode, group : NodeMap) -> @nb.Rect {
  self.map.rect_to(group, self.clip)
}

///|
/// The window point `(x, y)` from the node's top left corner, in the node's own points.
pub fn ShownNode::local_point(
  self : ShownNode,
  x : Float,
  y : Float,
) -> (Float, Float) {
  let (x, y) = self.map.group().unmap_point(x, y)
  let { x, y, .. } = self.local_rect(@nb.Rect::new(x, y, 0.0, 0.0))
  (x, y)
}

///|
/// A box where the group of the node starts from, seen from the top left corner of the node and in its
/// own points.
pub fn ShownNode::local_rect(self : ShownNode, r : @nb.Rect) -> @nb.Rect {
  let sx = Float::from_double(self.map.flat.sx)
  let sy = Float::from_double(self.map.flat.sy)
  @nb.Rect::new(
    (r.x - self.rect.x) / sx,
    (r.y - self.rect.y) / sy,
    r.w / sx,
    r.h / sy,
  )
}

///|
/// The way back from `local_rect`.
pub fn ShownNode::group_rect(self : ShownNode, r : @nb.Rect) -> @nb.Rect {
  let sx = Float::from_double(self.map.flat.sx)
  let sy = Float::from_double(self.map.flat.sy)
  @nb.Rect::new(
    self.rect.x + r.x * sx,
    self.rect.y + r.y * sy,
    r.w * sx,
    r.h * sy,
  )
}

///|
/// The window point where the node shows `(x, y)`, counted from its top left corner.
pub fn ShownNode::window_point(
  self : ShownNode,
  x : Float,
  y : Float,
) -> (Float, Float) {
  let { x, y, .. } = self.group_rect(@nb.Rect::new(x, y, 0.0, 0.0))
  self.map.group().map_point(x, y)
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
  let (w, h) = (self.accepted_viewport_w_pt, self.accepted_viewport_h_pt)
  let vp = @nb.Rect::new(0.0, 0.0, w, h)
  Some(self.kept_node(id).unwrap_or_else(() => self.shown_accepted(id, vp)))
}

///|
/// `id` where the last accepted frame itself kept it.
fn Scene::kept_node(self : Scene, id : StableId) -> ShownNode? {
  if self.accepted_hit(id) is Some((_, e)) {
    return Some(e.shown())
  }
  guard self.cold is Some({ springs: Some(st), .. }) else { return None }
  st.accepted_extra.get(pack_stable_id(id))
}

///|
/// `id` in the last accepted frame, worked out from what that frame kept.
fn Scene::shown_accepted(
  self : Scene,
  id : StableId,
  vp : @nb.Rect,
) -> ShownNode {
  let shown = self.shown_in(id.idx, self.accepted_xforms(), vp)
  let rounds = self.accepted_rounds()
  if rounds is None {
    shown
  } else {
    { ..shown, finer: rounds, }
  }
}

///|
/// The box in the window of a node that the last accepted frame has no hit entry of: a clip cut it
/// away, or its layer takes no input.
fn Scene::unlisted_rect(
  self : Scene,
  id : StableId,
  visible_bounds~ : Bool = false,
) -> @nb.Rect {
  let n = if self.cold is Some({ springs: Some(st), .. }) &&
    st.accepted_extra.get(pack_stable_id(id)) is Some(n) {
    n
  } else {
    let vp = @nb.Rect::new(
      0,
      0,
      self.accepted_viewport_w_pt,
      self.accepted_viewport_h_pt,
    )
    self.shown_accepted(id, vp)
  }
  if visible_bounds {
    n.visible_rect().unwrap_or(@nb.Rect::zero())
  } else {
    n.window_rect()
  }
}

///|
/// Where the last accepted frame drew the text of a field: a map from the points of the text, which
/// begin where its first line does. A selection can leave the field, so ask for the id it began in.
pub fn Scene::accepted_text(self : Scene, id : StableId) -> NodeMap? {
  self.accepted_hit(id).bind(e => e.1.text)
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
    id: { idx: slot, gen: self.slot_gen[slot], },
    rect,
    clip,
    finer: if turn is None {
      None
    } else {
      no_rounds
    },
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
/// The box of `id` from the top left corner of `around`, a node around it, in the points of `around`:
/// what a scroller has to move by. It is where both were laid out. Only when a node between the two
/// is turned it is the box that shows it, once every spring has settled.
pub fn Scene::rect_within(
  self : Scene,
  id : StableId,
  around : StableId,
) -> @nb.Rect? {
  guard self.is_valid(id) && self.is_valid(around) else { return None }
  let n = self.settled(id.idx, @nb.Rect::zero())
  let at = self.settled(around.idx, @nb.Rect::zero())
  if n.map.same_group(at.map) {
    let (r, o) = (n.layout_rect, at.layout_rect)
    Some({ ..r, x: r.x - o.x, y: r.y - o.y, })
  } else {
    Some(at.local_rect(n.rect_in(at.map)))
  }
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

///|
/// Fraction of the settled window rectangle inside its ancestor clips.
/// The margin changes only the selected boundary, never a clip below it.
pub fn Scene::visible_fraction(
  self : Scene,
  id : StableId,
  viewport : @nb.Rect,
  ancestor : StableId?,
  margin : Float,
) -> Float {
  guard self.is_valid(id) &&
    margin.is_finite() &&
    self.window_rect(id) is Some(r) &&
    !r.is_empty() else {
    return 0
  }
  let mut visible = r
  let mut found = false
  let mut slot = self.parents[id.idx]
  while slot >= 0 {
    let parent : StableId = { idx: slot, gen: self.slot_gen[slot], }
    let clip = self.layouts[slot].overflow is Clip
    let selected = match ancestor {
      Some(a) => a == parent
      None => !found && clip && self.scroll_limits(parent) != (0.0, 0.0)
    }
    if clip || selected {
      let b = self.window_rect(parent).unwrap()
      let m = if selected { margin } else { 0 }
      let bounds = @nb.Rect::new(b.x - m, b.y - m, b.w + 2 * m, b.h + 2 * m)
      guard visible.intersect(bounds) is Some(v) else { return 0 }
      visible = v
      found = found || selected
    }
    slot = self.parents[slot]
  }
  guard found || ancestor is None else { return 0 }
  let m = if found { 0.0F } else { margin }
  let win = @nb.Rect::new(-m, -m, viewport.w + 2 * m, viewport.h + 2 * m)
  guard visible.intersect(win) is Some(v) else { return 0 }
  (v.w / r.w * (v.h / r.h)).clamp(min=0, max=1)
}

///|
/// Geometry paired with the encoded packet, before the host accepts it.
pub fn Scene::submission_node(
  self : Scene,
  id : StableId,
  w : Float,
  h : Float,
) -> ShownNode? {
  guard self.is_valid(id) else { return None }
  Some(self.shown_in(id.idx, self.next_xforms(), @nb.Rect::new(0, 0, w, h)))
}
