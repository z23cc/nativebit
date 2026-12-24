///|
/// Access to an ordinary managed field, excluding secrets and code editors.
/// Replacement goes through the same filter and history as a host commit.
pub fn SceneDriver::spelling_field(
  self : SceneDriver,
  node : NodeHandle,
) -> (TextBuffer, (Int32, Int32, String) -> Unit)? {
  guard self.owns_node(node) &&
    self.fields.get(pack_id(node.id())) is Some(Plain(buf, _)) &&
    !(self.code is Some(c) && c.fields.any(f => f.id == node.id())) else {
    return None
  }
  let replace = (a, b, s) => {
    if node.is_alive() && !buf.is_composing() && !self.is_disabled_within(node) {
      buf.commit_range(s, a, b - a) |> ignore
    }
  }
  Some((buf, replace))
}

///|
/// Draw annotations after caret layout, also on virtualized document leaves.
pub fn SceneDriver::bind_squiggles(
  self : SceneDriver,
  node : NodeHandle,
  read : () -> Array[@engine.CodeDecoration],
) -> Unit {
  guard self.owns_node(node) else { return }
  let id = node.id()
  self.add_painter(node.scope(), port => {
    let items = read()
    guard !items.is_empty() else { return }
    let (w, h) = (self.vw, self.vh)
    self.scene.apply_code_decorations(id, items, w, h, port, gutter=false)
  })
}
