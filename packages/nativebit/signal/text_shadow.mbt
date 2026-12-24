///|
/// Binds the paragraph shadows and their UTF-16 overrides to this window's glyph pass.
pub fn SceneDriver::bind_text_shadows(
  self : SceneDriver,
  node : NodeHandle,
  compute : () -> Array[@engine.Shadow],
  runs~ : () -> Array[(@engine.TextRun, Array[@engine.Shadow])] = () => [],
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  self.surface_ext() |> ignore
  node
  .scope()
  .effect(() => {
    self.scene.set_text_shadows(node.id(), compute(), runs=runs()) |> ignore
  })
  true
}

///|
pub fn SceneDriver::bind_corner_smoothing(
  self : SceneDriver,
  node : NodeHandle,
  compute : () -> Float,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  self.surface_ext() |> ignore
  node
  .scope()
  .effect(() => self.scene.set_corner_smoothing(node.id(), compute()) |> ignore)
  true
}
