///|
/// Animates `node`: from the next frame on, a change to a paint or transform property named in
/// `specs` moves to its new value on that spring, and a change mid-way turns around from where
/// the node is, at the speed it has. Values keep coming from the node's own bindings
/// (`bind_paint`, `bind_style_deltas`, `WorkbenchExt::bind_transform`); layout never animates.
///
/// The last call for a node wins, an empty `specs` removes its springs, and they go with the
/// node. `WorkbenchExt::set_reduced_motion` turns them off for the whole window.
///
/// `false`, with nothing declared, when `node` is dead or when it, `ext` and this `Ui` do not
/// share one driver.
pub fn Ui::transition(
  self : Ui,
  node : @signal.NodeHandle,
  ext : @signal.WorkbenchExt,
  specs : Array[@engine.SpringSpec],
) -> Bool {
  guard physical_equal(self.driver, ext.driver()) else { return false }
  ext.set_springs(node, specs)
}
