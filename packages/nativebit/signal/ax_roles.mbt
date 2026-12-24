///|
/// Names the control a `TabPanel` or `ListBox` belongs to. The relation is
/// published while that control is a selected `Tab`, an expanded `ComboBox` or
/// a text field that precedes the node in the tree; otherwise `row_index` is
/// `-1`. A field keeps the focus while its list says which option is active. A
/// `Tooltip` names the earlier control it describes.
pub fn SceneDriver::set_ax_owner(
  self : SceneDriver,
  node : NodeHandle,
  owner : NodeHandle?,
) -> Bool {
  let owner_pk = match owner {
    Some(o) => {
      guard physical_equal(o.scene(), self.scene) && o.is_alive() else {
        return false
      }
      engine_pack(o.id())
    }
    None => 0UL
  }
  guard self.ax_note(node) is Some(n) else { return false }
  if n.owner != owner_pk {
    n.owner = owner_pk
    self.ax_revision = self.ax_revision + 1
  }
  true
}

///|
/// Leaves `node` and its subtree out of the accessibility tree while input
/// still reaches it: decorative parts of a control whose parent already names
/// the whole.
pub fn SceneDriver::set_ax_hidden(
  self : SceneDriver,
  node : NodeHandle,
  hidden : Bool,
) -> Bool {
  guard self.ax_note(node) is Some(n) else { return false }
  if n.ax_hidden != hidden {
    n.ax_hidden = hidden
    self.ax_revision = self.ax_revision + 1
  }
  true
}

///|
/// The value a node that is not a field publishes, a combo box's chosen option say.
pub fn SceneDriver::set_ax_value(
  self : SceneDriver,
  node : NodeHandle,
  value : String,
) -> Bool {
  guard self.ax_note(node) is Some(n) else { return false }
  if n.value != value {
    n.value = value
    self.ax_revision = self.ax_revision + 1
  }
  true
}
