///|
/// Run once before either slot replacement or child disposal can free the tree.
fn Scope::depart(self : Scope) -> Unit {
  if self.departure is Some(f) {
    self.departure = None
    self.graph.run_or_defer(f)
  }
}

///|
/// Fade on removal. False for a dead, foreign or duplicate node, missing
/// extension or invalid curve.
pub fn WorkbenchExt::exit(
  self : WorkbenchExt,
  node : NodeHandle,
  curve : @engine.Curve,
) -> Bool {
  self.register_exit(node, curve, false)
}

///|
fn WorkbenchExt::register_exit(
  self : WorkbenchExt,
  node : NodeHandle,
  curve : @engine.Curve,
  shared : Bool,
) -> Bool {
  let d = self.driver
  let sc = node.scope()
  guard node.is_alive() &&
    physical_equal(node.scene(), d.scene) &&
    d.owns_scope(sc) &&
    d.ext is Some(_) &&
    d.workbench is Some(installed) &&
    physical_equal(self, installed) else {
    return false
  }
  let book = self.motion_book()
  let g = match book.glides {
    Some(g) => g
    None => @engine.Glides::new(d.scene)
  }
  let id = node.id()
  guard g.on_exit(id, curve) else { return false }
  book.glides = Some(g)
  let prev = sc.departure
  sc.departure = Some(() => {
    if !d.is_occluded() &&
      d.workbench is Some(current) &&
      physical_equal(self, current) &&
      d.root is Some(root) &&
      root.is_alive() &&
      !d.root_scope.is_disposed() &&
      (shared || !self.reduced_motion()) {
      g.leave(id)
    }
    if prev is Some(f) {
      f()
    }
  })
  true
}

///|
/// Retire even if no subsequent frame can run. Capture the registry before
/// teardown removes it, but keep slots alive until the packet is released.
fn SceneDriver::end_exits(self : SceneDriver) -> Unit {
  if self.workbench is Some({ motion: Some({ glides: Some(g), .. }), .. }) {
    self.graph.run_or_defer(() => g.finish_exits(true))
  }
}
