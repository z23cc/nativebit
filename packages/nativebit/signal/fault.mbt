///|
/// A mistake of the application that a call or a frame found.
///
/// A call whose scope or node is gone does nothing and says nothing: that is normal teardown. What
/// the platform or the user may refuse is in the return type. A `Fault` is the rest: code that is
/// wrong as written. The test kit stops the test at the call that made it, a development run prints
/// it, and a release build installs no sink and carries no text.

///|
/// What went wrong. The numbers are fixed: a code is never given to another mistake. One number
/// space serves the faults here, what a layout check finds, the command line and the test kit
/// (`docs/faults.md`).
#derive(Eq, Hash, Debug)
pub(all) enum FaultCode {
  /// An effect ran 64 times in one turn and then wrote, directly or through others, what it reads.
  /// It stays stopped until a write of a later turn.
  EffectNeverEnds
  /// What follows a layout (`watch_layout`, `watch_window_rect`) changed that layout, 8 times in
  /// one frame. The last layout is shown and its readers keep the value before it.
  LayoutNeverEnds
  /// Layers, reveals and focus kept each other busy to the end of a turn's round limit.
  TurnNeverEnds
  /// A frame was asked for from inside a frame. The inner one does nothing.
  FrameInsideFrame
}

///|
/// The number in `NB0101`.
pub fn FaultCode::number(self : FaultCode) -> Int32 {
  match self {
    EffectNeverEnds => 101
    LayoutNeverEnds => 102
    TurnNeverEnds => 103
    FrameInsideFrame => 104
  }
}

///|
/// One mistake: its code, the node it is about when there is one, and a number whose meaning the
/// code's text gives. What it means in words is `@faults.text`, which a release build does not link.
#derive(Eq, Debug)
pub struct Fault {
  code : FaultCode
  node : @engine.StableId?
  detail : UInt64
}

///|
pub fn Fault::new(
  code : FaultCode,
  node? : @engine.StableId,
  detail~ : UInt64 = 0UL,
) -> Fault {
  { code, node, detail, }
}

///|
/// Tells whoever listens. The caller goes on as its documentation says for this case, so nothing
/// may depend on somebody listening.
pub fn Graph::report(self : Graph, fault : Fault) -> Unit {
  if self.faults is Some(sink) {
    sink(fault)
  }
}

///|
/// Installs who hears the faults of this graph and of its window, or nobody with `None`. The sink is
/// called at the place of the mistake, so one that aborts leaves a stack trace that names the line.
pub fn Graph::on_fault(self : Graph, sink : ((Fault) -> Unit)?) -> Unit {
  self.faults = sink
}

///|
/// Collects the faults from here on, for a test that expects them.
pub fn SceneDriver::record_faults(self : SceneDriver) -> Array[Fault] {
  let seen = []
  self.graph.on_fault(Some(fault => seen.push(fault)))
  seen
}
