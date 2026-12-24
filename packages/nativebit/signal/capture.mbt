///|
/// Export after layout, on the UI thread. Without a reader (including on
/// Web) this returns Unsupported. The target clips to the node's own size.
pub fn NodeHandle::capture(
  self : NodeHandle,
  reader? : @engine.NodeReader,
  scale~ : Float = 1,
) -> Result[@engine.PixelBuffer, @engine.CaptureError] {
  self.scene().capture_node(self.id(), reader?, scale~)
}
