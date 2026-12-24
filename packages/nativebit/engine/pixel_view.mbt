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
    n.rect.intersect(n.clip) is Some(c) &&
    n.map.turn.map_or(true, t => t.shows(c))
  }
  shows(self.settled(id.idx, vp)) ||
  (
    self.cold is Some({ springs: Some(st), .. }) &&
    !st.channels.is_empty() &&
    shows(self.shown_in(id.idx, self.next_xforms(), vp))
  )
}

///|
/// Whether the window draws a node, by what the extended encoder found: it is
/// the one place that knows the snapped edges, the scissor, the rounded clips
/// and the capabilities in effect.
struct DrawnWatch {
  id : StableId
  /// The capabilities without which the node's picture is not drawn.
  need : UInt32
  /// The last frame encoded with the node in it.
  mut encoded : UInt32
  // Low bit: shown. Remaining bits: source size for nearest sampling, zero for smooth.
  mut state : UInt64
  /// Why the node shows its background instead of its picture, for the audit.
  mut fault : String?
}

///|
/// Watches whether frames of `encode_ext` draw `id`. The last watch of a node
/// counts. `unwatch_drawn` ends it.
pub fn Scene::watch_drawn(
  self : Scene,
  id : StableId,
  need : UInt32,
) -> DrawnWatch {
  let watch : DrawnWatch = { id, need, encoded: 0U, state: 0UL, fault: None, }
  self.ensure_cold().ensure_ext().drawn[pack_stable_id(id)] = watch
  watch
}

///|
pub fn Scene::unwatch_drawn(self : Scene, watch : DrawnWatch) -> Unit {
  watch.encoded = 0U
  watch.state = 0UL
  if self.cold is Some({ ext: Some(ext), .. }) {
    let pk = pack_stable_id(watch.id)
    if ext.drawn.get(pk) is Some(w) && physical_equal(w, watch) {
      ext.drawn.remove(pk)
    }
  }
}

///|
/// Has `audit_scene_ext` warn that a watched node shows its background and not
/// its picture, and `why`, until told `None` or unwatched.
pub fn Scene::set_picture_fault(
  self : Scene,
  id : StableId,
  why : String?,
) -> Unit {
  if self.cold is Some({ ext: Some(ext), .. }) &&
    ext.drawn.get(pack_stable_id(id)) is Some(watch) {
    watch.fault = why
  }
}

///|
/// Whether the last accepted frame drew the node.
pub fn DrawnWatch::shown(self : DrawnWatch) -> Bool {
  (self.state & 1UL) != 0UL
}

///|
/// Whether the frame encoded last, accepted or not, draws the node.
pub fn Scene::draws(self : Scene, watch : DrawnWatch) -> Bool {
  watch.encoded != 0U && watch.encoded == self.frame_id
}

