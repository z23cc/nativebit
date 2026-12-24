///|
#derive(Eq, Debug)
pub(all) enum HostTransform {
  Uniform
  NonUniformScale
  NonAxisAligned
}

///|
/// Linear part of a transform.
pub fn host_transform(
  sx : Double,
  sy : Double,
  xy : Double,
  yx : Double,
) -> HostTransform {
  if xy != 0.0 || yx != 0.0 {
    NonAxisAligned
  } else if sx != sy || sx <= 0.0 {
    NonUniformScale
  } else {
    Uniform
  }
}

///|
pub struct HostRegion {
  scissor : @nb.Rect
  rounds : ReadOnlyArray[(@nb.Rect, @nb.Corners)]
}

///|
/// Device pixels in packet space. Subtract later interactive shapes in paint order.
pub struct HostBox {
  node : StableId
  command : Int32
  bounds : @nb.Rect
  scissor : @nb.Rect
  opacity : Float
  zoom : Float
  transform : HostTransform
  rounds : ReadOnlyArray[(@nb.Rect, @nb.Corners)]
  subtract : ReadOnlyArray[HostRegion]
  /// Disable native hover, presses and wheel while a higher layer owns input.
  inert : Bool
  clip_missing : Bool
}

///|
fn admits_host(
  scissor : @nb.Rect,
  rounds : ReadOnlyArray[(@nb.Rect, @nb.Corners)],
  x : Float,
  y : Float,
) -> Bool {
  x >= scissor.x &&
  x < scissor.x + scissor.w &&
  y >= scissor.y &&
  y < scissor.y + scissor.h &&
  rounds
  .iter()
  .all(shape => {
    let (b, r) = shape
    point_in_rounded_rect(x, y, b.x, b.y, b.w, b.h, r.tl, r.tr, r.br, r.bl)
  })
}

///|
pub fn HostBox::contains(self : HostBox, x : Float, y : Float) -> Bool {
  !self.inert &&
  admits_host(self.scissor, self.rounds, x, y) &&
  !self.subtract.any(r => admits_host(r.scissor, r.rounds, x, y))
}

///|
/// Specialization keeps the original sidecar argument for ordinary windows.
priv trait HostPass {
  fn sidecar(Self) -> SidecarEncoder
  fn trailing(Self, Int32) -> Array[Int32]? = _
  fn projections(Self) -> Map[Int32, Projection]? = _
  fn capture(Self) -> HostCapture?
  /// Whether a view encoded so far shows in what `blur` reads.
  fn has_view_in(Self, blur : BackdropBlur) -> Bool
}

///|
#inline
impl HostPass with fn trailing(_, _) {
  None
}

///|
#inline
impl HostPass with fn projections(_) {
  None
}

///|
#inline
impl HostPass for SidecarEncoder with fn sidecar(self) {
  self
}

///|
#inline
impl HostPass for SidecarEncoder with fn capture(_) {
  None
}

///|
#inline
impl HostPass for SidecarEncoder with fn has_view_in(_, _) {
  false
}

///|
priv struct HostEncoder {
  sidecar : SidecarEncoder
  capture : HostCapture
}

///|
impl HostPass for HostEncoder with fn sidecar(self) {
  self.sidecar
}

///|
impl HostPass for HostEncoder with fn capture(self) {
  Some(self.capture)
}

///|
impl HostPass for HostEncoder with fn has_view_in(self, blur) {
  let source = @nb.Rect::new(
    Float::from_int(blur.x),
    Float::from_int(blur.y),
    Float::from_int(blur.w),
    Float::from_int(blur.h),
  )
  self.capture.boxes.any(pair => pair.0.scissor.intersect(source) is Some(_))
}

///|
priv struct HostCapture {
  nodes : Map[UInt64, StableId]
  boxes : Array[(HostBox, Int32)]
  blockers : Array[HostRegion]
  takes_pointer : (StableId) -> Bool
}

///|
/// A host view cannot turn, nor have a hole that is: in a group both are upright boxes around.
fn host_bounds(turn : Turn?, box : @nb.Rect, scale : Float) -> @nb.Rect {
  guard turn is Some(t) else { return box }
  let s = scale.to_double()
  turned_box(box, (x, y) => {
    let (x, y) = t.window_point(x / s, y / s)
    (x * s, y * s)
  })
}

///|
fn host_region(
  pk : UInt64,
  turn : Turn?,
  clip : PixelClip,
  bounds : @nb.Rect,
  scale : Float,
  ext : SceneExtState,
) -> HostRegion? {
  let clip = if turn is None {
    clip
  } else {
    let s = scale.to_double()
    pixels_around(window_clip(turn, clip.points(s)), s)
  }
  guard host_bounds(turn, bounds, scale).intersect(clip.points(1.0))
    is Some(scissor) else {
    return None
  }
  let rounds = []
  if turn is None && ext.candidate_rounds.of.get(pk) is Some(bits) {
    let a = ext.candidate_rounds.shapes
    for j in 0..<(bits & 15U).reinterpret_as_int() {
      let i = ((bits >> 4).reinterpret_as_int() + j) * RoundStride
      rounds.push(
        (
          @nb.Rect::new(
            a[i] * scale,
            a[i + 1] * scale,
            a[i + 2] * scale,
            a[i + 3] * scale,
          ),
          @nb.Corners::{
            tl: a[i + 4] * scale,
            tr: a[i + 5] * scale,
            br: a[i + 6] * scale,
            bl: a[i + 7] * scale,
          },
        ),
      )
    }
  }
  Some({ scissor, rounds: ReadOnlyArray::from_array(rounds), })
}

