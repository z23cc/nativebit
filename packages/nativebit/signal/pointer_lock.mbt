///|
#derive(Eq, Debug)
pub(all) enum LockResult {
  Acquired
  Refused
  Escape
  Focus
  Unmounted
  Released
  System
}

///|
priv struct PointerLock {
  owner : @engine.StableId
  finish : (LockResult) -> Unit
  pointer : (
    Float,
    Float,
    @engine.PointerPhase,
    @engine.PointerButton,
    UInt32,
    UInt32,
  ) -> Bool
  wheel : (Float, Float) -> Bool
}

///|
/// A successful request is pending until the host's tagged Down reaches the queue.
/// The port must release only the given generation and discard any late OS grant.
pub fn SceneDriver::set_pointer_lock_port(
  self : SceneDriver,
  port : (UInt32, Bool) -> Bool,
) -> Unit {
  self.unlock_pointer()
  self.lock_port = Some(port)
}

///|
/// Request from a user action. True means submitted; wait for Acquired before assuming ownership.
/// Down, Move, Up and Cancel tagged 0x8000 carry grant, motion, refusal and loss respectively.
pub fn SceneDriver::lock_pointer(
  self : SceneDriver,
  node : NodeHandle,
  on_motion : (Float, Float) -> Unit,
  on_result : (LockResult) -> Unit,
  on_button? : (@engine.PointerPhase, @engine.PointerButton) -> Unit,
  on_wheel? : (Float, Float) -> Unit,
) -> Bool {
  guard !self.releasing &&
    self.lock is None &&
    self.window_focused &&
    !node.scope().is_disposed() &&
    self.owns_node(node) &&
    self.pointer_ok(node.id()) &&
    self.scene.accepted_node(node.id()) is Some(_) &&
    self.lock_port is Some(port) else {
    on_result(Refused)
    return false
  }
  self.lock_gen += 1U
  if self.lock_gen == 0U {
    self.lock_gen = 1U
  }
  let lease = node.scope().child()
  let gen = self.lock_gen
  let mut active = false
  let finish = (reason : LockResult) => {
    guard self.lock_gen == gen && self.lock is Some(_) else { return }
    self.lock = None
    self.prune_listeners()
    self.releasing = true
    lease.dispose()
    port(gen, false) |> ignore
    self.invoke_app(() => on_result(reason))
    self.releasing = false
  }
  self.lock = Some({
    owner: node.id(),
    finish,
    pointer: (x, y, phase, button, seq, mods) => {
      if (mods & 0x8000U) != 0U {
        if seq == gen {
          match phase {
            Down if !active => {
              // This grant record is the border: earlier untagged clicks and wheels hit-test normally.
              active = true
              if on_button is Some(_) {
                self.listeners() |> ignore
              }
              self.end_pointer(Cancel) |> ignore
              if self.lock is Some(_) && self.lock_gen == gen {
                self.invoke_app(() => on_result(Acquired))
              }
            }
            Move if active && x.is_finite() && y.is_finite() =>
              self.invoke_app(() => on_motion(x, y))
            Up => finish(Refused)
            Cancel => finish(System)
            _ => ()
          }
        }
        return true
      }
      if active && !(phase is Move) && on_button is Some(f) {
        if self.trace is Some(t) && phase is Down && button is (Back | Forward) {
          t.listeners.taken = true
        }
        self.invoke_app(() => f(phase, button))
      }
      active
    },
    wheel: (dx, dy) => {
      if active && on_wheel is Some(f) {
        self.invoke_app(() => f(dx, dy))
      }
      active
    },
  })
  lease.on_cleanup(() => finish(Unmounted))
  if !port(gen, true) {
    finish(Refused)
    return false
  }
  true
}

///|
pub fn SceneDriver::unlock_pointer(self : SceneDriver) -> Unit {
  if self.lock is Some(l) {
    (l.finish)(Released)
  }
}
