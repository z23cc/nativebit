///|
/// Native handlers: closures of the application, run inside the process instead of being queued
/// for a host as `HostAction`s.
///
/// Everything here is reached through `SceneDriver::native_hook`, which the first registration
/// builds. An application that only uses host actions never calls a registration, so it links none
/// of the code below: the input paths see a `None` hook and the host behaviour they had before.
///
/// A handler lives in its own slot on the node it is registered on, and one slot never replaces
/// another:
///
/// - Click: pointer, Space and AX Press. The engine learns only that the node is clickable.
/// - Keys: chords. They live in the registry alone, never in the engine keymap, so a node that has
///   only keys is transparent to the pointer.
/// - Row: Return and Space on a focused list, with the cursor row.
/// - AxExpand: AX Expand and Collapse, with the target state.
/// - AxStep: AX Increment and Decrement, as `1` and `-1`.
/// - AxSetRange: AX SetRange, with the target position.
///
/// A node belongs to the host or to native code, never both (`Graph::claim_node`). A handler is
/// read as it is now: one whose scope has gone, whose node is hidden or disabled, or that left the
/// registry is dropped and counted, and never turned into a host action.
///
/// Keys go by the frame the window shows, as the engine keymap does: a node hears them once a frame
/// with it was accepted, and a registration that takes the place of another does so with the next
/// one. What the `keys` closure of the registration in place returns is read at each press.

///|
/// The action scope a native click is written with. The engine only asks whether a node has an
/// action, so one `(scope, slot)` pair serves every native click.
let native_action_scope : Int32 = 2

///|
/// A handler and the scope that owns it.
priv struct Bound[F] {
  scope : Scope
  run : F
}

///|
/// Never changed in place: a frame holds on to the one it was staged with.
priv struct NativeKeys {
  typed : ((String) -> Bool)?
  scope : Scope
  keys : () -> Array[(UInt32, () -> Unit)]
  repeat : (UInt32) -> Bool
}

///|
priv struct NativeHook {
  click : Map[UInt64, Bound[() -> Unit]]
  /// The registrations now. Presses go by those of the accepted frame.
  keys : Map[UInt64, NativeKeys]
  /// Records `keys` for the frame being staged.
  stage : () -> Unit
  /// Makes the staged record the one presses go by.
  promote : () -> Unit
  row : Map[UInt64, Bound[(Int32) -> Unit]]
  expand : Map[UInt64, Bound[(Bool) -> Unit]]
  step : Map[UInt64, Bound[(Int32) -> Unit]]
  /// The step sizes `on_ax_step` gave, as a `Slider` record carries them.
  step_sizes : Map[UInt64, Int32]
  range : Map[UInt64, Bound[(Float) -> Unit]]
  /// Whether `id` has a click that can run now.
  can_click : (@engine.StableId) -> Bool
  /// Runs the click of `id` after `before`, in one application batch. `false` when it is gone.
  run_click : (@engine.StableId, (() -> Unit)?) -> Bool
  has_row : (@engine.StableId) -> Bool
  run_row : (@engine.StableId, Int32) -> Bool
  run_expand : (@engine.StableId, Bool, () -> Unit) -> Bool
  run_step : (@engine.StableId, Int32) -> Bool
  run_range : (@engine.StableId, Float) -> Bool
  /// Resolves `ev` along the focus chain and carries out what it names; `false` when nothing does.
  keys_bubble : (KeyInput) -> Bool
  /// B5 without carrying anything out: the matched node, whether it is a host dismiss, and the
  /// step that runs it.
  resolve_keys : (UInt32, Bool) -> (@engine.StableId, Bool, () -> Bool)?
  /// The same for the focused node's own keys only.
  keys_focused : (KeyInput) -> Bool
  capturing : Map[UInt64, Bound[() -> Bool]]
  /// Gives `ev` to the focused node alone while that captures keys; `false` when it does not.
  capture : (KeyInput) -> Bool
}

///|
fn SceneDriver::native_hook(self : SceneDriver) -> NativeHook {
  match self.native {
    Some(h) => h
    None => {
      let h = self.make_native_hook()
      self.native = Some(h)
      self.root_scope.on_cleanup(() => self.native = None)
      h
    }
  }
}

