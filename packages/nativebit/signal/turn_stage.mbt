///|
#derive(Eq, Debug)
pub(all) enum TurnStage {
  Idle
  Input
  App
  Layout
  Paint
  Submit
}

///|
#cfg(target="native")
let stage_monitor : Ref[((TurnStage) -> TurnStage)?] = Ref(None)

///|
#cfg(target="native")
pub fn set_turn_monitor(f : ((TurnStage) -> TurnStage)?) -> Unit {
  stage_monitor.val = f
}

///|
#cfg(target="native")
pub fn turn_stage(next : TurnStage) -> TurnStage {
  if stage_monitor.val is Some(f) {
    f(next)
  } else {
    Idle
  }
}

///|
#cfg(not(target="native"))
#inline
pub fn turn_stage(_ : TurnStage) -> TurnStage {
  Idle
}