///|
/// Whether any pixel of `quad` in this scissor is left by its own corners and
/// by `rclips`, the rounded clips around it: nine floats each, in points. The
/// hosts draw a pixel whose centre is less than half a pixel outside a shape.
/// Rounding is settled in favour of drawn.
fn PixelClip::shows_through(
  self : PixelClip,
  quad : NbQuad,
  rclips : Array[Float],
  scale : Double,
) -> Bool {
  let edge = 0.51
  let x0 = max_d(self.x0.to_double(), quad.x.to_double())
  let y0 = max_d(self.y0.to_double(), quad.y.to_double())
  let x1 = self.x1.to_double().min(quad.x.to_double() + quad.w.to_double())
  let y1 = self.y1.to_double().min(quad.y.to_double() + quad.h.to_double())
  guard x1 > x0 && y1 > y0 else { return false }
  let square = quad.r_tl <= 0.0 &&
    quad.r_tr <= 0.0 &&
    quad.r_br <= 0.0 &&
    quad.r_bl <= 0.0
  if square && rclips.is_empty() {
    return true
  }
  // What is left of the row through `y`, narrowed shape by shape. They are all
  // convex, so it stays one span.
  let row = (y : Double) => {
    let mut from = x0
    let mut to = x1
    let narrow = (
      x : Double,
      top : Double,
      w : Double,
      h : Double,
      tl : Double,
      tr : Double,
      br : Double,
      bl : Double,
    ) => {
      if y <= top - edge || y >= top + h + edge {
        to = from - 1.0
        return
      }
      let most = w.min(h) * 0.5
      let inset = (r : Double) => {
        let r = r.clamp(min=0.0, max=most)
        let dy = max_d(top + r - y, y - (top + h - r))
        if dy <= 0.0 {
          -edge
        } else {
          let reach = r + edge
          r - max_d(0.0, reach * reach - dy * dy).sqrt()
        }
      }
      let upper = y <= top + h * 0.5
      from = max_d(from, x + inset(if upper { tl } else { bl }))
      to = to.min(x + w - inset(if upper { tr } else { br }))
    }
    if !square {
      narrow(
        quad.x.to_double(),
        quad.y.to_double(),
        quad.w.to_double(),
        quad.h.to_double(),
        quad.r_tl.to_double(),
        quad.r_tr.to_double(),
        quad.r_br.to_double(),
        quad.r_bl.to_double(),
      )
    }
    for i = 0; i + RoundStride <= rclips.length(); i = i + RoundStride {
      let at = (k : Int32) => rclips[i + k].to_double() * scale
      if rclips[i + 8] > 0 {
        continue
      }
      narrow(at(0), at(1), at(2), at(3), at(4), at(5), at(6), at(7))
    }
    (from - 0.5).ceil() + 0.5 <= to
  }
  // Nearly always the middle row shows.
  if row(((y0 + y1) * 0.5).floor() + 0.5) {
    return true
  }
  for y = y0 + 0.5; y < y1; y = y + 1.0 {
    if row(y) {
      return true
    }
  }
  false
}

///|
/// The size in device pixels a picture filling `id` should have; `None` for a
/// node without an area.
///
/// The size rounds the node's own width and height, so scrolling it by a
/// fraction of a pixel does not change it.
pub fn Scene::picture_px(
  self : Scene,
  id : StableId,
  scale : Float,
) -> (Int32, Int32)? {
  guard self.abs_rect(id) is Some(rect) else { return None }
  let w = (rect.w * scale).round().to_int()
  let h = (rect.h * scale).round().to_int()
  if w > 0 && h > 0 {
    Some((w, h))
  } else {
    None
  }
}

///|
fn DrawnWatch::set_shown(self : DrawnWatch, shown : Bool) -> Unit {
  self.state = if shown { self.state | 1UL } else { self.state & 1UL.lnot() }
}

///|
fn DrawnWatch::enlarged(self : DrawnWatch, quad : NbQuad) -> Bool {
  guard self.state > 1UL else { return false }
  let width = (self.state >> 32).to_int()
  let height = (self.state.to_uint() >> 1).reinterpret_as_int()
  quad.w > Float::from_int(width) || quad.h > Float::from_int(height)
}

///|
/// Source pixel size for nearest sampling of a watched picture, None for smooth.
pub fn Scene::pixelated(
  self : Scene,
  id : StableId,
  size : (Int32, Int32)?,
) -> Unit {
  guard self.is_valid(id) &&
    self.cold is Some({ ext: Some(ext), .. }) &&
    ext.drawn.get(pack_stable_id(id)) is Some(watch) else {
    return
  }
  let dimensions = match size {
    Some((w, h)) if w > 0 && h > 0 =>
      (w.to_uint64() << 32) | (h.to_uint64() << 1)
    _ => 0UL
  }
  let state = dimensions | (watch.state & 1UL)
  if watch.state != state {
    watch.state = state
    self.mark_slot_paint_dirty(id.idx)
  }
}
