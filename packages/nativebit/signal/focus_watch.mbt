///|
/// Focus and press observers, reachable only through `SceneDriver::on_blur` and
/// `SceneDriver::on_press_outside`: an app that never registers one links none of this, and the
/// input paths only see a `None` hook.
priv struct FocusHook {
  mut rows : RowRoute?
  blur : Map[UInt64, () -> Unit]
  outside : Map[UInt64, () -> Bool]
  press_outside : (Float, Float) -> Bool
  after_input : () -> Unit
  mut wait : KeyWait?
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
      // A replacement may have registered a wait since the last observation.
      if self.focus_hook is Some({ wait: Some(w), .. }) && w.focus != cur {
        self.end_wait(w, None)
      }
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
    rows: None,
    blur,
    outside,
    press_outside,
    after_input,
    wrapped,
    wait: None,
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
  guard self.owns_node(node) else { return false }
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
  guard self.owns_node(node) else { return false }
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
/// Where keys were heard: the root mounted then, and the layer in it. What a binding there starts
/// (a wait for the next stroke, the strokes it gives back) is over once either may take no input.
priv struct KeyPlace {
  root : NodeHandle?
  layer : @engine.StableId
}

///|
fn SceneDriver::key_place(
  self : SceneDriver,
  node : @engine.StableId,
) -> KeyPlace {
  // The last ancestor is the private stack. Its child owns the binding.
  let mut top = @engine.StableId::invalid()
  let mut below = @engine.StableId::invalid()
  self.scene.ax_live_is_hidden(node, p => {
    below = top
    top = engine_unpack(p)
    false
  })
  |> ignore
  { root: self.root(), layer: below, }
}

///|
/// The place of the binding that runs now, else of the node that has the keys.
fn SceneDriver::current_place(self : SceneDriver) -> KeyPlace {
  if self.keys.place is Some(place) {
    return place
  }
  let focus = self.input_focus()
  let trap = self.scene.active_focus_trap()
  let node = if focus.is_present() {
    focus
  } else if trap.is_present() {
    trap
  } else {
    self.root().map_or(@engine.StableId::invalid(), r => r.id())
  }
  self.key_place(node)
}

///|
fn SceneDriver::place_ok(
  self : SceneDriver,
  place : KeyPlace,
  published~ : Bool = true,
) -> Bool {
  guard self.has_live_root() &&
    (self.root(), place.root) is (Some(now), Some(then)) &&
    physical_equal(now, then) else {
    return false
  }
  let (accepted, live) = self.scene.layer_eligibility(place.layer)
  live && (!published || accepted)
}

///|
/// Runs application code that answers keys heard at `place`.
fn SceneDriver::run_at(
  self : SceneDriver,
  place : KeyPlace,
  f : () -> Unit,
) -> Unit {
  let outer = self.keys.place
  self.keys.place = Some(place)
  self.invoke_app(f)
  self.keys.place = outer
}

///|
/// A binding that waits for one more stroke. `lease` holds its timeout.
priv struct KeyWait {
  place : KeyPlace
  focus : @engine.StableId
  lease : Scope
  run : (KeyInput?) -> Unit
}

///|
/// Ends the wait `w` with the stroke, or with `None` for a cancel. It is gone before `run` hears
/// of it, which may start another.
fn SceneDriver::end_wait(
  self : SceneDriver,
  w : KeyWait,
  ev : KeyInput?,
) -> Unit {
  w.lease.dispose()
  self.run_at(w.place, () => (w.run)(ev))
}

///|
fn SceneDriver::cancel_continuation(self : SceneDriver) -> Unit {
  if self.focus_hook is Some({ wait: Some(w), .. }) {
    self.end_wait(w, None)
  }
}

///|
/// A replacement can happen inside submit. Deferring cancellation to input replay
/// would run it after the owner's disposal. Detach the lease before calling out.
fn SceneDriver::retire_wait(self : SceneDriver, root : NodeHandle) -> Unit {
  guard self.focus_hook is Some({ wait: Some(w), .. }) &&
    w.place.root is Some(owner) &&
    physical_equal(owner, root) else {
    return
  }
  let notify = w.lease.in_live_path()
  w.lease.dispose()
  guard notify else { return }
  let outer = self.keys.place
  self.keys.place = None
  defer {
    self.keys.place = outer
  }
  self.graph.batch(() => (w.run)(None))
}

///|
/// Cancels a wait whose layer lost its input, to a modal that opened or by closing itself, or
/// whose root was replaced. Whether there was one.
fn SceneDriver::check_wait(
  self : SceneDriver,
  published~ : Bool = true,
) -> Bool {
  guard self.focus_hook is Some({ wait: Some(w), .. }) &&
    !self.place_ok(w.place, published~) else {
    return false
  }
  self.end_wait(w, None)
  true
}

///|
/// Continue a matched on_keys binding with one stroke. Zero ends the wait
/// without a match on blur, composition, Escape, a one-second timeout, or once
/// the layer the binding is in may take no input.
pub fn SceneDriver::continue_keys(
  self : SceneDriver,
  owner : Scope,
  run : (UInt32) -> Unit,
) -> Unit {
  self.wait_key(
    owner,
    ev => {
      run(
        ev.map_or(0U, e => @engine.normalize_chord(e.key_code, e.mods, e.chars)),
      )
    },
    () => run(0U),
  )
}

///|
/// None cancels without replay (Escape, focus change, composition or a layer
/// that lost its input).
fn SceneDriver::wait_key(
  self : SceneDriver,
  owner : Scope,
  run : (KeyInput?) -> Unit,
  timeout : () -> Unit,
  place~ : KeyPlace = self.current_place(),
) -> Unit {
  guard !owner.is_disposed() && physical_equal(owner.graph(), self.graph) else {
    return
  }
  let h = self.focus_hook()
  let old = h.wait
  let wait : KeyWait = {
    place,
    focus: self.scene.focused_id(),
    lease: owner.child(),
    run,
  }
  let held = () => h.wait is Some(w) && physical_equal(w, wait)
  h.wait = Some(wait)
  wait.lease.on_cleanup(() => if held() { h.wait = None })
  self
  .timer(wait.lease, () => {
    // Timers run while the frame is built, before the layers this one opens are in place. The
    // timeout takes its turn after the frame, behind a settle that ends a wait under a new modal.
    self.pending_input.push(
      Deliver(() => {
        guard held() && !self.check_wait() else { return }
        wait.lease.dispose()
        self.run_at(place, timeout)
      }),
    )
  })
  .start(1000)
  if old is Some(w) {
    self.end_wait(w, None)
  }
}

///|
pub fn SceneDriver::accepts_shortcut(
  self : SceneDriver,
  sequence : Bool,
) -> Bool {
  !(sequence && self.keys.replaying) &&
  !(self.focused_field() is Some(field) && field_composing(field))
}

///|
/// Called from a first-stroke binding. Return the length claimed, or None to
/// wait. An empty sequence cancels. Only the driver keeps the original events.
pub fn SceneDriver::match_keys(
  self : SceneDriver,
  owner : Scope,
  first : UInt32,
  decide : (Array[UInt32], Bool) -> Int32?,
) -> Unit {
  let place = self.current_place()
  let events = []
  if self.keys.active is Some(e) {
    events.push(e)
  }
  let offset = 1 - events.length()
  let pressed = [first]
  fn advance(timeout : Bool) -> Unit {
    let settled = timeout || self.keys.replaying || pressed.length() == 4
    if decide(pressed.copy(), settled) is Some(n) {
      if n >= 0 && n < pressed.length() {
        // The strokes given back go first in line. Each comes after a settle, so that none
        // reaches a page that the match, or the stroke before it, covered.
        for at, ev in events[(n - offset).max(0):] {
          self.pending_input.insert(
            at,
            Deliver(() => self.replay_key(place, ev)),
          )
        }
      }
    } else if !settled {
      self.wait_key(
        owner,
        key => {
          guard key is Some(e) else {
            decide([], true) |> ignore
            return
          }
          events.push(e)
          pressed.push(@engine.normalize_chord(e.key_code, e.mods, e.chars))
          advance(false)
        },
        () => advance(true),
        place~,
      )
    }
  }
  advance(false)
}

///|
fn SceneDriver::replay_key(
  self : SceneDriver,
  place : KeyPlace,
  ev : KeyInput,
) -> Unit {
  guard self.place_ok(place) else { return }
  let previous = self.keys.replaying
  self.keys.replaying = true
  self.apply_key(ev) |> ignore
  self.keys.replaying = previous
}

///|
/// Plain keydown text is needed now. The native text event will be suppressed.
pub fn SceneDriver::waiting_for_key(self : SceneDriver) -> Bool {
  self.focus_hook is Some({ wait: Some(w), .. }) && self.place_ok(w.place)
}
