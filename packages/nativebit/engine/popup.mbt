///|
/// Screen coordinates of the scene origin and screen units per scene point.
/// A monitor change keeps the anchor fixed and changes the scale around it.
pub(all) struct PopupMap {
  x : Float
  y : Float
  scale : Float
}

///|
/// One transform for input, accessibility and text geometry.
pub fn PopupMap::point(
  self : PopupMap,
  x : Float,
  y : Float,
  inverse~ : Bool = false,
) -> (Float, Float) {
  if inverse {
    ((x - self.x) / self.scale, (y - self.y) / self.scale)
  } else {
    (self.x + x * self.scale, self.y + y * self.scale)
  }
}

///|
/// The selected screen's work area and physical pixels per point.
pub(all) struct PopupScreen {
  work : @nb.Rect
  scale : Float
}

///|
/// Called at placement, never while dispatching input. Coordinates run down
/// from the top of the desktop. The default unit is a pixel. With screen_points,
/// all positions and extents are logical points and only rasterization uses the backing scale.
pub(all) struct PopupHost {
  owner : () -> PopupMap
  screen : (Float, Float) -> PopupScreen
}

///|
/// An owned surface's candidate picture. Present in order only on owner
/// acceptance. An empty list retires the previous pictures.
pub(all) struct PopupPacket {
  id : StableId
  passive : Bool
  map : PopupMap
  bounds : @nb.Rect
  base : FixedArray[Byte]
  sidecar : FixedArray[Byte]
}

///|
priv struct PopupPlane {
  backing : Float
  map : PopupMap
  area : @nb.Rect
}

///|
priv struct Popups {
  mut host : PopupHost?
  mut enabled : Bool
  mut screen_points : Bool
  mut drawing : @nb.Rect?
  planes : Map[UInt64, PopupPlane]
  packets : Array[PopupPacket]
}

///|
fn Scene::popup_state(self : Scene) -> Popups {
  let cold = self.ensure_cold()
  if cold.popups() is Some(p) {
    return p
  }
  let p : Popups = {
    host: None,
    drawing: None,
    enabled: true,
    screen_points: false,
    planes: Map([]),
    packets: [],
  }
  cold.install_popups(p)
  p
}

///|
pub fn Scene::set_popup_host(
  self : Scene,
  host : PopupHost?,
  screen_points~ : Bool = false,
) -> Unit {
  let p = self.popup_state()
  p.host = host
  p.screen_points = screen_points
  self.dirty = self.dirty | dirty_layout | dirty_paint
}

///|
pub fn Scene::set_popups_enabled(self : Scene, enabled : Bool) -> Unit {
  let p = self.popup_state()
  p.enabled = enabled
  self.dirty = self.dirty | dirty_layout | dirty_paint
}

///|
pub fn Scene::popup_packets(self : Scene) -> Array[PopupPacket] {
  if self.cold is Some(cold) && cold.has_layer_stack && cold.popups() is Some(p) {
    p.packets.copy()
  } else {
    []
  }
}

///|
#cfg(target="native")
#inline
fn desktop_popups() -> Bool {
  true
}

///|
#cfg(not(target="native"))
#inline
fn desktop_popups() -> Bool {
  false
}

///|
/// Only the top uninterrupted run can leave the owner without crossing
/// an intervening modal or other in-window layer.
fn SceneColdState::popup_floor(self : SceneColdState) -> Int32 {
  let mut i = self.layers.length()
  guard self.popups() is Some(p) else { return i }
  p.packets.clear()
  while p.enabled && p.host is Some(_) && i > 1 {
    let l = self.layers[i - 1]
    if (l.flags & layer_flag_modal) != 0U ||
      (
        l.anchor.anchor_key == 0UL &&
        !(l.anchor.placement is ViewportOffset(_, _))
      ) {
      break
    }
    i -= 1
  }
  p.planes.retain((key, _) => {
    for j in i..<self.layers.length() {
      if pack_stable_id(self.layers[j].id) == key &&
        (self.layers[j].flags & layer_flag_exiting) != 0U {
        return true
      }
    }
    false
  })
  i
}

///|
fn SceneColdState::popup_area(
  self : SceneColdState,
  layer : LiveLayerEntry,
  parent : Int32,
  anchor : @nb.Rect,
  fallback : @nb.Rect,
) -> @nb.Rect {
  let p = self.popups().unwrap()
  let host = p.host.unwrap()
  let from = if parent >= 0 &&
    p.planes.get(pack_stable_id(self.layers[parent].id)) is Some(prev) {
    prev.map
  } else {
    (host.owner)()
  }
  let (x, y) = match layer.anchor.placement {
    ViewportOffset(x, y) => (x, y)
    _ => (anchor.x + anchor.w * 0.5, anchor.y + anchor.h * 0.5)
  }
  let (px, py) = from.point(x, y)
  guard px.is_finite() && py.is_finite() && from.scale > 0.0 else {
    return fallback
  }
  let { work, scale, } = (host.screen)(px, py)
  guard scale.is_finite() &&
    scale > 0.0 &&
    work.x.is_finite() &&
    work.y.is_finite() &&
    work.w.is_finite() &&
    work.h.is_finite() &&
    work.w > 0.0 &&
    work.h > 0.0 else {
    return fallback
  }
  // AppKit already converts between screens in logical points. Only the drawable changes scale.
  let backing = scale
  let scale = if p.screen_points { 1.0F } else { scale }
  let map : PopupMap = { x: px - x * scale, y: py - y * scale, scale, }
  let (left, top) = map.point(work.x, work.y, inverse=true)
  let area = @nb.Rect::new(left, top, work.w / scale, work.h / scale)
  p.planes[pack_stable_id(layer.id)] = { map, area, backing, }
  area
}

