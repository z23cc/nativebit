///|
/// Runs `f` as application code in input order, for work a host hands the app
/// between steps (a browser file reader, restored preferences). It runs now
/// when no input is queued or in progress and the write gate is open,
/// otherwise when the queue reaches it, after the input that arrived before
/// it. It is dropped if `owner` is disposed first. `false` (and nothing
/// queued) for an owner that is disposed or belongs to another graph.
pub fn SceneDriver::push_app_input(
  self : SceneDriver,
  owner : Scope,
  f : () -> Unit,
) -> Bool {
  guard !owner.is_disposed() && physical_equal(owner.graph(), self.graph) else {
    return false
  }
  let run = () => if !owner.is_disposed() { self.invoke_app(f) }
  guard self.begin_consume(Deliver(run)) else { return true }
  run()
  self.end_consume()
  true
}
