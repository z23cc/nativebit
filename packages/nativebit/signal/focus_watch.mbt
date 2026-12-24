///|
/// Focus and press observers, reachable only through `SceneDriver::on_blur` and
/// `SceneDriver::on_press_outside`: an app that never registers one links none of this, and the
/// input paths only see a `None` hook.
priv struct FocusHook {
  blur : Map[UInt64, () -> Unit]
  outside : Map[UInt64, () -> Bool]
  press_outside : (Float, Float) -> Bool
  after_input : () -> Unit
  mut continuation : ((UInt32) -> Unit)?
  mut native_focus : ((Bool?, Bool) -> Unit)?
  /// Tab traversal that wrapped back onto the node it started from: focus left and came back.
  wrapped : () -> Unit
}

///|
fn SceneDriver::make_focus_hook(self : SceneDriver) -> FocusHook {
  let blur : Map[UInt64, () -> Unit] = Map([])
  let outside : Map[UInt64, () -> Bool] = Map([])
  let last = Ref(self.scene.focused_id())
  let after_input = () => {
    let cur = self.scene.focused_id()
    if cur != last.val {
      let old = last.val
      last.val = cur
      self.cancel_continuation()
      if blur.get(pack_id(old)) is Some(f) {
        self.invoke_app(f)
      }
    }
  }
  // Runs the outside handlers of a primary Down before the press lands, and says whether one of
  // them took the press.
  let press_outside = (x : Float, y : Float) => {
    let top = self.hit_accepted(x, y, false)
    let mut took = false
    for k in outside.keys().to_array() {
      let id = unpack_id(k)
      // A watch whose node sits in a layer this press may not reach (behind a modal, or not
      // yet published) does not hear it: the press belongs to the layer it landed in.
      guard self.scene.is_valid(id) &&
        self.layer_ok(id) &&
        outside.get(k) is Some(f) else {
        continue
      }
      let inside = top.is_present() &&
        self.scene.ax_live_is_hidden(top, p => pack_id(engine_unpack(p)) == k)
      if !inside {
        self.invoke_app(() => if f() { took = true })
      }
    }
    took
  }
  let wrapped = () => {
    after_input()
    if blur.get(pack_id(last.val)) is Some(f) {
      self.invoke_app(f)
    }
  }
  {
    blur,
    outside,
    press_outside,
    after_input,
    wrapped,
    continuation: None,
    native_focus: None,
  }
}

///|
fn SceneDriver::focus_hook(self : SceneDriver) -> FocusHook {
  match self.focus_hook {
    Some(h) => h
    None => {
      let h = self.make_focus_hook()
      self.focus_hook = Some(h)
      // The hook holds the driver that holds it, which reference counting never frees.
      self.root_scope.on_cleanup(() => self.focus_hook = None)
      h
    }
  }
}

///|
/// Calls `handler` when keyboard focus leaves `node` because of an input event: a pointer press,
/// a key such as Tab, or an assistive-technology focus request. It also fires when Tab or
/// Shift+Tab traversal wraps back onto `node` itself because it is the only stop: focus stays on
/// `node`, but the traversal counts as leaving it. The handler belongs to the node's `Scope`.
pub fn SceneDriver::on_blur(
  self : SceneDriver,
  node : NodeHandle,
  handler : () -> Unit,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = self.focus_hook()
  let key = pack_id(node.id())
  hook.blur[key] = handler
  node.scope().on_cleanup(() => hook.blur.remove(key))
  true
}

///|
/// Calls `handler` when a primary press lands outside `node` and its descendants, before the press
/// reaches anything. A handler that returns `true` takes the press: it neither moves focus nor
/// arms a click, so its release activates nothing (a light-dismiss). The handler belongs to the
/// node's `Scope`.
pub fn SceneDriver::on_press_outside(
  self : SceneDriver,
  node : NodeHandle,
  handler : () -> Bool,
) -> Bool {
  guard physical_equal(node.scene(), self.scene) && node.is_alive() else {
    return false
  }
  let hook = self.focus_hook()
  let key = pack_id(node.id())
  hook.outside[key] = handler
  node.scope().on_cleanup(() => hook.outside.remove(key))
  true
}

///|
fn FocusHook::sync_focus(self : FocusHook, backwards~ : Bool? = None) -> Unit {
  (self.after_input)()
  if self.native_focus is Some(notify) {
    notify(backwards, false)
  }
}

///|
fn SceneDriver::cancel_continuation(self : SceneDriver) -> Unit {
  if self.focus_hook is Some(h) && h.continuation is Some(f) {
    f(0U)
  }
}

///|
/// Continue a matched on_keys binding with one stroke. Zero ends the wait
/// without a match on blur, composition, Escape or a one-second timeout.
pub fn SceneDriver::continue_keys(
  self : SceneDriver,
  owner : Scope,
  run : (UInt32) -> Unit,
) -> Unit {
  guard !owner.is_disposed() && physical_equal(owner.graph(), self.graph) else {
    return
  }
  self.cancel_continuation()
  let h = self.focus_hook()
  let lease = owner.child()
  let finish = (chord : UInt32) => {
    lease.dispose()
    self.invoke_app(() => run(chord))
  }
  h.continuation = Some(finish)
  lease.on_cleanup(() => h.continuation = None)
  self.timer(lease, () => finish(0U)).start(1000)
}
