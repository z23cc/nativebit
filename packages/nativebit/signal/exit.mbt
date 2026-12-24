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
    if !d.root_scope.is_disposed() && !self.motion_still() {
      g.leave(id)
    }
    if prev is Some(f) {
      f()
    }
  })
  true
}
