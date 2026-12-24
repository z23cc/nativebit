///|
/// The shaper belongs to the window. Resolve it only during layout, when
/// the driver has the current frame's port.
pub fn SceneDriver::paragraph_format(
  self : SceneDriver,
  flow : @engine.ParagraphFlow,
  format~ : @engine.TextFormat = @engine.TextFormat::plain(),
) -> @engine.TextFormat {
  if flow is (Pretty | PrettyJustify) {
    self.enable_virtual_text()
  }
  format.with_flow(flow, () => self.text_shaper)
}