///|
fn HostCapture::block(
  self : HostCapture,
  scene : Scene,
  slot : Int32,
  pk : UInt64,
  turn : Turn?,
  clip : PixelClip,
  x : Int64,
  y : Int64,
  w : Int64,
  h : Int64,
  scale : Float,
  ext : SceneExtState,
) -> Unit {
  guard !self.boxes.is_empty() && !self.nodes.contains(pk) else { return }
  let (dx, dy) = scene.max_scroll_d(slot)
  let scrollable = scene.layouts[slot].overflow is Clip &&
    (dx > 0.0 || dy > 0.0)
  guard (scene.control_flags[slot] & ctrl_disabled) != 0U ||
    takes_window_pointer(
      { idx: slot, gen: scene.slot_gen[slot], },
      scene.action_slot[slot] >= 0,
      scrollable,
      scene.control_flags[slot],
      self.takes_pointer,
    ) else {
    return
  }
  let rect = @nb.Rect::new(
    Float::from_double(x.to_double()),
    Float::from_double(y.to_double()),
    Float::from_double(w.to_double()),
    Float::from_double(h.to_double()),
  )
  if host_region(pk, turn, clip, rect, scale, ext) is Some(r) {
    self.blockers.push(r)
  }
}

///|
fn Scene::host_clip_missing(
  self : Scene,
  node : StableId,
  st : SpringState?,
) -> Bool {
  let mut slot = node.idx
  while slot >= 0 {
    if (self.control_flags[slot] & ctrl_clip_rounded) != 0U &&
      (slot == node.idx || self.layouts[slot].overflow is Clip) {
      let r = self.candidate_paint_for(st, slot).radius
      if r.tl > 0 || r.tr > 0 || r.br > 0 || r.bl > 0 {
        return true
      }
    }
    slot = self.parents[slot]
  }
  false
}

///|
/// An outside press belongs to the dismissing layer even outside its painted box.
fn Scene::host_inert(self : Scene, node : StableId) -> Bool {
  guard self.cold is Some(c) && c.has_layer_stack else { return false }
  let owner = self.layer_index_of(node)
  guard owner >= 0 &&
    (c.layers[owner].flags & (layer_flag_passive | layer_flag_exiting)) == 0U else {
    return true
  }
  for i in (owner + 1)..<c.layers.length() {
    if takes_window_press(c.layers[i].flags) {
      return true
    }
  }
  false
}

///|
fn HostCapture::emit(
  self : HostCapture,
  scene : Scene,
  pk : UInt64,
  quad : NbQuad,
  turn : Turn?,
  clip : PixelClip,
  opacity : Float,
  m : Affine2D,
  scale : Float,
  ext : SceneExtState,
  enc : PacketEncoder,
  st : SpringState?,
) -> Bool {
  guard self.nodes.get(pk) is Some(node) else { return false }
  let command = enc.push_surface_quad(quad, opacity)
  let bounds = @nb.Rect::new(quad.x, quad.y, quad.w, quad.h)
  guard command >= 0 &&
    host_region(pk, turn, clip, bounds, scale, ext) is Some(r) else {
    return true
  }
  let box : HostBox = {
    node,
    command,
    bounds: host_bounds(turn, bounds, scale),
    scissor: r.scissor,
    opacity,
    zoom: Float::from_double(m.sx),
    transform: if turn is None {
      host_transform(m.sx, m.sy, 0.0, 0.0)
    } else {
      NonAxisAligned
    },
    rounds: r.rounds,
    subtract: ReadOnlyArray::from_array([]),
    inert: scene.host_inert(node),
    clip_missing: (ext.candidate_caps_used & host_cap_rounded_clip) == 0U &&
    scene.host_clip_missing(node, st),
  }
  self.boxes.push((box, self.blockers.length()))
  true
}

///|
/// Each isolated command paints a placeholder unless the host replaces it with a hole.
pub fn Scene::encode_host_views(
  self : Scene,
  w : Float,
  h : Float,
  scale : Float,
  clear : @nb.Color,
  caps : UInt32,
  nodes : Array[StableId],
  takes_pointer : (StableId) -> Bool,
  surface_revs~ : Map[UInt64, UInt64] = Map([]),
) -> (FixedArray[Byte], FixedArray[Byte], UInt32, Array[HostBox]) raise PacketError {
  let capture : HostCapture = {
    nodes: Map([]),
    boxes: [],
    blockers: [],
    takes_pointer,
  }
  for node in nodes {
    capture.nodes[pack_stable_id(node)] = node
  }
  let (base, sidecar, required) = self.encode_pass(
    w,
    h,
    scale,
    clear,
    caps,
    surface_revs,
    sidecar => HostEncoder::{ sidecar, capture, },
  )
  let boxes = []
  for pair in capture.boxes {
    let (box, start) = pair
    let cuts = []
    for i in start..<capture.blockers.length() {
      let r = capture.blockers[i]
      // Hosts can materialize cuts above all views. Keep each cut local
      // to this view without moving the rounded paths in device space.
      if r.scissor.intersect(box.scissor) is Some(scissor) {
        cuts.push({ ..r, scissor, })
      }
    }
    boxes.push({ ..box, subtract: ReadOnlyArray::from_array(cuts), })
  }
  (base, sidecar, required, boxes)
}