///|
/// The node can take an input now: it exists, is shown, is enabled, and its owner is alive.
fn SceneDriver::native_available(
  self : SceneDriver,
  id : @engine.StableId,
  scope : Scope,
) -> Bool {
  !scope.is_disposed() &&
  self.scene.is_valid(id) &&
  !self.is_hidden(id) &&
  !self.control_disabled(id)
}

///|
fn SceneDriver::native_dropped(self : SceneDriver) -> Bool {
  self.log.native_miss = self.log.native_miss + 1
  false
}

///|
fn SceneDriver::make_native_hook(self : SceneDriver) -> NativeHook {
  let click : Map[UInt64, Bound[() -> Unit]] = Map([])
  let keys : Map[UInt64, NativeKeys] = Map([])
  let mut staged_keys : Map[UInt64, NativeKeys] = Map([])
  let mut shown_keys : Map[UInt64, NativeKeys] = Map([])
  // The keys `n` takes now: those the accepted frame had, while they can still run.
  let keys_of = (n : @engine.StableId) => {
    match shown_keys.get(pack_id(n)) {
      Some(nk) if self.scene.in_accepted_keymap(n) &&
        self.native_available(n, nk.scope) => Some(nk)
      _ => None
    }
  }
  let row : Map[UInt64, Bound[(Int32) -> Unit]] = Map([])
  let expand : Map[UInt64, Bound[(Bool) -> Unit]] = Map([])
  let step : Map[UInt64, Bound[(Int32) -> Unit]] = Map([])
  let range : Map[UInt64, Bound[(Float) -> Unit]] = Map([])
  let can_click = id => {
    match click.get(pack_id(id)) {
      Some(b) => self.native_available(id, b.scope)
      None => false
    }
  }
  let run_click = (id, before) => {
    match click.get(pack_id(id)) {
      Some(b) if self.native_available(id, b.scope) => {
        let outer = self.opener
        self.opener = id
        self.invoke_app(() => {
          if before is Some(f) {
            f()
          }
          (b.run)()
        })
        self.opener = outer
        true
      }
      _ => self.native_dropped()
    }
  }
  let has_row = id => {
    match row.get(pack_id(id)) {
      Some(b) =>
        self.scene.in_accepted_keymap(id) && self.native_available(id, b.scope)
      None => false
    }
  }
  let run_row = (id, index) => {
    match row.get(pack_id(id)) {
      Some(b) if self.native_available(id, b.scope) => {
        self.invoke_app(() => (b.run)(index))
        true
      }
      _ => self.native_dropped()
    }
  }
  let run_expand = (id, open, before) => {
    match expand.get(pack_id(id)) {
      Some(b) if self.native_available(id, b.scope) => {
        self.invoke_app(() => {
          before()
          (b.run)(open)
        })
        true
      }
      _ => self.native_dropped()
    }
  }
  let run_step = (id, by) => {
    match step.get(pack_id(id)) {
      Some(b) if self.native_available(id, b.scope) => {
        self.invoke_app(() => (b.run)(by))
        true
      }
      _ => self.native_dropped()
    }
  }
  let run_range = (id, to) => {
    match range.get(pack_id(id)) {
      Some(b) if self.native_available(id, b.scope) => {
        self.invoke_app(() => (b.run)(to))
        true
      }
      _ => self.native_dropped()
    }
  }
  // The binding of `chord` on node `n`, read now: the key list is a render-time closure.
  let find = (n : @engine.StableId, chord : UInt32) => {
    match keys_of(n) {
      Some(nk) => {
        let mut hit : (() -> Unit)? = None
        for entry in self.graph.untrack(nk.keys) {
          if hit is None && entry.0 == chord {
            hit = Some(entry.1)
          }
        }
        match hit {
          Some(f) => Some((nk, f))
          None => None
        }
      }
      None => None
    }
  }
  // Runs a match once. A key held down does not repeat a binding that did not ask for it, but it is
  // still consumed, so it cannot reach an ancestor's binding in its place.
  let carry_out = (
    n : @engine.StableId,
    repeat : Bool,
    chord : UInt32,
    nk : NativeKeys,
    f : () -> Unit,
  ) => {
    if !repeat || (nk.repeat)(chord) {
      self.run_at(self.key_place(n), f)
    }
    self.log.record(L3)
    true
  }
  let keys_focused = (ev : KeyInput) => {
    let focus = self.input_focus()
    if !focus.is_present() {
      return false
    }
    // A local recorder sees exactly what was pressed, before the shortcut fallback.
    let chord = @engine.normalize_chord(
      ev.key_code,
      ev.mods,
      if ev.chars.length() == 1 && ev.chars[0] > 127 {
        ""
      } else {
        ev.chars
      },
    )
    match find(focus, chord) {
      Some((nk, f)) => carry_out(focus, ev.repeat, chord, nk, f)
      None => false
    }
  }
  // B5 as a query: the node whose binding `chord` names now and how to carry it out. Nothing runs
  // until the caller calls the second half, so a caller may first check where the node is.
  let resolve_keys = (chord : UInt32, repeat : Bool) => {
    let host = self.scene.resolve_keymap_dispatch(chord)
    let host_node = match host {
      Command(id, _, _, _) | Dismiss(id, _, _) => id
      NoMatch => @engine.StableId::invalid()
    }
    // B5: from focus when it is inside the active trap, else from the trap root; main only when no
    // trap is active.
    let focus = self.input_focus()
    let trap = self.scene.active_focus_trap()
    let chain : Array[@engine.StableId] = []
    let walk = (from : @engine.StableId) => {
      chain.clear()
      self.scene.ax_live_is_hidden(from, p => {
        chain.push(engine_unpack(p))
        false
      })
      |> ignore
    }
    // A start whose layer may not take input on both sides yet (a trap not yet accepted, main
    // while a closed modal is still in the accepted frame) only consumes the key (R3).
    let consume_only = (n : @engine.StableId) => {
      let run : () -> Bool = () => {
        self.log.record(L3)
        true
      }
      Some((n, false, run))
    }
    let main = match self.root() {
      Some(r) => r.id()
      None => @engine.StableId::invalid()
    }
    if focus.is_present() {
      walk(focus)
    }
    // A trap that was not shown yet has nobody to answer, and still lets nothing past it.
    if trap.is_present() && !self.scene.in_accepted_keymap(trap) {
      return consume_only(trap)
    }
    if trap.is_present() && !chain.contains(trap) {
      guard self.layer_ok(trap) else { return consume_only(trap) }
      walk(trap)
    } else if chain.is_empty() && main.is_present() {
      guard self.layer_ok(main) else { return consume_only(main) }
      chain.push(main)
    }
    let mut stopped = false
    for n in chain {
      if find(n, chord) is Some((nk, f)) {
        let run : () -> Bool = () => carry_out(n, repeat, chord, nk, f)
        return Some((n, false, run))
      }
      if (host_node.is_present() && n == host_node) ||
        self.scene.is_focus_trap(n) {
        stopped = true
        break
      }
    }
    // B5 step 5: focus in a non-modal layer, no trap on the way: main's own bindings still
    // answer, as the host keymap's fallback does.
    if !stopped &&
      main.is_present() &&
      !chain.contains(main) &&
      self.layer_ok(main) &&
      find(main, chord) is Some((nk, f)) {
      let run : () -> Bool = () => carry_out(main, repeat, chord, nk, f)
      return Some((main, false, run))
    }
    match host {
      Command(id, scope, slot, cmd) => {
        let run : () -> Bool = () => {
          self.outbox.push(Command(cmd, scope, slot))
          self.log.record(L3)
          true
        }
        Some((id, false, run))
      }
      Dismiss(id, _, _) => {
        let run : () -> Bool = () => {
          self.log.record(L3)
          true
        }
        Some((id, true, run))
      }
      NoMatch => None
    }
  }
  let keys_bubble = (ev : KeyInput) => {
    let focus = self.input_focus()
    if !ev.repeat &&
      ev.selector == 0U &&
      (ev.mods & @engine.mod_shift.lnot()) == 0U &&
      !ev.chars.is_empty() &&
      ev.chars[0] > 32 &&
      ev.chars[0] != 127 &&
      keys_of(focus) is Some({ typed: Some(f), .. }) &&
      self.focused_field() is None {
      let mut took = false
      self.invoke_app(() => took = f(ev.chars))
      if took {
        self.log.record(L3)
        return true
      }
    }
    ev.match_binding(chord => {
      match resolve_keys(chord, ev.repeat) {
        Some((_, _, run)) => run()
        None => false
      }
    })
  }
  let capturing : Map[UInt64, Bound[() -> Bool]] = Map([])
  let capture = (ev : KeyInput) => {
    guard !capturing.is_empty() else { return false }
    let focus = self.input_focus()
    let leaves = (
        ev.key_code == @engine.vk_tab &&
        (ev.mods & @engine.mod_shift.lnot()) == 0U
      ) ||
      ev.selector == @engine.sel_insert_tab ||
      ev.selector == @engine.sel_insert_backtab ||
      (ev.key_code == @engine.vk_escape && ev.mods == 0U)
    guard !leaves &&
      focus.is_present() &&
      capturing.get(pack_id(focus)) is Some(b) &&
      self.native_available(focus, b.scope) &&
      self.graph.untrack(b.run) else {
      return false
    }
    if !keys_focused(ev) {
      self.log.record(L3)
    }
    true
  }
  {
    capturing,
    capture,
    click,
    keys,
    stage: () => staged_keys = keys.copy(),
    promote: () => shown_keys = staged_keys,
    row,
    expand,
    step,
    step_sizes: Map([]),
    range,
    can_click,
    run_click,
    has_row,
    run_row,
    run_expand,
    run_step,
    run_range,
    keys_bubble,
    keys_focused,
    resolve_keys,
  }
}

