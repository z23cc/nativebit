///|
/// Run once before either slot replacement or child disposal can free the tree.
fn Scope::depart(self : Scope) -> Unit {
  if self.departure is Some(f) {
    self.departure = None
    f()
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
      // A node of the root shown now, not of one that is going.
      d.has_live_root() &&
      d.scene.layer_index_of(id) >= 0 &&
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
/// Retire even if no subsequent frame can run.
fn SceneDriver::end_exits(self : SceneDriver) -> Unit {
  if self.workbench is Some({ motion: Some({ glides: Some(g), .. }), .. }) {
    g.finish_exits(true)
  }
}
