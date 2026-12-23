///|
/// Scopes keyboard focus under `node`: `trap` keeps Tab inside, `restore` returns focus to the
/// opener when the scope goes, `autofocus` focuses the first control when it appears.
pub fn focus_scope(
  node : @signal.NodeHandle,
  trap~ : Bool = false,
  restore~ : Bool = false,
  autofocus~ : Bool = false,
) -> Unit {
  let flags = (if trap { @engine.scope_trap } else { 0U }) |
    (if restore { @engine.scope_restore } else { 0U }) |
    (if autofocus { @engine.scope_autofocus } else { 0U })
  node.bind_focus_scope(() => flags)
}

///|
/// The focus scope of a modal surface: trap, restore and autofocus.
pub fn modal_scope(
  node : @signal.NodeHandle,
  autofocus~ : Bool = true,
  restore~ : Bool = true,
) -> Unit {
  focus_scope(node, trap=true, restore~, autofocus~)
}

///|
/// Whether `node` or something under it holds keyboard focus.
fn focus_inside(node : @signal.NodeHandle) -> Bool {
  let scene = node.scene()
  let focused = scene.focused_id()
  fn holds(id : @engine.StableId) -> Bool {
    id == focused || scene.children_ids(id).iter().any(holds)
  }

  focused.is_present() && holds(node.id())
}

///|
/// Puts the children of `node` on a roving focus group: Tab enters once, the arrows of the
/// group's axis move between its members.
pub fn roving(node : @signal.NodeHandle, mode : UInt32) -> Bool {
  node.scene().set_focus_group(node.id(), mode)
}

///|
pub fn roving_horizontal(node : @signal.NodeHandle) -> Bool {
  roving(node, @engine.focus_group_roving_h)
}

///|
pub fn roving_vertical(node : @signal.NodeHandle) -> Bool {
  roving(node, @engine.focus_group_roving_v)
}

///|
pub fn roving_both(node : @signal.NodeHandle) -> Bool {
  roving(node, @engine.focus_group_roving_both)
}