///|
/// Whether `node` can be given to `native` (or to the host) now, and the claim if so.
fn SceneDriver::claim_for_native(self : SceneDriver, node : NodeHandle) -> Bool {
  self.owns_node(node) &&
  self.graph.claim_node(self.scene, node.scope(), pack_id(node.id()), true)
}

///|
/// Makes `node` clickable with a native `handler`, which the driver calls directly when the action
/// fires (pointer, Space, AX Press), with no `HostAction` queued. The handler belongs to the node's
/// `Scope` and goes away with it. `keys` adds chord bindings on the same node, `repeat` names the
/// chords a held key may run again.
///
/// Refuses a node the host has bound (`register_action`, `bind_keymap`), and a node that is not
/// alive.
pub fn SceneDriver::on_action(
  self : SceneDriver,
  node : NodeHandle,
  handler : () -> Unit,
  keys? : () -> Array[(UInt32, () -> Unit)],
  repeat~ : (UInt32) -> Bool = _ => false,
) -> Bool {
  guard self.claim_for_native(node) else { return false }
  let h = self.native_hook()
  let k = pack_id(node.id())
  let scope = node.scope()
  h.click[k] = { scope, run: handler, }
  self.scene.set_action(node.id(), native_action_scope, 0) |> ignore
  let entry : ActionEntry = {
    action_id: 0,
    payload: "",
    node_key: node.key(),
    source: Native,
  }
  self.watch_action(node, () => entry)
  scope.on_cleanup(() => h.click.remove(k))
  if keys is Some(f) {
    self.bind_native_keys(node, { scope, keys: f, repeat, typed: None, })
  }
  true
}

