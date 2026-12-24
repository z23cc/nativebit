///|
/// Moves the fill of `node` by what `compute` reads, for as long as the node lives: see
/// `@engine.FillMotion` for what `1` is worth. A change repaints the box and does nothing else, so
/// a timer or a pointer may drive it. Reduced motion is left to `compute`. `false` for a dead or
/// foreign node, and `compute` never runs.
pub fn WorkbenchExt::bind_fill_phase(
  self : WorkbenchExt,
  node : NodeHandle,
  compute : () -> Double,
) -> Bool {
  guard self.can_move_fill(node) else { return false }
  let scene = self.driver.scene
  let id = node.id()
  node
  .scope()
  .effect(() => {
    let v = compute()
    scene.set_fill_motion(id, Some({ from: v, to: v, period_ns: 0UL, }))
    |> ignore
  })
  true
}

///|
/// Ids are only unique within a scene: a node of another window would move a node of this one.
fn WorkbenchExt::can_move_fill(self : WorkbenchExt, node : NodeHandle) -> Bool {
  physical_equal(node.scene(), self.driver.scene) && node.is_alive()
}

///|
/// Moves the fill of `node` from `from` to `to` every `period_ms`, over and over, in step with
/// every other fill of the same period. No signal changes and no effect runs for it. The window
/// draws frames only while such a fill shows. Under reduced motion, the extension's or that of the
/// window's `SurfaceHost`, each rests at `from`.
///
/// It ends with the node, or with a `period_ms` of zero, which leaves the fill at `from`. `false`
/// for a dead or foreign node.
pub fn WorkbenchExt::loop_fill_phase(
  self : WorkbenchExt,
  node : NodeHandle,
  from~ : Double,
  to~ : Double,
  period_ms~ : UInt64,
) -> Bool {
  guard self.can_move_fill(node) else { return false }
  let scene = self.driver.scene
  // Accepting a frame in flight would clear the paint dirt this leaves.
  self.driver.graph.run_or_defer(() => {
    scene.set_fill_motion(
      node.id(),
      Some({ from, to, period_ns: period_ms * 1_000_000UL, }),
    )
    |> ignore
  })
  true
}

///|
/// What the boxes with a `PaintStyle::backdrop_blur_pt` cost in the last accepted frame. A blur is
/// drawn again only when something behind it changed, so this tells whether a page keeps changing
/// there, and whether the limits left a box without its blur.
pub fn SceneDriver::blur_cost(self : SceneDriver) -> @engine.BlurCost {
  self.scene.blur_cost()
}

///|
/// Whether the loops rest in the frame being encoded. The system is asked only while there is one.
fn WorkbenchExt::fills_rest(self : WorkbenchExt) -> Bool {
  self.reduced_motion ||
  (
    self.driver.scene.has_fill_loops() &&
    self.driver.surface_host() is Some(host) &&
    (host.reduced_motion)()
  )
}
