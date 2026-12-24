///|
/// Composite a picture or a list viewport as a single layer. Bind the viewport node, not its rows.
pub fn WorkbenchExt::bind_group(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> @engine.Group,
) -> Bool {
  guard physical_equal(node.scene(), self.driver.scene) && node.is_alive() else {
    return false
  }
  let scene = self.driver.scene
  let id = node.id()
  node.scope().effect(() => scene.set_group(id, compute()) |> ignore)
  true
}