///|
/// Puts `keys` in the slot of `node` until its scope goes. Presses find it with the next frame, which
/// is owed as for a changed action table.
fn SceneDriver::bind_native_keys(
  self : SceneDriver,
  node : NodeHandle,
  keys : NativeKeys,
) -> Unit {
  let h = self.native_hook()
  let k = pack_id(node.id())
  if !h.keys.contains(k) {
    node
    .scope()
    .on_cleanup(() => {
      h.keys.remove(k)
      self.live_actions_rev = self.live_actions_rev + 1
    })
  }
  h.keys[k] = keys
  self.live_actions_rev = self.live_actions_rev + 1
}

///|
/// Binds chords to native handlers on `node` without making it clickable. A key resolves from the
/// focused node up through its ancestors, so the node answers while focus is inside it. `repeat`
/// names the chords a held key may run again; any other is consumed while held, not run.
pub fn SceneDriver::on_keys(
  self : SceneDriver,
  node : NodeHandle,
  keys : () -> Array[(UInt32, () -> Unit)],
  repeat~ : (UInt32) -> Bool = _ => false,
) -> Bool {
  guard self.claim_for_native(node) else { return false }
  let scope = node.scope()
  self.bind_native_keys(node, { scope, keys, repeat, typed: None, })
  true
}

