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

///|
/// Turns `node` and everything in it `rotate` degrees clockwise and leans it by `skew` about
/// `pivot`, a fraction of its box. It is drawn and used where it shows, and keeps its place in the
/// layout. A change moves on `spring` if there is one, to the number: 350 to 370 goes on, and 350 to
/// 10 goes back.
///
/// This is the node's transform and `spring` its springs. For a scale, an offset or other springs
/// as well, use `WorkbenchExt::bind_transform` and `transition` instead.
pub fn Ui::turn(
  self : Ui,
  node : @signal.NodeHandle,
  rotate : () -> Float,
  skew~ : () -> Float = () => 0.0,
  pivot~ : (Float, Float) = (0.5, 0.5),
  spring? : @engine.SpringConfig,
) -> Unit {
  let ext = self.driver.surface_ext()
  if spring is Some(config) {
    ext.set_springs(node, [
      @engine.SpringSpec::new(Rotate, config),
      @engine.SpringSpec::new(Skew, config),
    ])
    |> ignore
  }
  ext.bind_transform(node, () => {
    ..@engine.TransformStyle::default(),
    rotate: rotate(),
    skew: skew(),
    pivot_x: pivot.0,
    pivot_y: pivot.1,
  })
}
