///|
/// Draws the lines `compute` reads in `node`, for as long as the node lives: over its box, under its
/// text and its children, in points from its top left corner (`@engine.Scene::set_strokes`). A change
/// repaints and does nothing else. `compute` is an effect: where it reads something that changes more
/// often than the lines do, put a memo between.
///
/// Every window shows them. One without the stroke renderer has boxes and rows of dots in their
/// place: an older host, or a browser app without `SignalWebEntry::with_surfaces`.
///
/// `false` for a dead node or one of another window, and `compute` never runs.
pub fn SceneDriver::bind_strokes(
  self : SceneDriver,
  node : NodeHandle,
  compute : () -> Array[@engine.Stroke],
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  self.surface_ext() |> ignore
  self.plain_encode = Some(encode_plain_strokes)
  let scene = self.scene
  let id = node.id()
  node.scope().effect(() => scene.set_strokes(id, compute()) |> ignore)
  true
}

///|
/// The base packet with strokes as boxes, for a window that has no extension to encode them. `None`
/// when there are none.
fn encode_plain_strokes(
  scene : @engine.Scene,
  w : Float,
  h : Float,
  scale : Float,
  clear : @nb.Color,
) -> StagedExtPacket? raise @engine.PacketError {
  guard scene.stroke_node_count() > 0 else { return None }
  Some(StagedExtPacket::new(scene.encode_ext(w, h, scale, clear, 0U).0))
}