///|
#inline
fn SceneColdState::popup_clip(
  self : SceneColdState,
  layer : LiveLayerEntry,
  vp : @nb.Rect,
) -> @nb.Rect {
  if desktop_popups() &&
    self.popups() is Some(p) &&
    p.planes.get(pack_stable_id(layer.id)) is Some(plane) {
    plane.area
  } else {
    vp
  }
}

///|
fn Scene::has_popup_planes(self : Scene) -> Bool {
  self.cold is Some(cold) &&
  cold.has_layer_stack &&
  cold.popups() is Some(p) &&
  !p.planes.is_empty()
}

///|
fn[H : HostPass] Scene::encode_popups(
  self : Scene,
  cold : SceneColdState,
  ext : SceneExtState,
  caps : UInt32,
  wrap : (SidecarEncoder) -> H,
) -> Unit raise PacketError {
  guard cold.popups() is Some(p) else { return }
  p.packets.clear()
  guard cold.has_layer_stack && !p.planes.is_empty() else { return }
  for layer in cold.layers {
    guard p.planes.get(pack_stable_id(layer.id))
      is Some({ map, area, backing, }) &&
      self.is_valid(layer.id) else {
      continue
    }
    let r = layer.placed_rect
    let pad = self.cull_reach_pt
    guard @nb.Rect::new(r.x - pad, r.y - pad, r.w + 2.0 * pad, r.h + 2.0 * pad).intersect(
        area,
      )
      is Some(bounds) else {
      continue
    }
    let scale = backing
    let w = snap_edge_px(bounds.w, scale)
    let h = snap_edge_px(bounds.h, scale)
    guard w > 0 && h > 0 else { continue }
    let enc = PacketEncoder::new(
      self.frame_id,
      w,
      h,
      scale,
      @nb.Color::transparent(),
    )
    let sidecar = SidecarEncoder::new(self.frame_id, ext.resolved_icon_epoch)
    let rounds = ext.candidate_rounds
    let start = rounds.shapes.length()
    p.drawing = Some(bounds)
    defer {
      p.drawing = None
    }
    self.encode_node_ext(
      layer.id.idx,
      -bounds.x.to_double(),
      -bounds.y.to_double(),
      Affine2D::identity(),
      1.0,
      cold.springs,
      ext,
      caps & host_cap_backdrop_blur.lnot(),
      scale,
      { x0: 0L, y0: 0L, x1: w.to_int64(), y1: h.to_int64(), },
      [],
      None,
      enc,
      wrap(sidecar),
    )
    // Scissors and round shapes are encoded locally. The accepted hit tree uses scene points.
    for i = start; i < rounds.shapes.length(); i = i + RoundStride {
      rounds.shapes[i] += bounds.x
      rounds.shapes[i + 1] += bounds.y
    }
    p.packets.push({
      id: layer.id,
      passive: (layer.flags & (layer_flag_passive | layer_flag_exiting)) != 0U,
      map,
      bounds,
      base: enc.finish(),
      sidecar: sidecar.finish(),
    })
  }
}

///|
/// The Web only needs the lost-anchor set. Even an unused optional field
/// would pull all popup types into the preview's wasm-gc type section.
#cfg(target="native")
priv struct OverlayState {
  lost : Map[UInt64, Bool]
  mut popups : Popups?
}

///|
#cfg(not(target="native"))
type OverlayState = Map[UInt64, Bool]

///|
#cfg(target="native")
fn overlay_state() -> OverlayState {
  { lost: Map([]), popups: None, }
}

///|
#cfg(not(target="native"))
#inline
fn overlay_state() -> OverlayState {
  Map([])
}

///|
#cfg(target="native")
fn SceneColdState::lost_anchors(self : SceneColdState) -> Map[UInt64, Bool] {
  self.overlays.lost
}

///|
#cfg(not(target="native"))
#inline
fn SceneColdState::lost_anchors(self : SceneColdState) -> Map[UInt64, Bool] {
  self.overlays
}

///|
#cfg(target="native")
fn SceneColdState::popups(self : SceneColdState) -> Popups? {
  self.overlays.popups
}

///|
#cfg(not(target="native"))
#inline
fn SceneColdState::popups(_self : SceneColdState) -> Popups? {
  None
}

///|
#cfg(target="native")
fn SceneColdState::install_popups(self : SceneColdState, p : Popups) -> Unit {
  self.overlays.popups = Some(p)
}

///|
#cfg(not(target="native"))
fn SceneColdState::install_popups(_self : SceneColdState, _p : Popups) -> Unit {
  ()
}
