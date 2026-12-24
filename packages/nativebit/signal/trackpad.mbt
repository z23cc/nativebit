///|
const ROTATE : UInt32 = 0x2000U

///|
const PRESSURE : UInt32 = 0x1000U

///|
pub struct RotationEvent {
  phase : @engine.ScrollPhase
  degrees : Float
  x : Float
  y : Float
}

///|
pub struct PressureEvent {
  phase : @engine.ScrollPhase
  stage : Int32
  pressure : Float
  x : Float
  y : Float
}

///|
/// Incremental degrees, positive counterclockwise. Accept Began to keep the gesture.
pub fn SceneDriver::on_rotate(
  self : SceneDriver,
  node : NodeHandle,
  handler : (RotationEvent) -> Bool,
) -> Bool {
  guard self.wheel_slot(node) is Some(slot) else { return false }
  slot.rotate = Some(handler)
  true
}

///|
/// Force Touch reports a fraction within the current stage.
pub fn SceneDriver::on_pressure(
  self : SceneDriver,
  node : NodeHandle,
  handler : (PressureEvent) -> Bool,
) -> Bool {
  guard self.wheel_slot(node) is Some(slot) else { return false }
  slot.pressure = Some(handler)
  true
}

///|
fn SceneDriver::trackpad(
  self : SceneDriver,
  nodes : Map[UInt64, WheelSlot],
) -> (WheelEvent) -> WheelRoute {
  let owners : Map[UInt32, @engine.StableId] = Map([])
  ev => {
    let tag = ev.mods
    guard ev.x.is_finite() &&
      ev.y.is_finite() &&
      ev.dy.is_finite() &&
      (
        tag == ROTATE ||
        (
          tag == PRESSURE &&
          (ev.dx == 0 || ev.dx == 1 || ev.dx == 2) &&
          ev.dy >= 0 &&
          ev.dy <= 1
        )
      ) else {
      return Used
    }
    let ask = (id : @engine.StableId) => {
      let took = Ref(false)
      if nodes.get(pack_id(id)) is Some(slot) &&
        self.pointer_ok(id) &&
        self.scene.accepted_node(id) is Some(at) {
        let (x, y) = at.local_point(ev.x, ev.y)
        if tag == ROTATE && slot.rotate is Some(f) {
          self.invoke_app(() => {
            took.val = f({ x, y, phase: ev.phase, degrees: ev.dy, })
          })
        } else if tag == PRESSURE && slot.pressure is Some(f) {
          self.invoke_app(() => {
            took.val = f({
              x,
              y,
              phase: ev.phase,
              stage: ev.dx.to_int(),
              pressure: ev.dy,
            })
          })
        }
      }
      took.val
    }
    if ev.phase is Began {
      owners.remove(tag)
      self.scene.offer_wheel_ext(ev.x, ev.y, id => {
        guard ask(id) else { return false }
        owners[tag] = id
        true
      })
    } else if owners.get(tag) is Some(id) {
      ask(id) |> ignore
      if ev.phase is (Ended | Cancelled) {
        owners.remove(tag)
      }
    }
    Used
  }
}
