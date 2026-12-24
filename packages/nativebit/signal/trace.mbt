///|
/// An opt-in trace of the input a driver dispatched, for an inspector: what kind of event reached
/// which node, against which accepted frame.
///
/// It never records text, key codes, coordinates or payloads. An event in a subtree with the control
/// flag `ctrl_secret_input` is recorded without `target` and `key`. The input paths see a `None` hook
/// until `InputTrace::attach` builds one, so an application that never attaches links none of the
/// code below and records nothing.
///
/// Recording and reading leave the scene and the graph alone: nothing here is a `Signal` or asks
/// for a frame. A reader compares `InputTrace::revision`.

///|
#derive(Eq, Debug)
pub(all) enum TraceKind {
  PointerDown
  PointerMove
  PointerUp
  PointerCancel
  Wheel
  Key
  ImeMarked
  ImeCommit
  ImeUnmark
  Paste
  Ax
}

///|
/// The constructor's name, stable for display and replay.
pub fn TraceKind::name(self : TraceKind) -> String {
  match self {
    PointerDown => "PointerDown"
    PointerMove => "PointerMove"
    PointerUp => "PointerUp"
    PointerCancel => "PointerCancel"
    Wheel => "Wheel"
    Key => "Key"
    ImeMarked => "ImeMarked"
    ImeCommit => "ImeCommit"
    ImeUnmark => "ImeUnmark"
    Paste => "Paste"
    Ax => "Ax"
  }
}

///|
/// One dispatched input. Consecutive Moves of one press, or Wheels over one node, are a single
/// event that keeps the sequence and frame of the first. Hover Moves are not recorded.
#derive(Eq, Debug)
pub struct TraceEvent {
  /// Counts up from `1` over the life of the trace, across `clear` and `detach`.
  seq : UInt64
  kind : TraceKind
  /// The last accepted frame when the event was dispatched, `0` before the first. Input that
  /// waited for a frame in flight names the frame it was replayed against.
  accepted_frame : UInt32
  /// The topmost node under the pointer (Down, Up, Wheel), the node holding the press (Move,
  /// Cancel), the focus before the event (Key, Paste), the IME owner, or the node an AX request
  /// named.
  target : @engine.StableId?
  /// The scene key of `target`, known only for a registered field or a node with an action in the
  /// accepted frame.
  key : UInt64?
}

///|
/// What the input paths call while a trace is attached.
priv struct TraceHook {
  pointer : (@engine.PointerPhase, @engine.PointerButton, Float, Float) -> Unit
  node : (TraceKind, @engine.StableId) -> Unit
}

///|
/// The last `capacity` events of one driver.
struct InputTrace {
  driver : SceneDriver
  capacity : Int32
  ring : Array[TraceEvent]
  /// The oldest event once the ring is full.
  mut head : Int32
  mut seq : UInt64
  mut revision : UInt64
  /// Open while attached. A child of the root scope, so repeated attaching leaves nothing there.
  mut scope : Scope?
}

///|
/// A detached trace of `driver`; the driver does not know of it until `attach`. A `capacity`
/// below `1` counts as `1`.
pub fn InputTrace::new(
  driver : SceneDriver,
  capacity~ : Int32 = 128,
) -> InputTrace {
  {
    driver,
    capacity: capacity.max(1),
    ring: [],
    head: 0,
    seq: 0UL,
    revision: 0UL,
    scope: None,
  }
}

///|
/// Starts recording, until `detach` or the driver's teardown. `false` when another trace is
/// attached to the driver or its root scope is disposed.
pub fn InputTrace::attach(self : InputTrace) -> Bool {
  guard self.scope is None else { return true }
  let d = self.driver
  guard d.trace is None && !d.root_scope.is_disposed() else { return false }
  let scope = d.root_scope.child()
  self.scope = Some(scope)
  scope.on_cleanup(() => self.detach())
  d.trace = Some({
    pointer: (phase, button, x, y) => {
      match phase {
        Down => self.record(PointerDown, d.hit_accepted(x, y, false))
        Up => self.record(PointerUp, d.hit_accepted(x, y, false))
        Move | Cancel =>
          // Without a press a Move is a hover and a Cancel ends nothing.
          if button is Primary && d.pointer is Some(s) {
            let id = match s {
              { text: Some(t), .. } => t.id
              { drag: Some(g), .. } => g.id
              _ => s.click
            }
            self.record(
              if phase is Move {
                PointerMove
              } else {
                PointerCancel
              },
              id,
            )
          }
      }
    },
    node: (kind, id) => self.record(kind, id),
  })
  true
}

///|
/// Stops recording and drops the events.
pub fn InputTrace::detach(self : InputTrace) -> Unit {
  guard self.scope is Some(scope) else { return }
  self.scope = None
  self.driver.trace = None
  self.clear()
  scope.dispose()
}

///|
pub fn InputTrace::is_attached(self : InputTrace) -> Bool {
  self.scope is Some(_)
}

///|
/// Drops the events. The next one continues the sequence.
pub fn InputTrace::clear(self : InputTrace) -> Unit {
  self.ring.clear()
  self.head = 0
  self.revision = self.revision + 1UL
}

///|
/// Changes whenever `events` may have, and never returns to an earlier value.
pub fn InputTrace::revision(self : InputTrace) -> UInt64 {
  self.revision
}

///|
/// A copy of the events, oldest first.
pub fn InputTrace::events(self : InputTrace) -> Array[TraceEvent] {
  let n = self.ring.length()
  Array::makei(n, i => self.ring[(self.head + i) % n])
}

///|
fn InputTrace::record(
  self : InputTrace,
  kind : TraceKind,
  id : @engine.StableId,
) -> Unit {
  let d = self.driver
  let secret = d.scene.is_secret_input(id)
  let target = if id.is_present() && !secret { Some(id) } else { None }
  let n = self.ring.length()
  // One drag or momentum scroll over a node is one event: it would flush the ring otherwise.
  if (kind is PointerMove || kind is Wheel) &&
    n > 0 &&
    self.ring[(self.head + n - 1) % n] is last &&
    last.kind == kind &&
    last.target == target {
    return
  }
  let at = pack_id(id)
  let key = match d.fields.get(at) {
    _ if secret => None
    Some(Plain(_, k) | Secret(_, k) | Doc(_, k)) => Some(k)
    None => d.accepted_actions.get(at).map(e => e.node_key)
  }
  self.seq = self.seq + 1UL
  self.revision = self.revision + 1UL
  let event : TraceEvent = {
    seq: self.seq,
    kind,
    accepted_frame: d.scene.accepted_frame_id(),
    target,
    key,
  }
  if n < self.capacity {
    self.ring.push(event)
  } else {
    self.ring[self.head] = event
    self.head = (self.head + 1) % n
  }
}