///|
/// While `node` has focus and `active()` holds, every key goes to the node's own bindings
/// (`on_keys`, `on_action`) or nowhere: no other binding, native or host, hears it, whether or not
/// the node has one for it. Tab, Shift+Tab and a plain Escape keep their usual way, and a chord that
/// cancels the layer around the node still reaches it first.
pub fn SceneDriver::capture_keys(
  self : SceneDriver,
  node : NodeHandle,
  active : () -> Bool,
) -> Bool {
  guard self.claim_for_native(node) else { return false }
  let h = self.native_hook()
  let k = pack_id(node.id())
  h.capturing[k] = { scope: node.scope(), run: active, }
  node.scope().on_cleanup(() => h.capturing.remove(k))
  true
}

///|
/// Return and Space on the focused `list` call `handler` with the cursor row, whether or not that
/// row is mounted. The list node itself is the node of the registration.
pub fn SceneDriver::on_row(
  self : SceneDriver,
  list : VirtualListHandle,
  handler : (Int32) -> Unit,
) -> Bool {
  let node = list.node()
  guard self.claim_for_native(node) else { return false }
  let h = self.native_hook()
  let k = pack_id(node.id())
  h.row[k] = { scope: node.scope(), run: handler, }
  node.scope().on_cleanup(() => h.row.remove(k))
  true
}

///|
/// Puts an AX handler of `node` in `slot` until its scope goes. The packet offers what has a
/// handler, so both ends move the AX revision.
fn[F] SceneDriver::bind_ax(
  self : SceneDriver,
  node : NodeHandle,
  slot : Map[UInt64, Bound[F]],
  run : F,
) -> Unit {
  let k = pack_id(node.id())
  slot[k] = { scope: node.scope(), run, }
  self.ax_revision = self.ax_revision + 1
  node
  .scope()
  .on_cleanup(() => {
    slot.remove(k)
    self.ax_revision = self.ax_revision + 1
  })
}

///|
/// AX Expand and Collapse on `node` call `handler` with the state asked for. The handler decides
/// what the state means; asking for the state a control is already in must change nothing. On a
/// `Disclosure` without `on_action` an AX Press asks for the opposite state; without this handler
/// Expand and Collapse press it when the state differs. A `TreeItem` expands only through this
/// handler, and is published as a leaf without it.
pub fn SceneDriver::on_ax_expand(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Bool) -> Unit,
) -> Bool {
  guard self.claim_for_native(node) else { return false }
  self.bind_ax(node, self.native_hook().expand, handler)
  true
}

///|
/// AX Increment and Decrement on a `Slider` call `handler` with `1` or `-1`. The handler decides
/// how far one step goes and keeps the value in range. Focus stays where it is. `small` and
/// `large` tell assistive technology how far a small and a large step go, as fractions of the
/// range; `0.0` means unknown.
pub fn SceneDriver::on_ax_step(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Int32) -> Unit,
  small~ : Float = 0.0,
  large~ : Float = 0.0,
) -> Bool {
  guard self.claim_for_native(node) else { return false }
  let h = self.native_hook()
  let k = pack_id(node.id())
  h.step_sizes[k] = ax_basis_points(small) | (ax_basis_points(large) << 16)
  node.scope().on_cleanup(() => h.step_sizes.remove(k))
  self.bind_ax(node, h.step, handler)
  true
}

///|
/// AX SetRange on a `Slider` calls `handler` with the position asked for, `0.0` to `1.0`. The
/// handler maps it to a value the control accepts. Focus stays where it is. A slider without it
/// has a position that assistive technology can read but not set.
pub fn SceneDriver::on_ax_set_range(
  self : SceneDriver,
  node : NodeHandle,
  handler : (Float) -> Unit,
) -> Bool {
  guard self.claim_for_native(node) else { return false }
  self.bind_ax(node, self.native_hook().range, handler)
  true
}

///|
/// Add to an existing key binding. Text while this exact node has focus. Does not
/// claim an IME session, a field's input, Space or a shortcut.
pub fn SceneDriver::on_typed(
  self : SceneDriver,
  node : NodeHandle,
  handler : (String) -> Bool,
) -> Bool {
  guard self.claim_for_native(node) &&
    self.native_hook().keys.get(pack_id(node.id())) is Some(keys) else {
    return false
  }
  self.bind_native_keys(node, { ..keys, typed: Some(handler), })
  true
}
